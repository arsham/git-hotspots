//! Resolve the committed evidence corpus once, before reading checkout settings.
const std = @import("std");
const git_runner = @import("git_runner.zig");
const Context = @import("repo_context.zig").Context;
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
    live_env: Env,
    committed_env: Env,
    metadata: MetadataContext,

    pub const committed_args = [_][]const u8{ "--bare", "-c", "core.bare=true" };

    // Working-tree Git config must not redirect the committed attribute source.
    pub const attrs_config = if (@import("builtin").os.tag == .windows) "core.attributesFile=NUL" else "core.attributesFile=/dev/null";

    /// All owned data, including the subprocess environment, lives in `a`.
    /// The caller supplies an invocation arena and closes the metadata context.
    pub fn select(a: Allocator, io: Io, repo_path: []const u8, since: ?[]const u8, parent_env: *const Env) !Investigation {
        const repo = try Context.discover(a, io, repo_path);
        const metadata = MetadataContext.init(a, io, repo, parent_env.get("TMPDIR") orelse "/tmp") catch |err| switch (err) {
            error.OutOfMemory, error.Canceled => return err,
            else => return error.GitContextUnavailable,
        };
        errdefer metadata.deinit(io);

        var live_env = try parent_env.clone(a);
        // Deny transports even on Git versions that lack the CLI no-fetch flag.
        try live_env.put("GIT_ALLOW_PROTOCOL", "");
        try live_env.put("GIT_NO_LAZY_FETCH", "1");
        // GIT_CONFIG redirects `git config`, not the commands it describes.
        _ = live_env.swapRemove("GIT_CONFIG");
        var committed_env = try live_env.clone(a);
        for ([_][]const u8{
            "GIT_COMMON_DIR",                   "GIT_WORK_TREE",   "GIT_INDEX_FILE", "GIT_SHALLOW_FILE", "GIT_OBJECT_DIRECTORY",
            "GIT_ALTERNATE_OBJECT_DIRECTORIES", "GIT_ATTR_SOURCE",
        }) |key| _ = committed_env.swapRemove(key);
        try committed_env.put("GIT_DIR", metadata.path);
        try committed_env.put("GIT_NO_REPLACE_OBJECTS", "1");
        try committed_env.put("GIT_GRAFT_FILE", no_grafts);
        try committed_env.put("GIT_ATTR_NOSYSTEM", "1");
        const git: git_runner.Command = .{ .dir = repo.common_dir, .env = &committed_env, .globals = &committed_args };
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
        const object_type = git.ok(a, io, &.{ "cat-file", "-t", ref.object }) catch |err| switch (err) {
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
            .live_env = live_env,
            .committed_env = committed_env,
            .metadata = metadata,
        };
        if (since) |expression| {
            var parts = std.mem.splitSequence(u8, expression, "..");
            const lower = try result.resolveEndpoint(a, io, parts.next().?);
            if (parts.next()) |upper_expr| {
                if (parts.next() != null or !eql(u8, try result.resolveEndpoint(a, io, upper_expr), result.head)) return error.InvalidSince;
            }
            const ancestor = try git.run(a, io, &.{ "merge-base", "--is-ancestor", lower, result.head });
            if (!ancestor.term.success()) return error.InvalidSince;
            result.range = try std.fmt.allocPrint(a, "{s}..{s}", .{ lower, result.head });
        }
        return result;
    }

    pub fn deinit(self: Investigation, io: Io) void {
        self.metadata.deinit(io);
    }

    pub fn committed(self: *const Investigation) git_runner.Command {
        return .{ .dir = self.repo.common_dir, .env = &self.committed_env, .globals = &committed_args };
    }

    pub fn live(self: *const Investigation) git_runner.Command {
        return .{ .dir = self.repo.root, .env = &self.live_env };
    }

    pub fn liveStatus(self: *const Investigation, a: Allocator, io: Io, path: ?[]const u8) ![]u8 {
        var git = self.live();
        // Status can execute a configured clean/process filter. Ask only for
        // key names, never filter commands, and disable the helpers.
        const filters = try git.run(a, io, &.{ "config", "--null", "--name-only", "--get-regexp", "^filter\\..*\\.(clean|process|required)$" });
        defer a.free(filters.stdout);
        defer a.free(filters.stderr);
        if (filters.term != .exited or filters.term.exited > 1 or filters.stderr.len != 0) return error.GitFailed;
        var overrides: std.ArrayList([]const u8) = .empty;
        // Status does not need a diff orderfile, and resolving a shared
        // relative orderfile in a linked checkout can fail even for status.
        try overrides.appendSlice(a, &.{ "-c", if (@import("builtin").os.tag == .windows) "diff.orderFile=NUL" else "diff.orderFile=/dev/null" });
        defer {
            for (overrides.items[2..], 0..) |value, i| if (i % 2 == 1) a.free(value);
            overrides.deinit(a);
        }
        var keys = std.mem.tokenizeScalar(u8, filters.stdout, 0);
        while (keys.next()) |key| {
            if (std.mem.indexOfAny(u8, key, "=\r\n") != null) return error.UnsafeStatusConfig;
            try overrides.ensureUnusedCapacity(a, 2);
            const value = if (std.mem.endsWith(u8, key, ".required")) "=false" else "=";
            const assignment = try std.mem.concat(a, u8, &.{ key, value });
            overrides.appendAssumeCapacity("-c");
            overrides.appendAssumeCapacity(assignment);
        }
        git.globals = overrides.items;
        // Retain Gitlink commit changes without descending into nested live
        // worktrees, which can have their own configured filter helpers.
        const status_args = [_][]const u8{ "--literal-pathspecs", "status", "--porcelain", "--ignore-submodules=dirty" };
        if (path) |p| return git.ok(a, io, &(status_args ++ [_][]const u8{ "--", p }));
        return git.ok(a, io, &status_args);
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
