const std = @import("std");
const app = @import("app.zig");

pub fn main(init: std.process.Init.Minimal) !void {
    var gpa: std.heap.DebugAllocator(.{}) = .init;
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();

    var threaded: std.Io.Threaded = .init(allocator, .{
        .environ = init.environ,
        .argv0 = .init(init.args),
    });
    defer threaded.deinit();
    const io = threaded.io();

    var arena_state = std.heap.ArenaAllocator.init(allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const args = try init.args.toSlice(arena);

    var stdout_buffer: [4096]u8 = undefined;
    var stdout_writer = std.Io.File.stdout().writer(io, &stdout_buffer);
    const stdout = &stdout_writer.interface;
    defer stdout.flush() catch {};

    var stderr_buffer: [4096]u8 = undefined;
    var stderr_writer = std.Io.File.stderr().writer(io, &stderr_buffer);
    const stderr = &stderr_writer.interface;
    defer stderr.flush() catch {};

    const env = try init.environ.createMap(arena);
    const code = try app.run(allocator, io, env, args, stdout, stderr);
    if (code != 0) {
        try stdout.flush();
        try stderr.flush();
        std.process.exit(code);
    }
}

test {
    _ = @import("cli.zig");
    _ = @import("explain.zig");
    _ = @import("git.zig");
    _ = @import("modules.zig");
    _ = @import("git_hunks.zig");
    _ = @import("historical_symbol_attribution.zig");
    _ = @import("historical_symbol_pipeline.zig");
    _ = @import("provider.zig");
    _ = @import("provider_selection.zig");
    _ = @import("report.zig");
    _ = @import("scoring.zig");
    _ = @import("version.zig");
}
