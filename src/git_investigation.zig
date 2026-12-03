//! Resolve the committed evidence corpus once, before reading pinned settings.
const std = @import("std");
const git_runner = @import("git_runner.zig");
const Context = @import("repo_context.zig").Context;
const Policy = @import("repo_policy.zig").Policy;
const MetadataContext = @import("git_metadata_context.zig").MetadataContext;
const Allocator = std.mem.Allocator;
const Io = std.Io;
const Env = std.process.Environ.Map;
const eql = std.mem.eql;
const heads = "refs/heads/";
const tags = "refs/tags/";
// Git warns even for an empty graft file. Under the null device there
// cannot be a graft file, regardless of the caller's checkout or config.
const no_grafts = if (@import("builtin").os.tag == .windows) "NUL/no-grafts" else "/dev/null/no-grafts";

pub const Investigation = struct {
    repo: Context,
    branch: []const u8,
    head: []const u8,
    range: ?[]const u8,
    attr_source: []const u8,
    no_lazy_flag: bool,
    committed_env: Env,
    metadata: MetadataContext,
    policy: Policy,

    pub const committed_args = [_][]const u8{ "--bare", "-c", "core.bare=true" };
    pub const no_lazy_args = committed_args ++ [_][]const u8{"--no-lazy-fetch"};

    // Working-tree Git config must not redirect the committed attribute source.
    pub const attrs_config = if (@import("builtin").os.tag == .windows) "core.attributesFile=NUL" else "core.attributesFile=/dev/null";

    /// All owned data, including the subprocess environment, lives in `a`.
    /// The caller supplies an invocation arena and closes the metadata context.
    pub fn select(a: Allocator, io: Io, repo_path: []const u8, since: ?[]const u8, parent_env: *const Env) !Investigation {
        var clean = try parent_env.clone(a);
        // Use the same repository binding before and after discovery. Retain
        // deliberate operator configuration, not Git's repository redirects.
        for ([_][]const u8{
            "GIT_DIR",                         "GIT_COMMON_DIR",   "GIT_WORK_TREE",        "GIT_IMPLICIT_WORK_TREE",           "GIT_PREFIX",
            "GIT_INDEX_FILE",                  "GIT_SHALLOW_FILE", "GIT_OBJECT_DIRECTORY", "GIT_ALTERNATE_OBJECT_DIRECTORIES", "GIT_ATTR_SOURCE",
            "GIT_CONFIG",                      "GIT_NAMESPACE",    "GIT_QUARANTINE_PATH",  "GIT_REPLACE_REF_BASE",             "GIT_CEILING_DIRECTORIES",
            "GIT_DISCOVERY_ACROSS_FILESYSTEM",
        }) |key| _ = clean.swapRemove(key);
        try clean.put("GIT_ALLOW_PROTOCOL", "");
        try clean.put("GIT_NO_LAZY_FETCH", "1");
        try clean.put("GIT_NO_REPLACE_OBJECTS", "1");
        try clean.put("GIT_GRAFT_FILE", no_grafts);
        try clean.put("GIT_ATTR_NOSYSTEM", "1");
        var discovery_env = try clean.clone(a);
        // Command-line Git config can also specify core.worktree. It is only
        // an operator control for commands in the detached metadata context.
        _ = discovery_env.swapRemove("GIT_CONFIG_COUNT");
        _ = discovery_env.swapRemove("GIT_CONFIG_PARAMETERS");
        const repo = try Context.discover(a, io, repo_path, discovery_env);
        const policy = Policy.init(a, io, repo) catch |err| switch (err) {
            error.OutOfMemory, error.Canceled, error.WorktreeInsideGitMetadata => return err,
            else => return error.UnverifiedWorktrees,
        };
        const metadata = MetadataContext.init(a, io, repo, policy, parent_env.get("TMPDIR") orelse "/tmp") catch |err| switch (err) {
            error.OutOfMemory, error.Canceled => return err,
            else => return error.GitContextUnavailable,
        };
        errdefer metadata.deinit(io);

        try clean.put("GIT_DIR", metadata.path);
        const git: git_runner.Command = .{ .dir = repo.common_dir, .env = &clean, .globals = &committed_args };
        policy.verifyGitConfig(a, io, git) catch |err| switch (err) {
            error.OutOfMemory, error.Canceled, error.CheckoutGitPolicy => return err,
            else => return error.UnverifiedGitPolicy,
        };
        const common_config = try std.fs.path.join(a, &.{ repo.common_dir, "config" });
        // An explicit file and --no-includes exclude per-worktree, conditional,
        // global and environment-injected values, including GIT_CONFIG redirects.
        const config = try git.run(a, io, &.{ "config", "--file", common_config, "--no-includes", "--null", "--get-all", "git-hotspots.integrationBranch" });
        const name = switch (config.term) {
            .exited => |code| switch (code) {
                0 => name: {
                    const value = std.mem.cutSuffix(u8, config.stdout, "\x00") orelse return error.IntegrationConfigUnreadable;
                    if (std.mem.indexOfScalar(u8, value, 0) != null) return error.IntegrationConfigMultiple;
                    break :name value;
                },
                1 => if (config.stderr.len == 0) null else return error.IntegrationConfigUnreadable,
                else => return error.IntegrationConfigUnreadable,
            },
            else => return error.IntegrationConfigUnreadable,
        };
        const configured_ref = if (name) |branch| ref: {
            if (branch.len == 0 or !std.unicode.utf8ValidateSlice(branch) or branch[0] == '-' or eql(u8, branch, "HEAD") or eql(u8, branch, "@") or std.mem.startsWith(u8, branch, "refs/")) return error.IntegrationBranchInvalid;
            const ref = try std.mem.concat(a, u8, &.{ heads, branch });
            const check = try git.run(a, io, &.{ "check-ref-format", ref });
            if (!check.term.success()) return error.IntegrationBranchInvalid;
            break :ref ref;
        } else null;
        const names: []const []const u8 = if (configured_ref) |ref| &.{ref} else &.{ "refs/heads/main", "refs/heads/master" };
        const ref_args = try std.mem.concat(a, []const u8, &.{ &ref_list_args, names });
        const guarded = try std.mem.concat(a, []const u8, &.{ &.{"--no-lazy-fetch"}, ref_args });
        const first = try git.run(a, io, guarded);
        const no_lazy_flag = first.term.success();
        const refs = if (no_lazy_flag) first.stdout else refs: {
            if (first.term != .exited or first.term.exited != 129 or std.mem.indexOf(u8, first.stderr, "--no-lazy-fetch") == null) return error.GitFailed;
            break :refs try git.ok(a, io, ref_args);
        };
        var lines = std.mem.tokenizeScalar(u8, refs, '\n');
        var selected: ?Ref = null;
        while (lines.next()) |line| {
            const ref = try Ref.parse(line);
            for (names) |wanted| {
                if (eql(u8, ref.name, wanted)) break;
            } else continue;
            if (selected != null) return error.IntegrationBranchAmbiguous;
            selected = ref;
        }
        const ref = selected orelse return if (configured_ref == null) error.IntegrationBranchMissing else error.IntegrationBranchNotFound;
        if (ref.symbolic) return error.IntegrationBranchInvalid;
        var pinned_git = git;
        if (no_lazy_flag) pinned_git.globals = &no_lazy_args;
        const object_type = pinned_git.ok(a, io, &.{ "cat-file", "-t", ref.object }) catch |err| switch (err) {
            error.GitFailed => return error.IntegrationCommitUnavailable,
            else => return err,
        };
        if (!eql(u8, object_type, "commit\n")) return error.IntegrationCommitUnavailable;

        const attr_source = try std.mem.concat(a, u8, &.{ "--attr-source=", ref.object });
        var result: Investigation = .{
            .repo = repo,
            .branch = ref.name[heads.len..],
            .head = ref.object,
            .range = null,
            .attr_source = attr_source,
            .no_lazy_flag = no_lazy_flag,
            .committed_env = clean,
            .metadata = metadata,
            .policy = policy,
        };
        if (since) |expression| {
            var parts = std.mem.splitSequence(u8, expression, "..");
            const lower = try result.resolveEndpoint(a, io, parts.next().?);
            if (parts.next()) |upper_expr| {
                if (parts.next() != null or !eql(u8, try result.resolveEndpoint(a, io, upper_expr), result.head)) return error.InvalidSince;
            }
            const ancestor = try result.committed().run(a, io, &.{ "merge-base", "--is-ancestor", lower, result.head });
            if (!ancestor.term.success()) return error.InvalidSince;
            result.range = try std.fmt.allocPrint(a, "{s}..{s}", .{ lower, result.head });
        }
        return result;
    }

    pub fn deinit(self: Investigation, io: Io) void {
        self.metadata.deinit(io);
    }

    pub fn committed(self: *const Investigation) git_runner.Command {
        return .{ .dir = self.repo.common_dir, .env = &self.committed_env, .globals = if (self.no_lazy_flag) &no_lazy_args else &committed_args };
    }

    pub fn revision(self: *const Investigation) []const u8 {
        return self.range orelse self.head;
    }

    fn resolveEndpoint(self: *const Investigation, a: Allocator, io: Io, expr: []const u8) ![]const u8 {
        const split = std.mem.indexOfAny(u8, expr, "^~") orelse expr.len;
        const name = expr[0..split];
        const suffix = expr[split..];
        if (name.len == 0 or name[0] == '-' or std.mem.indexOfAny(u8, name, ": \\*?[\t\r\n") != null or std.mem.indexOf(u8, name, "@{") != null or !validSuffix(suffix)) return error.InvalidSince;
        const object = if (eql(u8, name, "HEAD") or eql(u8, name, "@")) self.head else if (std.mem.cutPrefix(u8, name, heads)) |branch|
            if (eql(u8, branch, self.branch)) self.head else return error.InvalidSince
        else
            try self.resolveName(a, io, name);
        const peel = try std.mem.concat(a, u8, &.{ object, suffix, "^{commit}" });
        const output = self.committed().ok(a, io, &.{ "rev-parse", "--verify", "--end-of-options", peel }) catch |err| switch (err) {
            error.GitFailed => return error.InvalidSince,
            else => return err,
        };
        const resolved = std.mem.cutSuffix(u8, output, "\n") orelse return error.InvalidSince;
        if (!isObjectId(resolved)) return error.InvalidSince;
        return resolved;
    }

    fn resolveName(self: *const Investigation, a: Allocator, io: Io, name: []const u8) ![]const u8 {
        const qualified = std.mem.startsWith(u8, name, "refs/");
        if (qualified and !std.mem.startsWith(u8, name, tags)) return error.InvalidSince;
        const git = self.committed();
        const selected = !qualified and eql(u8, name, self.branch);
        var object: ?[]const u8 = if (selected) self.head else null;
        const tag_name = if (qualified) name else try std.mem.concat(a, u8, &.{ tags, name });
        const args = ref_list_args ++ [_][]const u8{tag_name};
        const refs = try git.ok(a, io, &args);
        var lines = std.mem.tokenizeScalar(u8, refs, '\n');
        while (lines.next()) |line| {
            const ref = try Ref.parse(line);
            if (!eql(u8, ref.name, tag_name)) continue;
            if (ref.symbolic or object != null) return error.InvalidSince;
            object = ref.object;
        }
        if (!qualified and name.len >= 4 and name.len <= 64 and isHex(name)) {
            const disambiguate = try std.mem.concat(a, u8, &.{ "--disambiguate=", name });
            const objects = try git.ok(a, io, &.{ "rev-parse", disambiguate });
            if (objects.len != 0) {
                const oid = std.mem.cutSuffix(u8, objects, "\n") orelse return error.InvalidSince;
                if (!isObjectId(oid) or object != null) return error.InvalidSince;
                object = oid;
            }
        }
        const resolved = object orelse return error.InvalidSince;
        if (!qualified and !selected) {
            // A short tag or object abbreviation must not hide a competing
            // local branch. Check for the name only; never read its tip.
            const head_name = try std.mem.concat(a, u8, &.{ heads, name });
            const names = try git.ok(a, io, &.{ "for-each-ref", "--format=%(refname)", "--", head_name });
            var matches = std.mem.tokenizeScalar(u8, names, '\n');
            while (matches.next()) |ref| if (eql(u8, ref, head_name)) return error.InvalidSince;
        }
        return resolved;
    }
};

const ref_list_args = [_][]const u8{ "for-each-ref", "--format=%(refname)%00%(objectname)%00%(symref)", "--" };
const Ref = struct {
    name: []const u8,
    object: []const u8,
    symbolic: bool,

    fn parse(line: []const u8) !Ref {
        var fields = std.mem.splitScalar(u8, line, 0);
        const name = fields.next() orelse return error.GitFailed;
        const object = fields.next() orelse return error.GitFailed;
        const symref = fields.next() orelse return error.GitFailed;
        if (!isObjectId(object)) return error.GitFailed;
        return .{ .name = name, .object = object, .symbolic = symref.len != 0 };
    }
};

fn isHex(value: []const u8) bool {
    for (value) |byte| if (!std.ascii.isHex(byte)) return false;
    return true;
}

fn isObjectId(value: []const u8) bool {
    return (value.len == 40 or value.len == 64) and isHex(value);
}

fn validSuffix(tail: []const u8) bool {
    var suffix = tail;
    while (suffix.len != 0) {
        if (std.mem.cutPrefix(u8, suffix, "^{commit}") orelse std.mem.cutPrefix(u8, suffix, "^{}")) |rest| {
            suffix = rest;
            continue;
        }
        if (suffix[0] != '^' and suffix[0] != '~') return false;
        suffix = suffix[1..];
        while (suffix.len != 0 and std.ascii.isDigit(suffix[0])) suffix = suffix[1..];
    }
    return true;
}
