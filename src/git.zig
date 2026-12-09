const std = @import("std");
const model = @import("model.zig");
const scoring = @import("scoring.zig");
const Investigation = @import("git_investigation.zig").Investigation;
const git_path = @import("git_path.zig");
const git_history = @import("git_history.zig");
const git_log = @import("git_log.zig");
const git_inspect_batches = @import("git_inspect_batches.zig");
const Tree = @import("pinned_tree.zig").Tree;

pub const AnalyzeError = anyerror;

fn freeResult(allocator: std.mem.Allocator, r: *model.Result) void {
    allocator.free(r.path);
    for (r.lineage_aliases) |alias| allocator.free(alias);
    allocator.free(r.lineage_aliases);
    allocator.free(r.last_changed_commit);
    for (r.cochanges) |cc| allocator.free(cc.path);
    allocator.free(r.cochanges);
    for (r.caveats) |c| allocator.free(c);
    allocator.free(r.caveats);
    for (r.evidence) |ev| allocator.free(ev.commit);
    allocator.free(r.evidence);
}

fn isTrueText(text: []const u8) bool {
    return std.mem.eql(u8, std.mem.trim(u8, text, "\r\n "), "true");
}

// Git config exits with 1 and no diagnostic when a query has no matches.
fn configMatches(allocator: std.mem.Allocator, io: std.Io, investigation: *const Investigation, args: []const []const u8) ![]const u8 {
    const result = try investigation.committed().run(allocator, io, args);
    defer allocator.free(result.stderr);
    errdefer allocator.free(result.stdout);
    if (result.term.success()) return result.stdout;
    if (result.term == .exited and result.term.exited == 1 and result.stderr.len == 0 and result.stdout.len == 0)
        return result.stdout;
    return error.GitFailed;
}

pub fn isPartialClone(allocator: std.mem.Allocator, io: std.Io, investigation: *const Investigation) !bool {
    const promisor = "^remote\\..*\\.promisor$";
    const settings = try configMatches(allocator, io, investigation, &.{ "config", "--null", "--get-regexp", "^(extensions\\.partialclone|remote\\..*\\.(promisor|partialclonefilter))$" });
    defer allocator.free(settings);
    var records = std.mem.tokenizeScalar(u8, settings, 0);
    var has_boolean = false;
    var has_filter = false;
    var has_extension = false;
    while (records.next()) |record| {
        const key = std.mem.sliceTo(record, '\n');
        if (std.mem.eql(u8, key, "extensions.partialclone")) {
            has_extension = true;
        } else if (std.mem.endsWith(u8, key, ".partialclonefilter")) {
            if (std.mem.startsWith(u8, key, "remote./")) continue;
            if (record.len == key.len) return error.GitFailed;
            has_filter = true;
        } else {
            has_boolean = true;
        }
    }

    if (has_boolean) {
        // Git normalises every matching value, including valueless booleans,
        // and rejects malformed values before we interpret any of the output.
        const values = try configMatches(allocator, io, investigation, &.{ "config", "--null", "--type=bool", "--get-regexp", promisor });
        defer allocator.free(values);
        var entries = std.mem.tokenizeScalar(u8, values, 0);
        while (entries.next()) |entry| {
            // Git validates the boolean before ignoring slash-prefixed names.
            if (!std.mem.startsWith(u8, entry, "remote./") and std.mem.endsWith(u8, entry, "\ntrue")) return true;
        }
    }
    if (has_filter) return true;
    if (has_extension) {
        // Repository format extensions are read directly from the common
        // config, independently of global settings and included files.
        const local = try configMatches(allocator, io, investigation, &.{ "config", "--local", "--no-includes", "--get", "extensions.partialclone" });
        defer allocator.free(local);
        return local.len != 0 and local[0] != '/';
    }
    return false;
}

fn writeProgress(progress: ?*std.Io.Writer, message: []const u8) !void {
    if (progress) |writer| {
        try writer.print("progress: {s}\n", .{message});
        try writer.flush();
    }
}

fn writeTimedProgress(progress: ?*std.Io.Writer, phase: []const u8, started: std.Io.Clock.Timestamp, io: std.Io) !void {
    if (progress) |writer| {
        const elapsed = started.durationTo(std.Io.Clock.Timestamp.now(io, .awake));
        try writer.print("progress: phase {s} {d}ms\n", .{ phase, elapsed.raw.toMilliseconds() });
        try writer.flush();
    }
}

pub fn analyze(allocator: std.mem.Allocator, io: std.Io, cfg: model.Config, investigation: *const Investigation, tree: *const Tree, progress: ?*std.Io.Writer) AnalyzeError!model.Analysis {
    return analyzeFiles(allocator, io, cfg, investigation, tree, progress, false);
}

pub fn analyzeForInspectLinks(allocator: std.mem.Allocator, io: std.Io, cfg: model.Config, investigation: *const Investigation, tree: *const Tree) AnalyzeError!model.Analysis {
    return analyzeFiles(allocator, io, cfg, investigation, tree, null, true);
}

fn analyzeFiles(allocator: std.mem.Allocator, io: std.Io, cfg: model.Config, investigation: *const Investigation, tree: *const Tree, progress: ?*std.Io.Writer, replay: bool) AnalyzeError!model.Analysis {
    const ordinary_inspect = !replay and cfg.isOrdinaryInspect();
    const context = investigation.repo;
    const committed = investigation.committed();
    try context.verify(allocator, io);
    var phase_started = std.Io.Clock.Timestamp.now(io, .awake);

    const head = investigation.head;
    const head_ts_out = try committed.ok(allocator, io, &.{ "show", "-s", "--no-show-signature", "--format=%ct", head, "--" });
    defer allocator.free(head_ts_out);
    const head_ts = try std.fmt.parseInt(i64, std.mem.trimEnd(u8, head_ts_out, "\n"), 10);

    const is_partial = try isPartialClone(allocator, io, investigation);
    const shallow_out = try committed.ok(allocator, io, &.{ "rev-parse", "--is-shallow-repository" });
    defer allocator.free(shallow_out);
    const is_shallow = isTrueText(shallow_out);

    try writeTimedProgress(progress, "repository-check", phase_started, io);
    phase_started = std.Io.Clock.Timestamp.now(io, .awake);
    try writeProgress(progress, "reading Git history");

    var collected: ?git_inspect_batches.Collected = null;
    defer if (collected) |*value| value.deinit(allocator);
    if (ordinary_inspect and investigation.no_lazy_flag and !is_shallow and !is_partial) {
        collected = git_inspect_batches.collect(allocator, io, investigation, head_ts) catch |err| switch (err) {
            error.Canceled, error.OutOfMemory => return err,
            // Discard all tentative bytes, not the invocation's selected pin.
            else => null,
        };
        try context.verify(allocator, io);
    }

    var map = std.StringHashMap(git_history.FileAgg).init(allocator);
    defer {
        var it = map.iterator();
        while (it.next()) |entry| git_history.deinitAgg(entry.key_ptr.*, entry.value_ptr.*, allocator);
        map.deinit();
    }

    var excluded_paths = std.StringHashMap(void).init(allocator);
    defer {
        var it = excluded_paths.keyIterator();
        while (it.next()) |key| allocator.free(key.*);
        excluded_paths.deinit();
    }
    var outside_include_paths = std.StringHashMap(void).init(allocator);
    defer {
        var it = outside_include_paths.keyIterator();
        while (it.next()) |key| allocator.free(key.*);
        outside_include_paths.deinit();
    }
    var outside_include_change_count: usize = 0;
    var excluded_change_count: usize = 0;

    var aliases = std.StringHashMap([]u8).init(allocator);
    defer {
        var alias_it = aliases.iterator();
        while (alias_it.next()) |entry| {
            allocator.free(entry.key_ptr.*);
            allocator.free(entry.value_ptr.*);
        }
        aliases.deinit();
    }

    var commit_count: usize = 0;
    var commit_paths = std.array_list.Managed([]const u8).init(allocator);
    defer commit_paths.deinit();

    var parser = git_log.LogParser.init(allocator, &map, &commit_paths, &outside_include_paths, &outside_include_change_count, &excluded_paths, &excluded_change_count, cfg.include_prefixes, cfg.exclude_prefixes, &aliases);
    defer parser.deinit();
    if (collected) |*value| {
        for (value.batches.items) |batch| try parser.feed(batch);
        try parser.finish();
        value.deinit(allocator);
        collected = null;
    } else {
        const log_args = git_log.file_log_args ++ [_][]const u8{ investigation.revision(), "--" };
        try git_log.streamGitLog(allocator, io, investigation, &log_args, &parser);
    }
    commit_count = parser.commit_count;

    if (commit_count == 0) return error.EmptyRepository;

    try writeTimedProgress(progress, "git-read-parse", phase_started, io);

    var caveats = std.array_list.Managed([]const u8).init(allocator);
    errdefer {
        for (caveats.items) |c| allocator.free(c);
        caveats.deinit();
    }
    if (is_shallow) try git_history.addCaveat(allocator, &caveats, "history is shallow; auto_fetch is false");
    if (is_partial) try git_history.addCaveat(allocator, &caveats, "history may be partial/promisor; auto_fetch is false");
    if (parser.rename_detected) try git_history.addCaveat(allocator, &caveats, "Git rename lineage is conservative: local --find-renames=40% file edges only; copies, splits, merges, and symbol moves are not tracked");
    if (parser.partial_lineage) try git_history.addCaveat(allocator, &caveats, "some observed rename edges were outside active scope filters; lineage may be partial");
    if (parser.commit_bound_exceeded) try git_history.addCaveat(allocator, &caveats, "Git commit history bound exceeded; older commits skipped; use --since or scope filters to narrow local evidence");
    if (parser.changed_file_bound_exceeded) try git_history.addCaveat(allocator, &caveats, "Git changed-file row bound exceeded; trailing local history rows skipped; use --since or scope filters to narrow local evidence");

    phase_started = std.Io.Clock.Timestamp.now(io, .awake);
    try writeProgress(progress, "scoring files");

    var results = std.array_list.Managed(model.Result).init(allocator);
    errdefer {
        for (results.items) |*r| freeResult(allocator, r);
        results.deinit();
    }

    var it2 = map.iterator();
    while (it2.next()) |entry| {
        const agg = entry.value_ptr.*;
        try git_history.appendResult(allocator, &results, agg, head_ts, tree.lookup(agg.path));
    }
    std.mem.sort(model.Result, results.items, {}, scoring.lessThan);

    try context.verify(allocator, io);
    var inspect: ?model.Inspect = null;
    errdefer if (inspect) |meta| {
        allocator.free(meta.requested_path);
        allocator.free(meta.matched_path);
    };
    if (cfg.inspect_path) |requested| {
        var found_index: ?usize = null;
        for (results.items, 0..) |row, i| {
            if (std.mem.eql(u8, row.path, requested) or git_history.hasLineageAlias(row, requested)) {
                found_index = i;
                break;
            }
        }
        const keep_index = found_index orelse return error.InspectTargetNotFound;
        const rank = keep_index + 1;
        if (keep_index != 0) std.mem.swap(model.Result, &results.items[0], &results.items[keep_index]);
        for (results.items[1..]) |*r| freeResult(allocator, r);
        results.shrinkRetainingCapacity(1);
        const requested_path = try allocator.dupe(u8, requested);
        errdefer allocator.free(requested_path);
        const matched_path = try allocator.dupe(u8, results.items[0].path);
        inspect = .{
            .requested_path = requested_path,
            .matched_path = matched_path,
            .rank = rank,
        };
    } else if (results.items.len > cfg.limit) {
        const caveat = try std.fmt.allocPrint(allocator, "file candidate display limit exceeded; retained top {d} of {d} deterministically by score; use --limit to widen local evidence", .{ cfg.limit, results.items.len });
        caveats.append(caveat) catch |err| {
            allocator.free(caveat);
            return err;
        };
        for (results.items[cfg.limit..]) |*r| {
            freeResult(allocator, r);
        }
        results.shrinkRetainingCapacity(cfg.limit);
    }

    try writeTimedProgress(progress, "score-results", phase_started, io);

    const scope_include_prefixes = try git_history.dupeStringList(allocator, cfg.include_prefixes);
    errdefer git_history.freeStringList(allocator, scope_include_prefixes);
    const scope_exclude_prefixes = try git_history.dupeStringList(allocator, cfg.exclude_prefixes);
    errdefer git_history.freeStringList(allocator, scope_exclude_prefixes);

    const integration_branch = try allocator.dupe(u8, investigation.branch);
    errdefer allocator.free(integration_branch);
    const head_owned = try allocator.dupe(u8, head);
    errdefer allocator.free(head_owned);
    const range = if (investigation.range) |value| try allocator.dupe(u8, value) else null;
    errdefer if (range) |value| allocator.free(value);
    const rows = try results.toOwnedSlice();
    errdefer {
        for (rows) |*row| freeResult(allocator, row);
        allocator.free(rows);
    }
    return .{
        .allocator = allocator,
        .history = .{ .head = head_owned, .integration_branch = integration_branch, .head_timestamp = head_ts, .range = range, .is_shallow = is_shallow, .is_partial = is_partial, .commit_count = commit_count },
        .scope = .{ .selected_scope = cfg.scope, .filters_active = cfg.scope != .all or cfg.include_prefixes.len > 0 or cfg.exclude_prefixes.len > 0, .include_prefixes = scope_include_prefixes, .exclude_prefixes = scope_exclude_prefixes, .outside_include_path_count = outside_include_paths.count(), .outside_include_change_count = outside_include_change_count, .excluded_path_count = excluded_paths.count(), .excluded_change_count = excluded_change_count },
        .inspect = inspect,
        .results = rows,
        .caveats = try caveats.toOwnedSlice(),
    };
}
