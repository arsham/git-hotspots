const std = @import("std");
const cli = @import("cli.zig");
const model = @import("model.zig");
const modules = @import("modules.zig");
const git_runner = @import("git_runner.zig");
const facts = @import("settings_facts.zig");

const Value = std.json.Value;
const Source = struct {
    limit: ?usize = null,
    exclude: ?[]const []const u8 = null,
    mapping: ?modules.Mapping = null,
};

fn invalid(stderr: *std.Io.Writer, source: []const u8, problem: []const u8) !void {
    try stderr.print("error: {s}: {s}; correct or remove the invalid setting\n", .{ source, problem });
    return error.InvalidSettings;
}

fn limitValue(value: Value) ?usize {
    const result: usize = switch (value) {
        .integer => |n| std.math.cast(usize, n) orelse return null,
        .number_string => |s| std.fmt.parseInt(usize, s, 10) catch return null,
        else => return null,
    };
    return if (result == 0) null else result;
}

fn listValue(a: std.mem.Allocator, value: Value) ![]const []const u8 {
    if (value != .array) return error.InvalidExclude;
    const result = try a.alloc([]const u8, value.array.items.len);
    for (value.array.items, result) |item, *out| {
        if (item != .string) return error.InvalidExclude;
        out.* = cli.normalizePrefix(a, item.string) catch |err| switch (err) {
            error.InvalidPrefix => return error.InvalidExclude,
            error.OutOfMemory => return err,
        };
    }
    return result;
}

fn parseFile(a: std.mem.Allocator, io: std.Io, path: []const u8, project: bool, stderr: *std.Io.Writer) !Source {
    const text = std.Io.Dir.cwd().readFileAlloc(io, path, a, .limited(1024 * 1024)) catch |err| switch (err) {
        error.FileNotFound => return .{},
        error.OutOfMemory => return err,
        error.StreamTooLong => {
            try invalid(stderr, path, "file exceeds 1 MiB");
            unreachable;
        },
        else => {
            try invalid(stderr, path, "cannot read file");
            unreachable;
        },
    };
    const value = std.json.parseFromSliceLeaky(Value, a, text, .{}) catch |err| switch (err) {
        error.OutOfMemory => return err,
        else => {
            try invalid(stderr, path, "invalid JSON or duplicate key");
            unreachable;
        },
    };
    if (value != .object) {
        try invalid(stderr, path, "expected a JSON object");
        unreachable;
    }
    var result: Source = .{};
    for (value.object.keys(), value.object.values()) |key, entry| {
        if (std.mem.eql(u8, key, facts.schema.name)) {
            if (entry != .string) {
                try invalid(stderr, path, "$schema must be a string");
                unreachable;
            }
        } else if (std.mem.eql(u8, key, facts.limit.name)) {
            result.limit = limitValue(entry) orelse {
                try invalid(stderr, path, "limit must be a positive integer");
                unreachable;
            };
        } else if (std.mem.eql(u8, key, facts.exclude.name)) {
            result.exclude = listValue(a, entry) catch |err| switch (err) {
                error.OutOfMemory => return err,
                else => {
                    try invalid(stderr, path, "exclude-prefix must be an array of literal repo-relative prefixes");
                    unreachable;
                },
            };
        } else if (project and std.mem.eql(u8, key, facts.modules.name)) {
            result.mapping = modules.validateMapping(a, entry) catch |err| switch (err) {
                error.OutOfMemory => return err,
                error.OverlappingModuleSettings => {
                    try invalid(stderr, path, "modules contains overlapping directories");
                    unreachable;
                },
                else => {
                    try invalid(stderr, path, "invalid modules mapping");
                    unreachable;
                },
            };
        } else {
            try stderr.print("error: {s}: unsupported setting \"", .{path});
            for (key) |byte| {
                if (byte == '"' or byte == '\\') {
                    try stderr.print("\\{c}", .{byte});
                } else if (std.ascii.isPrint(byte)) {
                    try stderr.writeByte(byte);
                } else {
                    try stderr.print("\\x{x:0>2}", .{byte});
                }
            }
            try stderr.writeAll("\"; remove it\n");
            return error.InvalidSettings;
        }
    }
    return result;
}

fn apply(cfg: *model.Config, source: Source, chosen: *?[]const []const u8) void {
    if (!cfg.cli_limit_seen) if (source.limit) |n| {
        cfg.limit = n;
    };
    if (!cfg.cli_exclude_seen) if (source.exclude) |list| {
        chosen.* = list;
    };
}

pub fn resolve(a: std.mem.Allocator, config_allocator: std.mem.Allocator, io: std.Io, env: std.process.Environ.Map, cfg: *model.Config, stderr: *std.Io.Writer) !?modules.Mapping {
    // Resolve the invocation path before asking Git about it. If a caller's
    // symlink changes later, continue using this checkout, never its new target.
    const inspect = cfg.isOrdinaryInspect();
    // Git treats -C with an empty argument as staying in the current directory.
    const input_path = if (cfg.repo_path.len == 0) "." else cfg.repo_path;
    const command_dir = if (inspect) std.Io.Dir.cwd().realPathFileAlloc(io, input_path, a) catch |err| switch (err) {
        error.OutOfMemory, error.Canceled => return err,
        else => return error.NotGitRepository,
    } else cfg.repo_path;
    const bare = git_runner.runGitOk(a, io, command_dir, &.{ "rev-parse", "--is-bare-repository" }) catch |err| switch (err) {
        error.GitFailed => return error.NotGitRepository,
        else => return err,
    };
    if (std.mem.eql(u8, bare, "true\n")) return error.BareRepository;
    const root_out = git_runner.runGitOk(a, io, command_dir, &.{ "rev-parse", "--show-toplevel" }) catch |err| switch (err) {
        error.GitFailed => return error.NotGitRepository,
        else => return err,
    };
    // The last LF is Git's delimiter, not the end of the path's bytes.
    const root = std.mem.cutSuffix(u8, root_out, "\n") orelse return error.NotGitRepository;
    cfg.resolved_root = root;
    if (inspect) cfg.resolved_inspect = try @import("repo_context.zig").Context.init(a, io, command_dir, root);
    var chosen: ?[]const []const u8 = null;
    const xdg = env.get("XDG_CONFIG_HOME");
    const home = env.get("HOME");
    const base = if (xdg != null and std.fs.path.isAbsolute(xdg.?)) xdg else if (home != null and std.fs.path.isAbsolute(home.?)) try std.fs.path.join(a, &.{ home.?, ".config" }) else null;
    if (base) |dir| {
        const path = try std.fs.path.join(a, &.{ dir, "git-hotspots", "config.json" });
        apply(cfg, try parseFile(a, io, path, false, stderr), &chosen);
    }
    const project_path = try std.fs.path.join(a, &.{ root, ".config", "git-hotspots.json" });
    const project = try parseFile(a, io, project_path, true, stderr);
    apply(cfg, project, &chosen);
    if (env.get(facts.limit.env)) |raw| {
        const n = std.fmt.parseInt(usize, raw, 10) catch {
            try invalid(stderr, "GIT_HOTSPOTS_LIMIT", "limit must be a positive integer");
            unreachable;
        };
        if (n == 0) {
            try invalid(stderr, "GIT_HOTSPOTS_LIMIT", "limit must be a positive integer");
            unreachable;
        }
        apply(cfg, .{ .limit = n }, &chosen);
    }
    if (env.get(facts.exclude.env)) |raw| {
        const value = std.json.parseFromSliceLeaky(Value, a, raw, .{}) catch |err| switch (err) {
            error.OutOfMemory => return err,
            else => {
                try invalid(stderr, "GIT_HOTSPOTS_EXCLUDE_PREFIX", "expected a JSON array of literal prefixes");
                unreachable;
            },
        };
        const list = listValue(a, value) catch |err| switch (err) {
            error.OutOfMemory => return err,
            else => {
                try invalid(stderr, "GIT_HOTSPOTS_EXCLUDE_PREFIX", "expected a JSON array of literal prefixes");
                unreachable;
            },
        };
        apply(cfg, .{ .exclude = list }, &chosen);
    }
    if (chosen) |list| {
        if (list.len > 0) {
            const copied = try config_allocator.alloc([]const u8, list.len);
            var count: usize = 0;
            errdefer {
                for (copied[0..count]) |prefix| config_allocator.free(prefix);
                config_allocator.free(copied);
            }
            for (list, 0..) |prefix, i| {
                copied[i] = try config_allocator.dupe(u8, prefix);
                count += 1;
            }
            cfg.exclude_prefixes = copied;
        }
    }
    try cli.applyScopePreset(config_allocator, cfg);
    return project.mapping;
}
