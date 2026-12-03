const std = @import("std");
const cli = @import("cli.zig");
const model = @import("model.zig");
const modules = @import("modules.zig");
const facts = @import("settings_facts.zig");
const Tree = @import("pinned_tree.zig").Tree;
const max_bytes = modules.max_settings_bytes;

const Value = std.json.Value;
const Source = struct {
    limit: ?usize = null,
    exclude: ?[]const []const u8 = null,
    mapping: ?modules.Mapping = null,
};

const SettingsError = std.Io.Writer.Error || error{InvalidSettings};

fn invalid(stderr: *std.Io.Writer, source: []const u8, problem: []const u8) SettingsError {
    stderr.print("error: {s}: {s}; correct or remove the invalid setting\n", .{ source, problem }) catch |err| return err;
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

fn readUser(a: std.mem.Allocator, io: std.Io, path: []const u8, stderr: *std.Io.Writer) !Source {
    const text = std.Io.Dir.cwd().readFileAlloc(io, path, a, .limited(max_bytes)) catch |err| switch (err) {
        error.FileNotFound => return .{},
        error.OutOfMemory, error.Canceled => return err,
        error.StreamTooLong => return invalid(stderr, "user settings", "file exceeds 1 MiB"),
        else => return invalid(stderr, "user settings", "cannot read file"),
    };
    return parse(a, text, "user settings", false, stderr);
}

fn readProject(a: std.mem.Allocator, tree: *const Tree, stderr: *std.Io.Writer) !Source {
    const path = ".config/git-hotspots.json";
    if (tree.lookup(".config")) |dir| {
        if (dir.kind != .directory) return invalid(stderr, path, "parent is not a directory at the integration pin");
    }
    const entry = tree.lookup(path) orelse return .{};
    if (entry.kind != .regular) return invalid(stderr, path, "not a regular file at the integration pin");
    if (entry.size) |size| {
        if (size > max_bytes) return invalid(stderr, path, "file exceeds 1 MiB");
    }
    const text = tree.readRegular(a, path, max_bytes) catch |err| switch (err) {
        error.OutOfMemory, error.Canceled => return err,
        else => return invalid(stderr, path, "cannot read pinned Git blob"),
    } orelse return invalid(stderr, path, "cannot read pinned Git blob");
    return parse(a, text, path, true, stderr);
}

fn parse(a: std.mem.Allocator, text: []const u8, path: []const u8, project: bool, stderr: *std.Io.Writer) !Source {
    const value = std.json.parseFromSliceLeaky(Value, a, text, .{}) catch |err| switch (err) {
        error.OutOfMemory => return err,
        else => {
            return invalid(stderr, path, "invalid JSON or duplicate key");
        },
    };
    if (value != .object) {
        return invalid(stderr, path, "expected a JSON object");
    }
    var result: Source = .{};
    for (value.object.keys(), value.object.values()) |key, entry| {
        if (std.mem.eql(u8, key, facts.schema.name)) {
            if (entry != .string) {
                return invalid(stderr, path, "$schema must be a string");
            }
        } else if (std.mem.eql(u8, key, facts.limit.name)) {
            result.limit = limitValue(entry) orelse {
                return invalid(stderr, path, "limit must be a positive integer");
            };
        } else if (std.mem.eql(u8, key, facts.exclude.name)) {
            result.exclude = listValue(a, entry) catch |err| switch (err) {
                error.OutOfMemory => return err,
                else => {
                    return invalid(stderr, path, "exclude-prefix must be an array of literal repo-relative prefixes");
                },
            };
        } else if (project and std.mem.eql(u8, key, facts.modules.name)) {
            result.mapping = modules.validateMapping(a, entry) catch |err| switch (err) {
                error.OutOfMemory => return err,
                error.OverlappingModuleSettings => {
                    return invalid(stderr, path, "modules contains overlapping directories");
                },
                else => {
                    return invalid(stderr, path, "invalid modules mapping");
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

pub fn resolve(a: std.mem.Allocator, config_allocator: std.mem.Allocator, io: std.Io, env: std.process.Environ.Map, tree: *const Tree, cfg: *model.Config, stderr: *std.Io.Writer) !?modules.Mapping {
    var chosen: ?[]const []const u8 = null;
    const xdg = env.get("XDG_CONFIG_HOME");
    const home = env.get("HOME");
    const base = if (xdg != null and std.fs.path.isAbsolute(xdg.?)) xdg else if (home != null and std.fs.path.isAbsolute(home.?)) try std.fs.path.join(a, &.{ home.?, ".config" }) else null;
    if (base) |dir| {
        const path = try std.fs.path.join(a, &.{ dir, "git-hotspots", "config.json" });
        const real = tree.investigation.policy.userFile(a, io, path) catch |err| switch (err) {
            error.OutOfMemory, error.Canceled => return err,
            error.CheckoutUserSettings => return invalid(stderr, "user settings", "configuration is inside a registered worktree or its Git metadata"),
            error.UnresolvedConfiguration => return invalid(stderr, "user settings", "use a direct path or one directory link entirely outside registered worktrees and Git metadata"),
            else => return invalid(stderr, "user settings", "cannot read or verify configuration"),
        };
        if (real) |source| apply(cfg, try readUser(a, io, source, stderr), &chosen);
    }
    const project = try readProject(a, tree, stderr);
    apply(cfg, project, &chosen);
    if (env.get(facts.limit.env)) |raw| {
        const n = std.fmt.parseInt(usize, raw, 10) catch return invalid(stderr, "GIT_HOTSPOTS_LIMIT", "limit must be a positive integer");
        if (n == 0) return invalid(stderr, "GIT_HOTSPOTS_LIMIT", "limit must be a positive integer");
        apply(cfg, .{ .limit = n }, &chosen);
    }
    if (env.get(facts.exclude.env)) |raw| {
        const value = std.json.parseFromSliceLeaky(Value, a, raw, .{}) catch |err| switch (err) {
            error.OutOfMemory => return err,
            else => return invalid(stderr, "GIT_HOTSPOTS_EXCLUDE_PREFIX", "expected a JSON array of literal prefixes"),
        };
        const list = listValue(a, value) catch |err| switch (err) {
            error.OutOfMemory => return err,
            else => return invalid(stderr, "GIT_HOTSPOTS_EXCLUDE_PREFIX", "expected a JSON array of literal prefixes"),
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
