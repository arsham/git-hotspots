const std = @import("std");
const git_history = @import("git_history.zig");
const git_path = @import("git_path.zig");

const Investigation = @import("git_investigation.zig").Investigation;
const git_runner = @import("git_runner.zig");

pub const file_log_args = [_][]const u8{
    "log", "--format=%x00%H%x09%ct", "--numstat", "-z", "--find-renames=40%", "--no-ext-diff", "--no-textconv", "--no-color", "--diff-merges=off", "--no-show-signature",
};

pub const Bounds = struct {
    max_commits: usize = 50_000,
    max_changed_file_rows: usize = 500_000,
};

pub const LogParser = struct {
    allocator: std.mem.Allocator,
    map: *std.StringHashMap(git_history.FileAgg),
    commit_paths: *std.array_list.Managed([]const u8),
    outside_include_paths: *std.StringHashMap(void),
    outside_include_change_count: *usize,
    excluded_paths: *std.StringHashMap(void),
    excluded_change_count: *usize,
    include_prefixes: []const []const u8,
    exclude_prefixes: []const []const u8,
    aliases: *std.StringHashMap([]u8),
    bounds: Bounds,
    pending: std.array_list.Managed(u8),
    rename_from: std.array_list.Managed(u8),
    framing: Framing = .{},
    cur_hash: [12]u8 = undefined,
    cur_ts: i64 = 0,
    commit_count: usize = 0,
    changed_file_row_count: usize = 0,
    commit_bound_exceeded: bool = false,
    changed_file_bound_exceeded: bool = false,
    rename_detected: bool = false,
    partial_lineage: bool = false,

    pub fn init(
        allocator: std.mem.Allocator,
        map: *std.StringHashMap(git_history.FileAgg),
        commit_paths: *std.array_list.Managed([]const u8),
        outside_include_paths: *std.StringHashMap(void),
        outside_include_change_count: *usize,
        excluded_paths: *std.StringHashMap(void),
        excluded_change_count: *usize,
        include_prefixes: []const []const u8,
        exclude_prefixes: []const []const u8,
        aliases: *std.StringHashMap([]u8),
    ) LogParser {
        return initBounded(allocator, map, commit_paths, outside_include_paths, outside_include_change_count, excluded_paths, excluded_change_count, include_prefixes, exclude_prefixes, aliases, .{});
    }

    pub fn initBounded(
        allocator: std.mem.Allocator,
        map: *std.StringHashMap(git_history.FileAgg),
        commit_paths: *std.array_list.Managed([]const u8),
        outside_include_paths: *std.StringHashMap(void),
        outside_include_change_count: *usize,
        excluded_paths: *std.StringHashMap(void),
        excluded_change_count: *usize,
        include_prefixes: []const []const u8,
        exclude_prefixes: []const []const u8,
        aliases: *std.StringHashMap([]u8),
        bounds: Bounds,
    ) LogParser {
        return .{
            .allocator = allocator,
            .map = map,
            .commit_paths = commit_paths,
            .outside_include_paths = outside_include_paths,
            .outside_include_change_count = outside_include_change_count,
            .excluded_paths = excluded_paths,
            .excluded_change_count = excluded_change_count,
            .include_prefixes = include_prefixes,
            .exclude_prefixes = exclude_prefixes,
            .aliases = aliases,
            .bounds = bounds,
            .pending = std.array_list.Managed(u8).init(allocator),
            .rename_from = std.array_list.Managed(u8).init(allocator),
        };
    }

    pub fn deinit(self: *LogParser) void {
        self.pending.deinit();
        self.rename_from.deinit();
    }

    pub fn feed(self: *LogParser, data: []const u8) !void {
        var rest = data;
        while (std.mem.indexOfScalar(u8, rest, 0)) |nul| {
            const segment = rest[0..nul];
            if (segment.len > max_field_bytes - self.pending.items.len) return error.StreamTooLong;
            if (self.pending.items.len == 0) {
                try self.processField(segment);
            } else {
                try self.pending.appendSlice(segment);
                try self.processField(self.pending.items);
                self.pending.clearRetainingCapacity();
            }
            rest = rest[nul + 1 ..];
        }
        if (rest.len > max_field_bytes - self.pending.items.len) return error.StreamTooLong;
        try self.pending.appendSlice(rest);
    }

    pub fn finish(self: *LogParser) !void {
        if (self.pending.items.len != 0 or !self.framing.complete()) return error.GitFailed;
        try git_history.finishCommit(self.allocator, self.map, self.commit_paths.items);
    }

    fn processField(self: *LogParser, field: []const u8) !void {
        switch (try self.framing.next(field)) {
            .none => {},
            .header => |header| {
                try git_history.finishCommit(self.allocator, self.map, self.commit_paths.items);
                self.commit_paths.clearRetainingCapacity();
                if (self.commit_count >= self.bounds.max_commits) {
                    self.commit_bound_exceeded = true;
                    return;
                }
                @memcpy(&self.cur_hash, header.oid[0..self.cur_hash.len]);
                self.cur_ts = header.timestamp;
                self.commit_count += 1;
            },
            .file => |row| if (self.acceptRow()) try self.applyNumstat(row, null),
            .rename_from => |path| if (self.acceptRow()) try self.rename_from.appendSlice(path),
            .rename_to => |row| if (self.rename_from.items.len != 0) {
                try self.applyNumstat(row, self.rename_from.items);
                self.rename_from.clearRetainingCapacity();
            },
        }
    }

    fn acceptRow(self: *LogParser) bool {
        if (self.commit_bound_exceeded) return false;
        if (self.changed_file_row_count >= self.bounds.max_changed_file_rows) {
            self.changed_file_bound_exceeded = true;
            return false;
        }
        self.changed_file_row_count += 1;
        return true;
    }

    fn applyNumstat(self: *LogParser, row: Numstat, old_path: ?[]const u8) !void {
        const allocator = self.allocator;
        var canonical: ?[]u8 = null;
        defer if (canonical) |owned| allocator.free(owned);
        var row_lineage_partial = false;
        if (old_path) |old| {
            self.rename_detected = true;
            const old_ok = git_path.pathPassesFilters(old, self.include_prefixes, self.exclude_prefixes);
            const new_ok = git_path.pathPassesFilters(row.path, self.include_prefixes, self.exclude_prefixes);
            if (old_ok and new_ok) {
                canonical = try git_history.resolveAliasOwned(allocator, self.aliases, row.path);
                try git_history.putAlias(allocator, self.aliases, old, canonical.?);
                try git_history.addAliasToAgg(allocator, self.map, canonical.?, old);
            } else {
                self.partial_lineage = true;
                row_lineage_partial = true;
                if (!old_ok) try git_path.noteFilteredPath(allocator, old, self.outside_include_paths, self.outside_include_change_count, self.excluded_paths, self.excluded_change_count, self.include_prefixes, self.exclude_prefixes);
            }
        } else if (self.aliases.contains(row.path)) {
            canonical = try git_history.resolveAliasOwned(allocator, self.aliases, row.path);
        }
        const path: []const u8 = canonical orelse row.path;
        if (!git_path.pathPassesFilters(path, self.include_prefixes, self.exclude_prefixes)) {
            try git_path.noteFilteredPath(allocator, path, self.outside_include_paths, self.outside_include_change_count, self.excluded_paths, self.excluded_change_count, self.include_prefixes, self.exclude_prefixes);
            return;
        }
        const agg = self.map.getPtr(path) orelse blk: {
            try self.map.ensureUnusedCapacity(1);
            const owned_key = try allocator.dupe(u8, path);
            errdefer allocator.free(owned_key);
            const agg_init = try git_history.newAgg(allocator, path);
            self.map.putAssumeCapacityNoClobber(owned_key, agg_init);
            break :blk self.map.getPtr(path).?;
        };
        if (row_lineage_partial) agg.lineage_partial = true;
        agg.change_count += 1;
        if (self.cur_ts >= agg.last_ts) {
            const last_commit = try allocator.dupe(u8, &self.cur_hash);
            allocator.free(agg.last_commit);
            agg.last_commit = last_commit;
            agg.last_ts = self.cur_ts;
        }
        if (row.counts.additions) |add| {
            agg.additions += add;
            agg.deletions += row.counts.deletions.?;
        } else {
            agg.binary_count += 1;
        }
        if (agg.evidence.items.len < 3) {
            const evidence_commit = try allocator.dupe(u8, &self.cur_hash);
            errdefer allocator.free(evidence_commit);
            try agg.evidence.append(.{ .commit = evidence_commit, .timestamp = self.cur_ts, .additions = row.counts.additions, .deletions = row.counts.deletions });
        }
        try self.commit_paths.append(agg.path);
    }
};

const max_field_bytes = 50 * 1024 * 1024; // Match the pinned tree command's stdout budget.
const Counts = struct { additions: ?u64, deletions: ?u64 };
const Numstat = struct { counts: Counts, path: []const u8 };

/// Shared grammar for streaming aggregation and tentative batch validation.
/// With tformat and -z, each header is NUL-prefixed and NUL-terminated. Git
/// inserts LF before the first numstat row only. Rename rows have an empty
/// path after the counts, then two non-empty raw fields, neither a header.
pub const Framing = struct {
    state: enum { start, header, first_row, row, rename_from, rename_to } = .start,
    rename_counts: Counts = undefined,

    const Field = union(enum) {
        none,
        header: struct { oid: []const u8, timestamp: i64 },
        file: Numstat,
        rename_from: []const u8,
        rename_to: Numstat,
    };

    pub fn next(self: *Framing, field: []const u8) error{GitFailed}!Field {
        switch (self.state) {
            .start, .first_row, .row => {},
            .header => {
                const oid, const time = std.mem.cutScalar(u8, field, '\t') orelse return error.GitFailed;
                if (!isCommitObjectId(oid)) return error.GitFailed;
                const timestamp = std.fmt.parseInt(i64, time, 10) catch return error.GitFailed;
                self.state = .first_row;
                return .{ .header = .{ .oid = oid, .timestamp = timestamp } };
            },
            .rename_from => {
                if (field.len == 0) return error.GitFailed;
                self.state = .rename_to;
                return .{ .rename_from = field };
            },
            .rename_to => {
                if (field.len == 0) return error.GitFailed;
                self.state = .row;
                return .{ .rename_to = .{ .counts = self.rename_counts, .path = field } };
            },
        }
        if (field.len == 0) {
            self.state = .header;
            return .none;
        }
        if (self.state == .start) return error.GitFailed;
        const stats_row = if (self.state == .first_row)
            std.mem.cutPrefix(u8, field, "\n") orelse return error.GitFailed
        else
            field;
        const add, const tail = std.mem.cutScalar(u8, stats_row, '\t') orelse return error.GitFailed;
        const del, const path = std.mem.cutScalar(u8, tail, '\t') orelse return error.GitFailed;
        const counts: Counts = if (std.mem.eql(u8, add, "-") and std.mem.eql(u8, del, "-"))
            .{ .additions = null, .deletions = null }
        else
            .{
                .additions = std.fmt.parseInt(u64, add, 10) catch return error.GitFailed,
                .deletions = std.fmt.parseInt(u64, del, 10) catch return error.GitFailed,
            };
        if (path.len == 0) {
            self.rename_counts = counts;
            self.state = .rename_from;
            return .none;
        }
        self.state = .row;
        return .{ .file = .{ .counts = counts, .path = path } };
    }

    pub fn complete(self: Framing) bool {
        return switch (self.state) {
            .start, .first_row, .row => true,
            .header, .rename_from, .rename_to => false,
        };
    }
};

const git_stderr_limit = 1024 * 1024;

fn isCommitObjectId(value: []const u8) bool {
    if (value.len != 40 and value.len != 64) return false;
    for (value) |c| {
        if (!std.ascii.isHex(c)) return false;
    }
    return true;
}

pub fn streamGitLog(
    allocator: std.mem.Allocator,
    io: std.Io,
    investigation: *const Investigation,
    args: []const []const u8,
    parser: anytype,
) !void {
    var argv = std.array_list.Managed([]const u8).init(allocator);
    defer argv.deinit();
    const committed = investigation.committed();
    try argv.appendSlice(&git_runner.read_args);
    try argv.appendSlice(committed.globals);
    try argv.appendSlice(&.{ investigation.attr_source, "-c", Investigation.attrs_config, "-C", committed.dir });
    try argv.appendSlice(args);

    var child = try std.process.spawn(io, .{ .argv = argv.items, .environ_map = committed.env, .stdin = .ignore, .stdout = .pipe, .stderr = .pipe });
    defer child.kill(io);

    var multi_reader_buffer: std.Io.File.MultiReader.Buffer(2) = undefined;
    var multi_reader: std.Io.File.MultiReader = undefined;
    multi_reader.init(allocator, io, multi_reader_buffer.toStreams(), &.{ child.stdout.?, child.stderr.? });
    defer multi_reader.deinit();

    const stdout_reader = multi_reader.reader(0);
    const stderr_reader = multi_reader.reader(1);

    while (multi_reader.fill(1, .none)) |_| {
        const available = stdout_reader.buffered();
        if (available.len > 0) {
            try parser.feed(available);
            stdout_reader.toss(available.len);
        }
        if (stderr_reader.bufferedLen() > git_stderr_limit) return error.StreamTooLong;
    } else |err| switch (err) {
        error.EndOfStream => {},
        else => |e| return e,
    }

    const remaining = stdout_reader.buffered();
    if (remaining.len > 0) {
        try parser.feed(remaining);
        stdout_reader.toss(remaining.len);
    }
    try multi_reader.checkAnyError();

    const term = try child.wait(io);
    switch (term) {
        .exited => |code| if (code == 0) return parser.finish(),
        else => {},
    }
    return error.GitFailed;
}

test "lineage aliases canonicalize older history" {
    const allocator = std.testing.allocator;
    var map = std.StringHashMap(git_history.FileAgg).init(allocator);
    defer {
        var it = map.iterator();
        while (it.next()) |entry| git_history.deinitAgg(entry.key_ptr.*, entry.value_ptr.*, allocator);
        map.deinit();
    }
    var commit_paths = std.array_list.Managed([]const u8).init(allocator);
    defer commit_paths.deinit();
    var outside_include_paths = std.StringHashMap(void).init(allocator);
    defer outside_include_paths.deinit();
    var excluded_paths = std.StringHashMap(void).init(allocator);
    defer excluded_paths.deinit();
    var aliases = std.StringHashMap([]u8).init(allocator);
    defer {
        var it = aliases.iterator();
        while (it.next()) |entry| {
            allocator.free(entry.key_ptr.*);
            allocator.free(entry.value_ptr.*);
        }
        aliases.deinit();
    }
    var outside_include_change_count: usize = 0;
    var excluded_change_count: usize = 0;

    var parser = LogParser.init(allocator, &map, &commit_paths, &outside_include_paths, &outside_include_change_count, &excluded_paths, &excluded_change_count, &.{}, &.{}, &aliases);
    defer parser.deinit();

    try parser.feed("\x00aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\t2\x00\n1\t1\t\x00old\t.zig\x00new\t.zig\x00");
    try parser.feed("\x00bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb\t1\x00\n2\t0\told\t.zig\x00");
    try parser.finish();

    try std.testing.expect(parser.rename_detected);
    try std.testing.expect(!parser.partial_lineage);
    try std.testing.expect(map.get("old\t.zig") == null);
    const agg = map.get("new\t.zig").?;
    try std.testing.expectEqual(@as(u32, 2), agg.change_count);
    try std.testing.expectEqual(@as(u64, 3), agg.additions);
    try std.testing.expectEqual(@as(usize, 1), agg.lineage_aliases.items.len);
    try std.testing.expectEqualStrings("old\t.zig", agg.lineage_aliases.items[0]);
}

test "streaming log parser handles chunk boundaries and numstat edge cases" {
    const allocator = std.testing.allocator;
    var map = std.StringHashMap(git_history.FileAgg).init(allocator);
    defer {
        var it = map.iterator();
        while (it.next()) |entry| git_history.deinitAgg(entry.key_ptr.*, entry.value_ptr.*, allocator);
        map.deinit();
    }
    var commit_paths = std.array_list.Managed([]const u8).init(allocator);
    defer commit_paths.deinit();
    var outside_include_paths = std.StringHashMap(void).init(allocator);
    defer outside_include_paths.deinit();
    var excluded_paths = std.StringHashMap(void).init(allocator);
    defer excluded_paths.deinit();
    var aliases = std.StringHashMap([]u8).init(allocator);
    defer {
        var it = aliases.iterator();
        while (it.next()) |entry| {
            allocator.free(entry.key_ptr.*);
            allocator.free(entry.value_ptr.*);
        }
        aliases.deinit();
    }
    var outside_include_change_count: usize = 0;
    var excluded_change_count: usize = 0;

    var parser = LogParser.init(allocator, &map, &commit_paths, &outside_include_paths, &outside_include_change_count, &excluded_paths, &excluded_change_count, &.{}, &.{}, &aliases);
    defer parser.deinit();

    const stream = "\x00aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\t100\x00" ++
        "\n1\t2\t\x00src/old.zig\x00src/new.zig\x00-\t-\tbin/blob.dat\x00" ++
        "3\t4\t\"weird/tab\tname.txt\"\x004\t0\tsrc/{old.zig => new.zig}\x00" ++
        "7\t0\tsrc/\n\r\xff\x00" ++
        "\x00bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb\t200\x00" ++
        "\n5\t6\tunicode/雪.zig\x00" ++
        "\x00cccccccccccccccccccccccccccccccccccccccc\t300\x00";
    for (0..stream.len) |i| try parser.feed(stream[i..][0..1]);
    try parser.finish();

    try std.testing.expectEqual(@as(usize, 3), parser.commit_count);
    try std.testing.expectEqual(@as(usize, 6), parser.changed_file_row_count);
    try std.testing.expectEqualStrings("bbbbbbbbbbbb", map.get("unicode/雪.zig").?.last_commit);
    try std.testing.expectEqual(@as(u32, 1), map.get("src/new.zig").?.change_count);
    try std.testing.expectEqual(@as(u32, 1), map.get("bin/blob.dat").?.binary_count);
    try std.testing.expectEqual(@as(u64, 3), map.get("\"weird/tab\tname.txt\"").?.additions);
    try std.testing.expectEqual(@as(u64, 6), map.get("unicode/雪.zig").?.deletions);
    try std.testing.expectEqual(@as(u64, 4), map.get("src/{old.zig => new.zig}").?.additions);
    try std.testing.expectEqual(@as(u64, 7), map.get("src/\n\r\xff").?.additions);
    try std.testing.expectEqual(@as(u32, 1), aliases.count());
}

test "streaming log parser enforces commit and changed-file bounds deterministically" {
    const allocator = std.testing.allocator;
    var map = std.StringHashMap(git_history.FileAgg).init(allocator);
    defer {
        var it = map.iterator();
        while (it.next()) |entry| git_history.deinitAgg(entry.key_ptr.*, entry.value_ptr.*, allocator);
        map.deinit();
    }
    var commit_paths = std.array_list.Managed([]const u8).init(allocator);
    defer commit_paths.deinit();
    var outside_include_paths = std.StringHashMap(void).init(allocator);
    defer outside_include_paths.deinit();
    var excluded_paths = std.StringHashMap(void).init(allocator);
    defer excluded_paths.deinit();
    var aliases = std.StringHashMap([]u8).init(allocator);
    defer {
        var it = aliases.iterator();
        while (it.next()) |entry| {
            allocator.free(entry.key_ptr.*);
            allocator.free(entry.value_ptr.*);
        }
        aliases.deinit();
    }
    var outside_include_change_count: usize = 0;
    var excluded_change_count: usize = 0;

    var parser = LogParser.initBounded(allocator, &map, &commit_paths, &outside_include_paths, &outside_include_change_count, &excluded_paths, &excluded_change_count, &.{}, &.{}, &aliases, .{ .max_commits = 1, .max_changed_file_rows = 1 });
    defer parser.deinit();

    try parser.feed("\x00aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\t100\x00");
    try parser.feed("\n1\t0\tone.zig\x00");
    try parser.feed("2\t0\t\x00old-two.zig\x00two.zig\x00");
    try parser.feed("\x00bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb\t90\x00");
    try parser.feed("\n3\t0\tthree.zig\x00");
    try parser.finish();

    try std.testing.expect(parser.changed_file_bound_exceeded);
    try std.testing.expect(parser.commit_bound_exceeded);
    try std.testing.expectEqual(@as(usize, 1), parser.commit_count);
    try std.testing.expectEqual(@as(usize, 1), parser.changed_file_row_count);
    try std.testing.expect(map.get("one.zig") != null);
    try std.testing.expect(map.get("two.zig") == null);
    try std.testing.expect(map.get("three.zig") == null);
    try std.testing.expect(!parser.rename_detected);
    try std.testing.expectEqual(@as(u32, 0), aliases.count());
}

test "streaming log parser refuses incomplete or malformed records" {
    const allocator = std.testing.allocator;
    var map = std.StringHashMap(git_history.FileAgg).init(allocator);
    defer map.deinit();
    var commit_paths = std.array_list.Managed([]const u8).init(allocator);
    defer commit_paths.deinit();
    var outside_include_paths = std.StringHashMap(void).init(allocator);
    defer outside_include_paths.deinit();
    var excluded_paths = std.StringHashMap(void).init(allocator);
    defer excluded_paths.deinit();
    var aliases = std.StringHashMap([]u8).init(allocator);
    defer aliases.deinit();
    var outside_include_change_count: usize = 0;
    var excluded_change_count: usize = 0;
    const header = "\x00aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\t100\x00";

    for ([_][]const u8{ "\x00", header ++ "\n1\t0\tfile", header ++ "\n0\t0\t\x00from\x00" }) |data| {
        var parser = LogParser.init(allocator, &map, &commit_paths, &outside_include_paths, &outside_include_change_count, &excluded_paths, &excluded_change_count, &.{}, &.{}, &aliases);
        defer parser.deinit();
        try parser.feed(data);
        try std.testing.expectError(error.GitFailed, parser.finish());
    }
    var parser = LogParser.init(allocator, &map, &commit_paths, &outside_include_paths, &outside_include_change_count, &excluded_paths, &excluded_change_count, &.{}, &.{}, &aliases);
    defer parser.deinit();
    try std.testing.expectError(error.GitFailed, parser.feed(header ++ "\n1\t0\x00"));
}
