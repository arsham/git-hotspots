const std = @import("std");
const builtin = @import("builtin");
const model = @import("model.zig");
const python = @import("tree_sitter_python.zig");
const Tree = @import("pinned_tree.zig").Tree;
const Policy = @import("repo_policy.zig").Policy;
const common = @import("tree_sitter_common.zig");
const Io = std.Io;
const max_bytes = 128 * 1024;

pub fn attach(allocator: std.mem.Allocator, io: Io, tree: *const Tree, analysis: *model.Analysis, position: model.Position, local_lsp: bool) !void {
    const path = analysis.inspect.?.matched_path;
    analysis.definition_at = .{
        .path = path,
        .commit_id = analysis.history.head,
        .position = position,
        .lsp = .{ .status = if (local_lsp) .not_run else .not_requested },
    };
    const evidence = &analysis.definition_at.?;
    if (!std.mem.endsWith(u8, path, ".py")) return;

    evidence.syntax.status = .unavailable;
    if (tree.lookup(path)) |entry| {
        if (entry.kind == .regular) evidence.blob_id = entry.oid;
    }
    const snapshot = try common.readPinnedSource(allocator, tree, path, max_bytes) orelse return;
    defer allocator.free(snapshot);

    var digest: [std.crypto.hash.sha2.Sha256.digest_length]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(snapshot, &digest, .{});
    evidence.snapshot_sha256 = std.fmt.bytesToHex(digest, .lower);

    // Tree-sitter and LSP both count LF and CRLF lines. Do not attempt to
    // compare coordinates across other encodings or standalone CR line ends.
    evidence.syntax.status = .invalid_source;
    if (!std.unicode.utf8ValidateSlice(snapshot)) return;
    for (snapshot, 0..) |byte, i| {
        if (byte == 0 or (byte == '\r' and (i + 1 == snapshot.len or snapshot[i + 1] != '\n'))) return;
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

    evidence.lsp = try askPyright(allocator, io, tree.investigation.policy, position, snapshot);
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

fn askPyright(allocator: std.mem.Allocator, io: Io, policy: Policy, position: model.Position, snapshot: []const u8) !model.DefinitionLsp {
    if (builtin.os.tag != .linux) return .{ .status = .unavailable };
    const linux = std.os.linux;
    const interpreter = Io.Dir.cwd().realPathFileAlloc(io, "/usr/bin/python3", allocator) catch |err| switch (err) {
        error.OutOfMemory, error.Canceled => return err,
        else => return .{ .status = .unavailable },
    };
    defer allocator.free(interpreter);
    if (!std.mem.startsWith(u8, interpreter, "/usr/bin/") or policy.overlaps(interpreter)) return .{ .status = .unavailable };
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
    const argv = try std.mem.concat(allocator, []const u8, &.{ &.{
        interpreter,                                                        "-I",                                                                   "-S",                                                                  "-c", @embedFile("pyright_definition.py"), policy.protected[0],
        std.fmt.bufPrint(&line, "{d}", .{position.line}) catch unreachable, std.fmt.bufPrint(&column, "{d}", .{position.column}) catch unreachable, std.fmt.bufPrint(&parent, "{d}", .{linux.getpid()}) catch unreachable,
    }, policy.protected[1..] });
    defer allocator.free(argv);
    const child = std.process.spawn(io, .{
        .argv = argv,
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
