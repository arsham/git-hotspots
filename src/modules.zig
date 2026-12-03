const std = @import("std");
const model = @import("model.zig");
const git = @import("git.zig");
const git_log = @import("git_log.zig");
const git_path = @import("git_path.zig");
const git_runner = @import("git_runner.zig");
const cli = @import("cli.zig");
const fmt = @import("report_format.zig");
const eql = std.mem.eql;

const Evidence = struct { commit: []const u8, additions: ?u64 = null, deletions: ?u64 = null, binary_count: usize = 0 };
const Counts = struct {
    commit_count: usize = 0,
    additions: u64 = 0,
    deletions: u64 = 0,
    binary_count: usize = 0,
    evidence: []const Evidence = &.{},
};
const Tally = struct {
    counts: Counts = .{},
    last_commit: usize = 0,
    samples: [3]Evidence = undefined,
    sample_count: usize = 0,

    fn add(self: *Tally, seq: usize, commit: []const u8, additions: ?u64, deletions: ?u64) void {
        if (self.last_commit != seq) {
            self.counts.commit_count += 1;
            self.last_commit = seq;
            if (self.sample_count < self.samples.len) {
                self.samples[self.sample_count] = .{ .commit = commit };
                self.sample_count += 1;
            }
        }
        self.counts.additions += additions orelse 0;
        self.counts.deletions += deletions orelse 0;
        if (additions == null) self.counts.binary_count += 1;
        if (self.sample_count == 0) return;
        const sample = &self.samples[self.sample_count - 1];
        if (!eql(u8, sample.commit, commit)) return;
        if (additions) |n| sample.additions = (sample.additions orelse 0) + n;
        if (deletions) |n| sample.deletions = (sample.deletions orelse 0) + n;
        if (additions == null) sample.binary_count += 1;
    }

    fn view(self: *const Tally) Counts {
        var counts = self.counts;
        counts.evidence = self.samples[0..self.sample_count];
        return counts;
    }
};
const Module = struct { name: []const u8, directories: []const []const u8, tally: Tally = .{} };
const Path = struct {
    tally: Tally = .{},
    births: usize = 0,
    deaths: usize = 0,
    previous: ?[]const u8 = null,
    next: ?[]const u8 = null,
    unsafe: bool = false,
    rows: usize = 0,
};
const Row = struct {
    name: []const u8,
    counts: Counts,
    directories: ?[]const []const u8 = null,
    inspect_path: ?[]const u8 = null,
};

pub const Mapping = struct {
    modules: []Module,
    directory_index: std.StringHashMap(usize),

    fn membership(self: Mapping, path: []const u8) ?usize {
        for (path, 0..) |c, i| {
            if (c == '/') if (self.directory_index.get(path[0..i])) |index| return index;
        }
        return null;
    }
};

fn validLabel(value: []const u8) bool {
    if (value.len == 0 or !std.unicode.utf8ValidateSlice(value)) return false;
    for (value) |c| if (std.ascii.isControl(c)) return false;
    return true;
}

fn load(a: std.mem.Allocator, io: std.Io, root: []const u8) !Mapping {
    const path = try std.fs.path.join(a, &.{ root, ".git-hotspots.json" });
    const text = std.Io.Dir.cwd().readFileAlloc(io, path, a, .limited(1024 * 1024)) catch |err| switch (err) {
        error.FileNotFound => return error.ModuleSettingsMissing,
        error.StreamTooLong => return error.ModuleSettingsTooLarge,
        error.OutOfMemory => return err,
        else => return error.ModuleSettingsUnreadable,
    };
    const value = std.json.parseFromSliceLeaky(std.json.Value, a, text, .{}) catch |err| switch (err) {
        error.OutOfMemory => return err,
        else => return error.InvalidModuleSettings,
    };
    return validateMapping(a, value);
}

// Allocations and strings in the result live as long as the supplied arena and value.
pub fn validateMapping(a: std.mem.Allocator, value: std.json.Value) !Mapping {
    if (value != .object) return error.InvalidModuleSettings;
    var mapping: Mapping = .{ .modules = try a.alloc(Module, value.object.count()), .directory_index = .init(a) };
    for (value.object.keys(), value.object.values(), mapping.modules, 0..) |name, entry, *module, index| {
        if (!validLabel(name) or name[0] == '-' or entry != .array or entry.array.items.len == 0) return error.InvalidModuleSettings;
        const directories = try a.alloc([]const u8, entry.array.items.len);
        for (entry.array.items, directories) |dir, *out| {
            if (dir != .string or !validLabel(dir.string) or std.mem.indexOfScalar(u8, dir.string, '\\') != null) return error.InvalidModuleSettings;
            const directory = if (std.mem.endsWith(u8, dir.string, "/")) dir.string[0 .. dir.string.len - 1] else dir.string;
            var segments = std.mem.splitScalar(u8, directory, '/');
            while (segments.next()) |segment| {
                if (segment.len == 0 or eql(u8, segment, ".") or eql(u8, segment, "..") or std.mem.indexOfScalar(u8, segment, ':') != null) return error.InvalidModuleSettings;
            }
            const slot = try mapping.directory_index.getOrPut(directory);
            if (slot.found_existing) return error.OverlappingModuleSettings;
            slot.value_ptr.* = index;
            out.* = directory;
        }
        module.* = .{ .name = name, .directories = directories };
    }
    var dirs = mapping.directory_index.keyIterator();
    while (dirs.next()) |dir| {
        if (mapping.membership(dir.*) != null) return error.OverlappingModuleSettings;
    }
    return mapping;
}

test "mapping validation accepts empty and normal mappings" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const empty = try std.json.parseFromSliceLeaky(std.json.Value, a, "{}", .{});
    const empty_mapping = try validateMapping(a, empty);
    try std.testing.expectEqual(@as(usize, 0), empty_mapping.modules.len);

    const value = try std.json.parseFromSliceLeaky(std.json.Value, a, "{\"Core\":[\"src/\",\"lib\"]}", .{});
    const mapping = try validateMapping(a, value);
    try std.testing.expectEqual(@as(?usize, 0), mapping.membership("src/main.zig"));
    try std.testing.expectEqual(@as(?usize, null), mapping.membership("src-other/main.zig"));
}

test "mapping validation rejects invalid and overlapping directories" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_][]const u8{ "[]", "{\"Core\":[]}", "{\"-Core\":[\"src\"]}", "{\"Core\":[\"../src\"]}" }) |text| {
        const value = try std.json.parseFromSliceLeaky(std.json.Value, a, text, .{});
        try std.testing.expectError(error.InvalidModuleSettings, validateMapping(a, value));
    }
    for ([_][]const u8{ "{\"Core\":[\"src\",\"src/\"]}", "{\"Core\":[\"src\"],\"Other\":[\"src/nested\"]}" }) |text| {
        const value = try std.json.parseFromSliceLeaky(std.json.Value, a, text, .{});
        try std.testing.expectError(error.OverlappingModuleSettings, validateMapping(a, value));
    }
}

fn stringLess(_: void, left: []const u8, right: []const u8) bool {
    return std.mem.order(u8, left, right) == .lt;
}

const Parser = struct {
    a: std.mem.Allocator,
    cfg: model.Config,
    mapping: Mapping,
    selected: ?usize,
    paths: std.StringHashMap(Path),
    unmapped: Tally = .{},
    pending: std.ArrayList(u8) = .empty,
    state: enum { record, commit, raw_path, raw_destination, rename_source, rename_destination } = .record,
    raw_status: u8 = 0,
    old_path: []const u8 = "",
    additions: ?u64 = null,
    deletions: ?u64 = null,
    hash: []const u8 = "",
    commits: usize = 0,
    rows: usize = 0,
    bounded: bool = false,
    bounds: git_log.Bounds = .{},

    pub fn feed(self: *Parser, data: []const u8) !void {
        if (self.bounded) return;
        var rest = data;
        while (std.mem.indexOfScalar(u8, rest, 0)) |end| {
            if (self.pending.items.len == 0) {
                try self.token(rest[0..end]);
            } else {
                try self.pending.appendSlice(self.a, rest[0..end]);
                try self.token(self.pending.items);
                self.pending.clearRetainingCapacity();
            }
            if (self.bounded) return;
            rest = rest[end + 1 ..];
        }
        try self.pending.appendSlice(self.a, rest);
    }

    pub fn finish(self: *Parser) !void {
        if (!self.bounded and (self.pending.items.len != 0 or self.state != .record)) return error.InvalidModuleHistory;
    }

    fn token(self: *Parser, bytes: []const u8) !void {
        switch (self.state) {
            .commit => {
                if (bytes.len != 40 and bytes.len != 64) return error.InvalidModuleHistory;
                for (bytes) |c| if (!std.ascii.isHex(c)) return error.InvalidModuleHistory;
                if (self.commits == self.bounds.max_commits) {
                    self.bounded = true;
                    return;
                }
                self.commits += 1;
                self.hash = try self.a.dupe(u8, bytes);
                self.state = .record;
            },
            .raw_path => {
                if (bytes.len == 0) return error.InvalidModuleHistory;
                if (self.raw_status == 'R' or self.raw_status == 'C') {
                    self.old_path = if (self.selected != null and self.raw_status == 'R') try self.pathKey(bytes) else "";
                    self.state = .raw_destination;
                } else {
                    if (self.selected != null and (self.raw_status == 'A' or self.raw_status == 'D')) {
                        const key = try self.pathKey(bytes);
                        const path = self.paths.getPtr(key).?;
                        if (self.raw_status == 'A') path.births += 1 else path.deaths += 1;
                    }
                    self.state = .record;
                }
            },
            .raw_destination => {
                if (bytes.len == 0) return error.InvalidModuleHistory;
                if (self.selected != null) {
                    const dest = try self.pathKey(bytes);
                    const new = self.paths.getPtr(dest).?;
                    new.births += 1;
                    if (self.raw_status == 'R') {
                        const old = self.paths.getPtr(self.old_path).?;
                        old.deaths += 1;
                        if (old.next != null or new.previous != null or !self.inScope(dest) or !self.inScope(self.old_path)) {
                            old.unsafe = true;
                            new.unsafe = true;
                        }
                        old.next = dest;
                        new.previous = self.old_path;
                    }
                }
                self.state = .record;
            },
            .rename_source => {
                if (bytes.len == 0) return error.InvalidModuleHistory;
                try self.add(bytes, if (self.additions != null) 0 else null, self.deletions);
                self.state = .rename_destination;
            },
            .rename_destination => {
                if (bytes.len == 0) return error.InvalidModuleHistory;
                try self.add(bytes, self.additions, if (self.deletions != null) 0 else null);
                self.state = .record;
            },
            .record => {
                if (bytes.len == 0) {
                    self.state = .commit;
                    return;
                }
                if (self.hash.len == 0) return error.InvalidModuleHistory;
                const record = std.mem.trimStart(u8, bytes, "\n");
                if (std.mem.startsWith(u8, record, ":")) {
                    const status = (std.mem.lastIndexOfScalar(u8, record, ' ') orelse return error.InvalidModuleHistory) + 1;
                    if (status >= record.len) return error.InvalidModuleHistory;
                    self.raw_status = record[status];
                    self.state = .raw_path;
                    return;
                }
                if (self.rows == self.bounds.max_changed_file_rows) {
                    self.bounded = true;
                    return;
                }
                self.rows += 1;
                var fields = std.mem.splitScalar(u8, record, '\t');
                const adds = fields.next() orelse return error.InvalidModuleHistory;
                const dels = fields.next() orelse return error.InvalidModuleHistory;
                const path = fields.rest();
                self.additions = if (eql(u8, adds, "-")) null else try std.fmt.parseInt(u64, adds, 10);
                self.deletions = if (eql(u8, dels, "-")) null else try std.fmt.parseInt(u64, dels, 10);
                if (path.len == 0) {
                    self.state = .rename_source;
                } else {
                    try self.add(path, self.additions, self.deletions);
                }
            },
        }
    }

    fn pathKey(self: *Parser, path: []const u8) ![]const u8 {
        if (self.paths.getKey(path)) |key| return key;
        const key = try self.a.dupe(u8, path);
        try self.paths.put(key, .{});
        return key;
    }

    fn inScope(self: *const Parser, path: []const u8) bool {
        return git_path.pathPassesFilters(path, self.cfg.include_prefixes, self.cfg.exclude_prefixes);
    }

    fn add(self: *Parser, path: []const u8, additions: ?u64, deletions: ?u64) !void {
        if (!self.inScope(path)) return;
        const tally = if (self.mapping.membership(path)) |idx| &self.mapping.modules[idx].tally else &self.unmapped;
        tally.add(self.commits, self.hash, additions, deletions);
        if (self.selected != null) {
            const key = try self.pathKey(path);
            const entry = self.paths.getPtr(key).?;
            entry.rows += 1;
            entry.tally.add(self.commits, self.hash, additions, deletions);
        }
    }
};

fn rowLess(_: void, left: Row, right: Row) bool {
    if (left.counts.commit_count != right.counts.commit_count) return left.counts.commit_count > right.counts.commit_count;
    return stringLess({}, left.name, right.name);
}

// A raw chain must have no observed reuse or scope break. Also require the
// ordinary inspect resolver to have exactly the same membership and totals.
fn inspectLink(p: *const Parser, historical: []const u8, files: std.StringHashMap(*const model.Result), ambiguous: std.StringHashMap(void)) !?[]const u8 {
    const row = files.get(historical) orelse return null;
    if (row.lineage_partial or ambiguous.contains(historical) or ambiguous.contains(row.path)) return null;
    var names = try std.ArrayList([]const u8).initCapacity(p.a, row.lineage_aliases.len + 1);
    defer names.deinit(p.a);
    names.appendAssumeCapacity(row.path);
    try names.appendSlice(p.a, row.lineage_aliases);
    var adds: u64 = 0;
    var dels: u64 = 0;
    var count: usize = 0;
    var edges: usize = 0;
    for (names.items) |name| {
        const path = p.paths.get(name) orelse return null;
        if (path.unsafe or path.births > 1 or path.deaths > 1 or path.rows == 0) return null;
        if (path.next) |next| {
            if (eql(u8, name, row.path) or files.get(next) != row or ambiguous.contains(next)) return null;
            edges += 1;
        } else if (!eql(u8, name, row.path)) return null;
        adds += path.tally.counts.additions;
        dels += path.tally.counts.deletions;
        count += path.rows;
    }
    if (edges != names.items.len - 1 or adds != row.additions or dels != row.deletions or
        count - edges != row.change_count) return null;
    if (!std.unicode.utf8ValidateSlice(row.path)) return null;
    const argument = try std.mem.replaceOwned(u8, p.a, row.path, "\t", "\\t");
    if (eql(u8, argument, "--help") or eql(u8, argument, "-h")) return null;
    const accepted = cli.normalizeInspectPath(p.a, argument) catch |err| switch (err) {
        error.InvalidPrefix => return null,
        else => return err,
    };
    if (!eql(u8, accepted, row.path)) return null;
    return argument;
}

fn populateLinks(p: *const Parser, io: std.Io, rows: []Row, head: []const u8, base: ?[]const u8) !void {
    var cfg = p.cfg;
    cfg.modules = null;
    cfg.since = base;
    cfg.limit = p.bounds.max_changed_file_rows;
    var files = git.analyzeForInspectLinks(p.a, io, cfg, head) catch |err| switch (err) {
        error.GitFailed, error.InvalidCharacter, error.Overflow => return,
        else => return err,
    };
    defer files.deinit();
    if (!eql(u8, files.history.head, head) or files.history.commit_count != p.commits) return;
    var paths = std.StringHashMap(*const model.Result).init(p.a);
    var ambiguous = std.StringHashMap(void).init(p.a);
    for (files.results) |*row| {
        const key = try paths.getOrPut(row.path);
        if (key.found_existing) try ambiguous.put(row.path, {});
        key.value_ptr.* = row;
        for (row.lineage_aliases) |alias| {
            const entry = try paths.getOrPut(alias);
            if (entry.found_existing) try ambiguous.put(alias, {});
            entry.value_ptr.* = row;
        }
    }
    for (rows) |*row| if (try inspectLink(p, row.name, paths, ambiguous)) |link| {
        row.inspect_path = link;
    };
}

const Output = struct {
    schema_version: []const u8 = "1",
    mode: []const u8,
    module: ?[]const u8,
    directories: ?[]const []const u8,
    history: struct {
        head: []const u8,
        range: ?[]const u8,
        commit_count: usize,
        is_shallow: bool,
        is_partial: bool,
        is_bounded: bool,
        auto_fetch: bool = false,
    },
    scope: struct {
        selected_scope: []const u8,
        include_prefixes: []const []const u8,
        exclude_prefixes: []const []const u8,
    },
    limit: usize,
    total_rows: usize,
    rows: []const Row,
    unmapped: Counts,
    caveats: []const []const u8,
};

pub fn run(gpa: std.mem.Allocator, io: std.Io, cfg: model.Config, project_mapping: ?Mapping, writer: *std.Io.Writer, progress: ?*std.Io.Writer) !void {
    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    const root = if (cfg.resolved_root) |resolved| resolved else root: {
        const bare = git_runner.runGitOk(a, io, cfg.repo_path, &.{ "rev-parse", "--is-bare-repository" }) catch |err| switch (err) {
            error.GitFailed => return error.NotGitRepository,
            else => return err,
        };
        if (eql(u8, bare, "true\n")) return error.BareRepository;
        const root_out = try git_runner.runGitOk(a, io, cfg.repo_path, &.{ "rev-parse", "--show-toplevel" });
        break :root std.mem.trimEnd(u8, root_out, "\n");
    };
    const mapping = if (project_mapping) |mapping| mapping else try load(a, io, root);
    const modules = mapping.modules;
    const selected: ?usize = switch (cfg.modules.?) {
        .list => null,
        .detail => |name| for (modules, 0..) |module, idx| {
            if (eql(u8, module.name, name)) break idx;
        } else return error.UnknownModule,
    };
    const head_out = git_runner.runGitOk(a, io, cfg.repo_path, &.{ "rev-parse", "--verify", "HEAD" }) catch |err| switch (err) {
        error.GitFailed => return error.EmptyRepository,
        else => return err,
    };
    const head = std.mem.trimEnd(u8, head_out, "\n");
    const shallow = eql(u8, try git_runner.runGitOk(a, io, cfg.repo_path, &.{ "rev-parse", "--is-shallow-repository" }), "true\n");
    const partial = try git.isPartialClone(a, io, cfg.repo_path);
    var args: std.ArrayList([]const u8) = .empty;
    // Git display settings must not hide root changes or inject signature text.
    // Inspect-link replay keeps the ordinary file resolver's root diff policy.
    try args.appendSlice(a, &.{
        "log",                "--format=%x00%H", "--numstat",     "-z",         "--root",            "--no-show-signature",
        "--find-renames=40%", "--no-ext-diff",   "--no-textconv", "--no-color", "--diff-merges=off",
    });
    if (selected != null) try args.append(a, "--raw");
    const range = if (cfg.since) |since| try std.fmt.allocPrint(a, "{s}..HEAD", .{since}) else null;
    const base = if (cfg.since) |since| blk: {
        const commit_ref = try std.fmt.allocPrint(a, "{s}^{{commit}}", .{since});
        const base_out = git_runner.runGitOk(a, io, cfg.repo_path, &.{ "--no-lazy-fetch", "rev-parse", "--verify", "--end-of-options", commit_ref }) catch |err| switch (err) {
            error.GitFailed => return error.InvalidSince,
            else => return err,
        };
        break :blk std.mem.trimEnd(u8, base_out, "\n");
    } else null;
    const revision = if (base) |pin| try std.fmt.allocPrint(a, "{s}..{s}", .{ pin, head }) else head;
    try args.appendSlice(a, &.{ revision, "--" });
    var parser = Parser{ .a = a, .cfg = cfg, .mapping = mapping, .selected = selected, .paths = .init(a) };
    if (progress) |out| {
        try out.writeAll("progress: reading Git history for saved modules\n");
        try out.flush();
    }
    try git_log.streamGitLog(a, io, root, args.items, &parser, true, null);

    var rows: std.ArrayList(Row) = .empty;
    if (selected) |idx| {
        var it = parser.paths.iterator();
        while (it.next()) |entry| {
            if (entry.value_ptr.rows != 0 and mapping.membership(entry.key_ptr.*) == idx)
                try rows.append(a, .{ .name = entry.key_ptr.*, .counts = entry.value_ptr.tally.view() });
        }
    } else {
        for (modules) |*module| if (module.tally.counts.commit_count != 0) {
            try rows.append(a, .{ .name = module.name, .counts = module.tally.view(), .directories = module.directories });
        };
    }
    std.mem.sort(Row, rows.items, {}, rowLess);
    const shown = rows.items[0..@min(rows.items.len, cfg.limit)];
    if (selected != null and shown.len != 0 and !parser.bounded) try populateLinks(&parser, io, shown, head, base);

    var caveats: std.ArrayList([]const u8) = .empty;
    if (shallow) try caveats.append(a, "History is shallow; earlier commits could not be observed (no fetch).");
    if (partial) try caveats.append(a, "History may be partial/promisor; missing objects are not fetched.");
    if (parser.bounded) try caveats.append(a, "Git history scan bound reached; trailing history was not observed.");
    try caveats.append(a, "Only Git-detected renames are used; copies, splits and symbol moves are not tracked. Merge commits have no per-parent diffs in this scan.");
    if (shown.len < rows.items.len) try caveats.append(a, "Display limit hides lower-ranked rows; counts are not truncated.");
    const output: Output = .{
        .mode = if (selected == null) "modules" else "module",
        .module = if (selected) |idx| modules[idx].name else null,
        .directories = if (selected) |idx| modules[idx].directories else null,
        .history = .{ .head = head, .range = range, .commit_count = parser.commits, .is_shallow = shallow, .is_partial = partial, .is_bounded = parser.bounded },
        .scope = .{ .selected_scope = model.scopePresetName(cfg.scope), .include_prefixes = cfg.include_prefixes, .exclude_prefixes = cfg.exclude_prefixes },
        .limit = cfg.limit,
        .total_rows = rows.items.len,
        .rows = shown,
        .unmapped = parser.unmapped.view(),
        .caveats = caveats.items,
    };
    if (cfg.format == .json) {
        try std.json.Stringify.value(output, .{ .whitespace = .indent_2 }, writer);
        try writer.writeByte('\n');
    } else try renderTable(writer, output);
}

fn renderTable(w: *std.Io.Writer, out: Output) !void {
    if (out.module) |name| {
        try w.writeAll("Contributing historical paths in ");
        try fmt.jsonString(w, name);
        try w.writeByte(' ');
        try fmt.stringArray(w, out.directories.?);
        try w.writeByte('\n');
    } else try w.writeAll("Saved modules by distinct observed commits\n");
    try w.print("Scope: {s}; HEAD {s}; range {s}; {d} observed commits; no auto-fetch\nInclude prefixes: ", .{
        out.scope.selected_scope, out.history.head, out.history.range orelse "all reachable", out.history.commit_count,
    });
    try fmt.stringArray(w, out.scope.include_prefixes);
    try w.writeAll("\nExclude prefixes: ");
    try fmt.stringArray(w, out.scope.exclude_prefixes);
    try w.print("\nShowing {d} of {d} (limit {d}); up to 3 commit samples per row\n", .{ out.rows.len, out.total_rows, out.limit });
    if (out.rows.len == 0) try w.writeAll("No observed activity in this selection.\n");
    for (out.rows, 1..) |row, rank| {
        try w.print("{d}. ", .{rank});
        try std.json.Stringify.value(row.name, .{}, w);
        if (row.directories) |dirs| {
            try w.writeByte(' ');
            try fmt.stringArray(w, dirs);
        }
        try renderCounts(w, row.counts);
        if (out.module != null) {
            try w.writeAll("   Inspect path: ");
            if (row.inspect_path) |link| try fmt.jsonString(w, link) else try w.writeAll("unavailable in the selected history/scope");
            try w.writeByte('\n');
        }
    }
    try w.writeAll("Unmapped (not ranked)");
    try renderCounts(w, out.unmapped);
    if (out.module != null) {
        try w.writeAll("Use --inspect PATH with the same scope and range for the file's whole observed history, not only this module contribution.\n");
    } else try w.writeAll("Use --module NAME with the same scope and range to see contributing paths.\n");
    try w.writeAll("Counts are investigation prompts, not judgements. Commit counts are not additive across modules or paths.\n");
    for (out.caveats) |caveat| try w.print("Caveat: {s}\n", .{caveat});
}

fn renderCounts(w: *std.Io.Writer, counts: Counts) !void {
    try w.print(": {d} commits, +{d}/-{d}, {d} binary endpoints\n", .{ counts.commit_count, counts.additions, counts.deletions, counts.binary_count });
    for (counts.evidence) |ev| {
        if (ev.additions) |adds| {
            try w.print("   {s} +{d}/-{d} ({d} binary endpoints)\n", .{ ev.commit, adds, ev.deletions.?, ev.binary_count });
        } else try w.print("   {s} {d} binary endpoints (no line counts)\n", .{ ev.commit, ev.binary_count });
    }
}
