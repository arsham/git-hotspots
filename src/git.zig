const std = @import("std");
const model = @import("model.zig");
const scoring = @import("scoring.zig");
const git_runner = @import("git_runner.zig");
const git_line_history = @import("git_line_history.zig");
const git_path = @import("git_path.zig");
const git_history = @import("git_history.zig");
const git_log = @import("git_log.zig");
const git_inspect_batches = @import("git_inspect_batches.zig");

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

pub fn attachCurrentLineHistory(allocator: std.mem.Allocator, io: std.Io, analysis: *model.Analysis) !void {
    return git_line_history.attachCurrentLineHistory(allocator, io, analysis);
}

fn trimNewline(s: []u8) []const u8 {
    return std.mem.trim(u8, s, "\r\n ");
}

fn dupTrim(allocator: std.mem.Allocator, s: []u8) ![]u8 {
    return allocator.dupe(u8, std.mem.trim(u8, s, "\r\n "));
}

fn isTrueText(text: []const u8) bool {
    return std.mem.eql(u8, std.mem.trim(u8, text, "\r\n "), "true");
}

pub fn isPartialClone(allocator: std.mem.Allocator, io: std.Io, repo_path: []const u8) !bool {
    const result = try git_runner.runGit(allocator, io, repo_path, &.{ "config", "--get-regexp", "^remote\\..*\\.promisor$" });
    defer allocator.free(result.stdout);
    defer allocator.free(result.stderr);
    switch (result.term) {
        .exited => |code| switch (code) {
            0 => {},
            1 => return false,
            else => return error.GitFailed,
        },
        else => return error.GitFailed,
    }
    var lines = std.mem.splitScalar(u8, result.stdout, '\n');
    while (lines.next()) |line| {
        if (line.len == 0) continue;
        if (std.mem.lastIndexOfScalar(u8, line, ' ')) |space| {
            if (isTrueText(line[space + 1 ..])) return true;
        }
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

pub fn analyze(allocator: std.mem.Allocator, io: std.Io, cfg: model.Config, progress: ?*std.Io.Writer, env: ?*const std.process.Environ.Map) AnalyzeError!model.Analysis {
    return analyzeFiles(allocator, io, cfg, progress, null, env);
}

pub fn analyzeForInspectLinks(allocator: std.mem.Allocator, io: std.Io, cfg: model.Config, head: []const u8) AnalyzeError!model.Analysis {
    return analyzeFiles(allocator, io, cfg, null, head, null);
}

fn analyzeFiles(allocator: std.mem.Allocator, io: std.Io, cfg: model.Config, progress: ?*std.Io.Writer, replay_head: ?[]const u8, batch_env: ?*const std.process.Environ.Map) AnalyzeError!model.Analysis {
    const ordinary_inspect = replay_head == null and cfg.isOrdinaryInspect();
    const context = if (ordinary_inspect) cfg.resolved_inspect else null;
    const repo_path = if (context) |bound| bound.command_dir else cfg.repo_path;
    if (context) |bound| try bound.verify(allocator, io);
    var phase_started = std.Io.Clock.Timestamp.now(io, .awake);
    try writeProgress(progress, "checking repository");

    const resolved_root = if (context) |bound| bound.root else cfg.resolved_root;
    const repo_root = if (resolved_root) |root| try allocator.dupe(u8, root) else root: {
        const bare_out = git_runner.runGitOk(allocator, io, cfg.repo_path, &.{ "rev-parse", "--is-bare-repository" }) catch return error.NotGitRepository;
        defer allocator.free(bare_out);
        if (isTrueText(bare_out)) return error.BareRepository;

        const inside_out = git_runner.runGitOk(allocator, io, cfg.repo_path, &.{ "rev-parse", "--is-inside-work-tree" }) catch return error.NotGitRepository;
        defer allocator.free(inside_out);
        if (!isTrueText(inside_out)) return error.NotGitRepository;

        const root_out = try git_runner.runGitOk(allocator, io, cfg.repo_path, &.{ "rev-parse", "--show-toplevel" });
        defer allocator.free(root_out);
        break :root try dupTrim(allocator, root_out);
    };
    errdefer allocator.free(repo_root);

    var local_inspect = ordinary_inspect;
    const head = head_block: {
        if (local_inspect) {
            const probe = try git_runner.runGit(allocator, io, repo_path, &.{ "--no-lazy-fetch", "rev-parse", "HEAD" });
            defer allocator.free(probe.stdout);
            defer allocator.free(probe.stderr);
            if (probe.term.success()) break :head_block try dupTrim(allocator, probe.stdout);
            // An older Git cannot run the candidate. Leave its complete
            // repositories on the serial path rather than requiring an upgrade.
            if (probe.term != .exited or probe.term.exited != 129 or std.mem.indexOf(u8, probe.stderr, "--no-lazy-fetch") == null)
                return error.EmptyRepository;
            // A serial retry of a failed candidate must retain the explicit
            // no-fetch guard even if the Git executable changes mid-run.
            if (batch_env == null) return error.GitFailed;
            local_inspect = false;
        }
        const head_out = git_runner.runGitOk(allocator, io, repo_path, &.{ "rev-parse", "HEAD" }) catch return error.EmptyRepository;
        defer allocator.free(head_out);
        break :head_block try dupTrim(allocator, head_out);
    };
    errdefer allocator.free(head);

    const is_partial = isPartialClone(allocator, io, repo_path) catch false;
    var legacy_env: ?std.process.Environ.Map = null;
    defer if (legacy_env) |*env| env.deinit();
    if (ordinary_inspect and !local_inspect) {
        // Do not rely on observations of mutable promisor configuration. The
        // compatibility subprocesses cannot use any Git transport, even if a
        // remote becomes a promisor between repository checks and the scan.
        legacy_env = try (batch_env orelse return error.GitFailed).clone(allocator);
        try legacy_env.?.put("GIT_ALLOW_PROTOCOL", "");
        try legacy_env.?.put("GIT_NO_LAZY_FETCH", "1");
    }
    const child_env = if (legacy_env) |*env| env else null;

    const head_ts_args: []const []const u8 = if (replay_head) |pin|
        &.{ "--no-lazy-fetch", "show", "-s", "--format=%ct", pin }
    else if (local_inspect)
        &.{ "--no-lazy-fetch", "show", "-s", "--format=%ct", head, "--" }
    else if (ordinary_inspect)
        &.{ "show", "-s", "--format=%ct", head, "--" }
    else
        &.{ "show", "-s", "--format=%ct", "HEAD" };
    const head_ts_out = try git_runner.runGitOkWithEnv(allocator, io, repo_path, head_ts_args, child_env);
    const head_ts = try std.fmt.parseInt(i64, trimNewline(head_ts_out), 10);
    allocator.free(head_ts_out);

    const shallow_out = git_runner.runGitOk(allocator, io, repo_path, &.{ "rev-parse", "--is-shallow-repository" }) catch try allocator.dupe(u8, "false");
    const is_shallow = isTrueText(shallow_out);
    allocator.free(shallow_out);

    const dirty = if (replay_head == null) blk: {
        const status_args: []const []const u8 = if (local_inspect)
            &.{ "--no-lazy-fetch", "--no-optional-locks", "status", "--porcelain" }
        else
            &.{ "status", "--porcelain" };
        const dirty_out = try git_runner.runGitOkWithEnv(allocator, io, repo_path, status_args, child_env);
        defer allocator.free(dirty_out);
        break :blk std.mem.trim(u8, dirty_out, "\r\n ").len != 0;
    } else false;

    var range_owned: ?[]u8 = null;
    var log_args = std.array_list.Managed([]const u8).init(allocator);
    defer log_args.deinit();
    try log_args.appendSlice(&git_log.file_log_args);
    if (replay_head != null) try log_args.appendSlice(&.{ "--no-ext-diff", "--no-textconv", "--no-color", "--diff-merges=off" });
    if (cfg.since) |since| {
        const check = git_runner.runGit(allocator, io, cfg.repo_path, &.{ "rev-parse", "--verify", since }) catch return error.InvalidSince;
        defer allocator.free(check.stdout);
        defer allocator.free(check.stderr);
        switch (check.term) {
            .exited => |code| if (code != 0) return error.InvalidSince,
            else => return error.InvalidSince,
        }
        range_owned = try std.fmt.allocPrint(allocator, "{s}..{s}", .{ since, replay_head orelse "HEAD" });
        try log_args.append(range_owned.?);
    } else if (replay_head) |pin| {
        try log_args.append(pin);
    } else if (ordinary_inspect) {
        try log_args.appendSlice(&.{ head, "--" });
    }
    errdefer if (range_owned) |r| allocator.free(r);

    try writeTimedProgress(progress, "repository-check", phase_started, io);

    phase_started = std.Io.Clock.Timestamp.now(io, .awake);
    try writeProgress(progress, "reading Git history");

    var collected: ?git_inspect_batches.Collected = null;
    defer if (collected) |*value| value.deinit(allocator);
    if (context != null and context.?.isPlainCheckout() and local_inspect and !is_shallow and !is_partial and !dirty) {
        if (batch_env) |env| {
            // A late failure or changed input must not reuse even the metadata
            // from this attempt. Nothing has been passed to the parser yet.
            collected = git_inspect_batches.collect(allocator, io, repo_root, head, head_ts, env) catch |err| switch (err) {
                error.Canceled => return err,
                else => {
                    // The successful return of the serial retry transfers a
                    // different root and HEAD; free those of this attempt.
                    const retry = try analyzeFiles(allocator, io, cfg, progress, null, null);
                    allocator.free(repo_root);
                    allocator.free(head);
                    return retry;
                },
            };
        }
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
        try git_log.streamGitLog(allocator, io, repo_path, log_args.items, &parser, replay_head != null or local_inspect, child_env);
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
    if (dirty) try git_history.addCaveat(allocator, &caveats, "dirty worktree detected; ranking uses committed history only");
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
    while (it2.next()) |entry| try git_history.appendResult(allocator, io, &results, repo_root, entry.value_ptr.*, head_ts);
    std.mem.sort(model.Result, results.items, {}, scoring.lessThan);

    if (context) |bound| try bound.verify(allocator, io);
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

    return .{
        .allocator = allocator,
        .repo_root = repo_root,
        .history = .{ .head = head, .head_timestamp = head_ts, .range = range_owned, .is_shallow = is_shallow, .is_partial = is_partial, .dirty_worktree = dirty, .commit_count = commit_count },
        .scope = .{ .selected_scope = cfg.scope, .filters_active = cfg.scope != .all or cfg.include_prefixes.len > 0 or cfg.exclude_prefixes.len > 0, .include_prefixes = scope_include_prefixes, .exclude_prefixes = scope_exclude_prefixes, .outside_include_path_count = outside_include_paths.count(), .outside_include_change_count = outside_include_change_count, .excluded_path_count = excluded_paths.count(), .excluded_change_count = excluded_change_count },
        .inspect = inspect,
        .results = try results.toOwnedSlice(),
        .caveats = try caveats.toOwnedSlice(),
    };
}
