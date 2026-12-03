const std = @import("std");
const builtin = @import("builtin");
const model = @import("model.zig");
const python = @import("tree_sitter_python.zig");
const Io = std.Io;
const max_bytes = 128 * 1024;

pub fn attach(allocator: std.mem.Allocator, io: Io, analysis: *model.Analysis, position: model.Position, local_lsp: bool) !void {
    const path = analysis.inspect.?.matched_path;
    analysis.definition_at = .{
        .path = path,
        .position = position,
        .lsp = .{ .status = if (local_lsp) .not_run else .not_requested },
    };
    const evidence = &analysis.definition_at.?;
    if (!std.mem.endsWith(u8, path, ".py")) return;

    evidence.syntax.status = .unavailable;
    const file = try openSnapshot(allocator, io, analysis.repo_root, path) orelse return;
    defer file.close(io);
    const stat = file.stat(io) catch return;
    if (stat.kind != .file or stat.size > max_bytes) return;
    const buffer = try allocator.alloc(u8, @as(usize, @intCast(stat.size)) + 1);
    defer allocator.free(buffer);
    const size = file.readPositionalAll(io, buffer, 0) catch return;
    if (size != stat.size) return;
    const snapshot = buffer[0..size];

    var digest: [std.crypto.hash.sha2.Sha256.digest_length]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(snapshot, &digest, .{});
    evidence.snapshot_sha256 = std.fmt.bytesToHex(digest, .lower);

    // Tree-sitter and LSP both count LF and CRLF lines. Do not attempt to
    // compare coordinates across other encodings or standalone CR line ends.
    evidence.syntax.status = .invalid_source;
    if (!std.unicode.utf8ValidateSlice(snapshot)) return;
    for (snapshot, 0..) |byte, i| {
        if (byte == 0 or (byte == '\r' and (i + 1 == size or snapshot[i + 1] != '\n'))) return;
    }

    evidence.syntax.status = .invalid_position;
    var lines = std.mem.splitScalar(u8, snapshot, '\n');
    var line: []const u8 = undefined;
    for (0..position.line) |_| line = lines.next() orelse return;
    if (line.len > 0 and line[line.len - 1] == '\r') line = line[0 .. line.len - 1];
    if (position.column > line.len) return;
    const byte = @intFromPtr(line.ptr) - @intFromPtr(snapshot.ptr) + position.column - 1;
    evidence.syntax = try python.definitionCandidates(allocator, snapshot, @intCast(byte));
    if (!local_lsp or evidence.syntax.status != .found) return;

    evidence.lsp = try askPyright(allocator, io, analysis.repo_root, position, snapshot);
    if (evidence.lsp.ranges.len == 0) return;
    var unmatched = false;
    for (evidence.lsp.ranges) |range| {
        for (evidence.syntax.candidates) |candidate| {
            if (std.meta.eql(range, candidate)) break;
        } else unmatched = true;
    }
    evidence.comparison = if (unmatched and !evidence.syntax.truncated)
        .disagreement
    else if (unmatched or evidence.lsp.truncated)
        .inconclusive
    else
        .matches_candidates;
}

fn openSnapshot(allocator: std.mem.Allocator, io: Io, root: []const u8, path: []const u8) !?Io.File {
    if (builtin.os.tag != .linux) return null;
    var parts = std.mem.splitScalar(u8, path, '/');
    while (parts.next()) |part| {
        if (part.len == 0 or std.mem.eql(u8, part, "..") or std.ascii.eqlIgnoreCase(part, ".git")) return null;
    }
    const dir = Io.Dir.openDirAbsolute(io, root, .{ .follow_symlinks = false }) catch return null;
    defer dir.close(io);

    const linux = std.os.linux;
    const name = try allocator.dupeSentinel(u8, path, 0);
    defer allocator.free(name);
    // Resolve all components beneath the open checkout in one operation.
    // O_PATH lets us reject non-regular inodes without opening a device
    // or blocking on a FIFO, and /proc reopens that same pinned inode.
    const how: extern struct { flags: u64, mode: u64, resolve: u64 } = .{
        .flags = @as(u32, @bitCast(@as(linux.O, .{ .PATH = true, .CLOEXEC = true }))),
        .mode = 0,
        .resolve = 0x08 | 0x04, // RESOLVE_BENEATH | RESOLVE_NO_SYMLINKS
    };
    const fd = linux.syscall4(.openat2, @intCast(dir.handle), @intFromPtr(name.ptr), @intFromPtr(&how), @sizeOf(@TypeOf(how)));
    if (linux.errno(fd) != .SUCCESS) return null;
    const pinned: Io.File = .{ .handle = @intCast(fd), .flags = .{ .nonblocking = false } };
    defer pinned.close(io);
    const stat = pinned.stat(io) catch return null;
    if (stat.kind != .file) return null;
    var buf: [64]u8 = undefined;
    const proc_path = std.fmt.bufPrint(&buf, "/proc/self/fd/{d}", .{pinned.handle}) catch unreachable;
    return Io.Dir.openFileAbsolute(io, proc_path, .{}) catch null;
}

fn askPyright(allocator: std.mem.Allocator, io: Io, root: []const u8, position: model.Position, snapshot: []const u8) !model.DefinitionLsp {
    if (builtin.os.tag != .linux) return .{ .status = .unavailable };
    const linux = std.os.linux;
    // Feed the identical bytes via anonymous memory, not argv, a repository
    // path or a potentially blocking write to a child stdin pipe.
    const fd = linux.memfd_create("git-hotspots-definition", linux.MFD.CLOEXEC);
    if (linux.errno(fd) != .SUCCESS) return .{ .status = .unavailable };
    const input: Io.File = .{ .handle = @intCast(fd), .flags = .{ .nonblocking = false } };
    defer input.close(io);
    input.writePositionalAll(io, snapshot, 0) catch return .{ .status = .unavailable };
    // Git subprocesses have finished. Adopt and reap orphans in just the
    // adapter's private group if hard termination interrupts its own cleanup.
    var subreaper: c_int = 0;
    if (linux.errno(linux.prctl(@backingInt(linux.PR.GET_CHILD_SUBREAPER), @intFromPtr(&subreaper), 0, 0, 0)) != .SUCCESS)
        return .{ .status = .unavailable };
    if (subreaper == 0 and linux.errno(linux.prctl(@backingInt(linux.PR.SET_CHILD_SUBREAPER), 1, 0, 0, 0)) != .SUCCESS)
        return .{ .status = .unavailable };
    defer if (subreaper == 0) {
        _ = linux.prctl(@backingInt(linux.PR.SET_CHILD_SUBREAPER), 0, 0, 0, 0);
    };

    var line: [10]u8 = undefined;
    var column: [10]u8 = undefined;
    var parent: [10]u8 = undefined;
    var env = std.process.Environ.Map.init(allocator);
    defer env.deinit();
    const deadline: Io.Timeout = .{ .deadline = Io.Clock.Timestamp.now(io, .awake).addDuration(.{ .clock = .awake, .raw = .fromSeconds(6) }) };
    const child = std.process.spawn(io, .{
        .argv = &.{
            "/usr/bin/python3",                                                 "-I",                                                                   "-S",                                                                  "-c", @embedFile("pyright_definition.py"), root,
            std.fmt.bufPrint(&line, "{d}", .{position.line}) catch unreachable, std.fmt.bufPrint(&column, "{d}", .{position.column}) catch unreachable, std.fmt.bufPrint(&parent, "{d}", .{linux.getpid()}) catch unreachable,
        },
        .cwd = .{ .path = "/" },
        .pgid = 0,
        .environ_map = &env,
        .stdin = .{ .file = input },
        .stdout = .pipe,
        .stderr = .ignore,
    }) catch return .{ .status = .unavailable };
    const group = child.id.?;
    const output = child.stdout.?;
    var storage: Io.File.MultiReader.Buffer(1) = undefined;
    var reader: Io.File.MultiReader = undefined;
    reader.init(allocator, io, storage.toStreams(), &.{output});
    defer {
        // Signal before cancelling pipe IO or waiting, and before reaping the
        // group leader so its PID cannot be recycled under this group handle.
        _ = linux.kill(-group, .KILL);
        reader.deinit();
        output.close(io);
        while (true) {
            var status: i32 = undefined;
            switch (linux.errno(linux.waitpid(-group, &status, 0))) {
                .SUCCESS, .INTR => continue,
                else => break,
            }
        }
    }
    while (reader.fill(256, deadline)) |_| {
        if (reader.reader(0).bufferedLen() > 4096) return .{ .status = .failed };
    } else |err| switch (err) {
        error.EndOfStream => {},
        error.Timeout => return .{ .status = .timed_out },
        else => return .{ .status = .failed },
    }
    reader.checkAnyError() catch return .{ .status = .failed };
    const Result = struct {
        status: @FieldType(model.DefinitionLsp, "status"),
        ranges: []const model.DefinitionRange = &.{},
        discarded_foreign: bool = false,
        truncated: bool = false,
    };
    const decoded = std.json.parseFromSlice(Result, allocator, reader.reader(0).buffered(), .{}) catch return .{ .status = .failed };
    defer decoded.deinit();
    return .{
        .status = decoded.value.status,
        .ranges = try allocator.dupe(model.DefinitionRange, decoded.value.ranges),
        .discarded_foreign = decoded.value.discarded_foreign,
        .truncated = decoded.value.truncated,
    };
}
