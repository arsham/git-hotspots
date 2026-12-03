const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;
const Env = std.process.Environ.Map;

const null_hooks = if (@import("builtin").os.tag == .windows) "core.hooksPath=NUL" else "core.hooksPath=/dev/null";
pub const read_args = [_][]const u8{ "git", "--no-optional-locks", "-c", "core.fsmonitor=false", "-c", null_hooks, "-c", "core.quotePath=false" };

pub const Command = struct {
    dir: []const u8,
    env: ?*const Env = null,
    globals: []const []const u8 = &.{},

    pub fn run(self: Command, a: Allocator, io: Io, args: []const []const u8) !std.process.RunResult {
        return self.runBounded(a, io, args, 50 * 1024 * 1024);
    }

    pub fn runBounded(self: Command, a: Allocator, io: Io, args: []const []const u8, stdout_limit: usize) !std.process.RunResult {
        var argv = std.array_list.Managed([]const u8).init(a);
        defer argv.deinit();
        try argv.appendSlice(&read_args);
        try argv.appendSlice(self.globals);
        try argv.appendSlice(&.{ "-C", self.dir });
        try argv.appendSlice(args);
        return std.process.run(a, io, .{ .argv = argv.items, .environ_map = self.env, .stdout_limit = .limited(stdout_limit), .stderr_limit = .limited(1024 * 1024) });
    }

    pub fn ok(self: Command, a: Allocator, io: Io, args: []const []const u8) ![]u8 {
        const rr = try self.run(a, io, args);
        a.free(rr.stderr);
        if (rr.term.success()) return rr.stdout;
        a.free(rr.stdout);
        return error.GitFailed;
    }
};

pub fn runGitOk(a: Allocator, io: Io, repo: []const u8, args: []const []const u8) ![]u8 {
    return (Command{ .dir = repo }).ok(a, io, args);
}
