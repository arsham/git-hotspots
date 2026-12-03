//! Literal entries and unfiltered blobs from one pinned committed tree.
const std = @import("std");
const Investigation = @import("git_investigation.zig").Investigation;
const Allocator = std.mem.Allocator;

pub const Entry = struct {
    kind: enum { regular, symlink, gitlink, directory },
    oid: []const u8,
    size: ?u64,
};

// Command.run bounds each stdout to 50 MiB and stderr to 1 MiB. The map
// additionally bounds decoded entry overhead. Blob reads have a lower cap;
// exceeding that cap is an error, not a false absence.
const max_entries = 200_000;
const max_blob = 16 * 1024 * 1024;

pub const Tree = struct {
    arena: std.heap.ArenaAllocator,
    entries: std.StringHashMapUnmanaged(Entry),
    investigation: *const Investigation,
    io: std.Io,

    /// The investigation and its environment must outlive this tree. The tree
    /// owns its arena and releases all metadata allocations in deinit.
    pub fn init(a: Allocator, io: std.Io, investigation: *const Investigation) !Tree {
        var arena = std.heap.ArenaAllocator.init(a);
        errdefer arena.deinit();
        const aa = arena.allocator();
        const result = try investigation.committed().run(aa, io, &.{ "ls-tree", "-r", "-t", "-l", "-z", "--full-tree", investigation.head });
        if (!result.term.success()) return error.GitFailed;
        var entries: std.StringHashMapUnmanaged(Entry) = .empty;
        try parse(aa, &entries, result.stdout);
        return .{ .arena = arena, .entries = entries, .investigation = investigation, .io = io };
    }

    pub fn deinit(self: *Tree) void {
        self.arena.deinit();
        self.* = undefined;
    }

    /// Returned entry and OID are borrowed until deinit. Paths are raw bytes.
    pub fn lookup(self: *const Tree, path: []const u8) ?Entry {
        return self.entries.get(path);
    }

    /// Caller owns returned bytes. SourceTooLarge means the internal 16 MiB
    /// safety limit was exceeded even though the caller's limit allowed it.
    pub fn readRegular(self: *const Tree, a: Allocator, path: []const u8, max_bytes: usize) !?[]u8 {
        const entry = self.lookup(path) orelse return null;
        if (entry.kind != .regular) return null;
        const size = entry.size orelse return error.GitFailed;
        if (size > max_bytes) return null;
        if (size > max_blob) return error.SourceTooLarge;
        const result = try self.investigation.committed().runBounded(a, self.io, &.{ "cat-file", "blob", entry.oid }, @intCast(size + 1));
        defer a.free(result.stderr);
        errdefer a.free(result.stdout);
        if (!result.term.success()) return error.GitFailed;
        if (result.stdout.len != size or !validBlob(entry.oid, result.stdout)) return error.CorruptObject;
        return result.stdout;
    }
};

fn parse(a: Allocator, entries: *std.StringHashMapUnmanaged(Entry), data: []const u8) !void {
    if (data.len != 0 and data[data.len - 1] != 0) return error.InvalidTree;
    var rows = std.mem.splitScalar(u8, data, 0);
    while (rows.next()) |row| {
        if (row.len == 0) {
            if (rows.index == null) break;
            return error.InvalidTree;
        }
        const tab = std.mem.indexOfScalar(u8, row, '\t') orelse return error.InvalidTree;
        const path = row[tab + 1 ..];
        if (path.len == 0) return error.InvalidTree;
        var fields = std.mem.tokenizeScalar(u8, row[0..tab], ' ');
        const mode = fields.next() orelse return error.InvalidTree;
        const typ = fields.next() orelse return error.InvalidTree;
        const oid = fields.next() orelse return error.InvalidTree;
        const size_text = fields.next() orelse return error.InvalidTree;
        if (fields.next() != null or (oid.len != 40 and oid.len != 64)) return error.InvalidTree;
        for (oid) |c| if (!std.ascii.isHex(c) or std.ascii.isUpper(c)) return error.InvalidTree;
        const kind: @FieldType(Entry, "kind") = if ((std.mem.eql(u8, mode, "100644") or std.mem.eql(u8, mode, "100755")) and std.mem.eql(u8, typ, "blob"))
            .regular
        else if (std.mem.eql(u8, mode, "120000") and std.mem.eql(u8, typ, "blob"))
            .symlink
        else if (std.mem.eql(u8, mode, "160000") and std.mem.eql(u8, typ, "commit"))
            .gitlink
        else if (std.mem.eql(u8, mode, "040000") and std.mem.eql(u8, typ, "tree"))
            .directory
        else
            return error.InvalidTree;
        // Git emits BAD with success when a referenced blob is not available.
        // The entry still exists; do not mistake it for an absent path.
        const size: ?u64 = if (kind == .regular or kind == .symlink)
            if (std.mem.eql(u8, size_text, "BAD")) null else std.fmt.parseInt(u64, size_text, 10) catch return error.InvalidTree
        else if (std.mem.eql(u8, size_text, "-"))
            null
        else
            return error.InvalidTree;
        // Git can silently ignore a missing attribute blob, changing the
        // diff evidence even in a range where attributes never changed.
        if (kind == .regular and size == null and std.mem.eql(u8, std.fs.path.basename(path), ".gitattributes")) return error.MissingPinnedAttributes;
        if (entries.count() >= max_entries) return error.TreeTooLarge;
        const slot = try entries.getOrPut(a, path);
        if (slot.found_existing) return error.InvalidTree;
        slot.value_ptr.* = .{ .kind = kind, .oid = oid, .size = size };
    }
}

fn validBlob(oid: []const u8, content: []const u8) bool {
    var header_buf: [64]u8 = undefined;
    const header = std.fmt.bufPrint(&header_buf, "blob {d}\x00", .{content.len}) catch unreachable;
    if (oid.len == 40) {
        var hash = std.crypto.hash.Sha1.init(.{});
        hash.update(header);
        hash.update(content);
        var digest: [20]u8 = undefined;
        hash.final(&digest);
        return std.mem.eql(u8, oid, &std.fmt.bytesToHex(digest, .lower));
    }
    var hash = std.crypto.hash.sha2.Sha256.init(.{});
    hash.update(header);
    hash.update(content);
    var digest: [32]u8 = undefined;
    hash.final(&digest);
    return std.mem.eql(u8, oid, &std.fmt.bytesToHex(digest, .lower));
}

test "raw tree paths, kinds and malformed metadata" {
    std.testing.refAllDecls(Tree);
    const a = std.testing.allocator;
    var entries: std.StringHashMapUnmanaged(Entry) = .empty;
    defer entries.deinit(a);
    const oid = "0123456789012345678901234567890123456789";
    const data = "040000 tree " ++ oid ++ " -\t.config\x00" ++
        "100644 blob " ++ oid ++ " 3\t.config/a\t\n\xff\x00" ++
        "120000 blob " ++ oid ++ " 1\tlink\x00" ++
        "160000 commit " ++ oid ++ " -\tsub\x00";
    try parse(a, &entries, data);
    const regular = entries.get(".config/a\t\n\xff").?;
    try std.testing.expectEqual(.regular, regular.kind);
    try std.testing.expectEqual(@as(?u64, 3), regular.size);
    try std.testing.expectEqualStrings(oid, regular.oid);
    try std.testing.expectEqual(.directory, entries.get(".config").?.kind);
    try std.testing.expectEqual(.symlink, entries.get("link").?.kind);
    try std.testing.expectEqual(.gitlink, entries.get("sub").?.kind);
    try std.testing.expect(entries.get(".config/a") == null);
    try parse(a, &entries, "100644 blob " ++ oid ++ " BAD\tx\x00");
    try std.testing.expect(entries.get("x").?.size == null);
    try std.testing.expectError(error.InvalidTree, parse(a, &entries, "100644 blob " ++ oid ++ " invalid\ty\x00"));
    try std.testing.expectError(error.InvalidTree, parse(a, &entries, "100644 blob " ++ oid ++ " 1\tx"));
    try std.testing.expectError(error.InvalidTree, parse(a, &entries, "120000 blob " ++ oid ++ " 1\tlink\x00"));
}

fn allocationExercise(a: Allocator) !void {
    var entries: std.StringHashMapUnmanaged(Entry) = .empty;
    defer entries.deinit(a);
    try parse(a, &entries, "100644 blob 0123456789012345678901234567890123456789 1\ta\x00");
}

test "metadata allocation failures clean up" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, allocationExercise, .{});
}

test "blob hash detects corruption for both object formats" {
    try std.testing.expect(validBlob("e69de29bb2d1d6434b8b29ae775ad8c2e48c5391", ""));
    try std.testing.expect(validBlob("473a0f4c3be8a93681a267e3b1e9a7dcda1185436fe141f7749120a303721813", ""));
    try std.testing.expect(!validBlob("e69de29bb2d1d6434b8b29ae775ad8c2e48c5391", "x"));
}
