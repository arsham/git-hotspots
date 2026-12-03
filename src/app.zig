const std = @import("std");
const cli = @import("cli.zig");
const model = @import("model.zig");
const git = @import("git.zig");
const Investigation = @import("git_investigation.zig").Investigation;
const Tree = @import("pinned_tree.zig").Tree;
const git_line_history = @import("git_line_history.zig");
const modules = @import("modules.zig");
const historical_symbol_pipeline = @import("historical_symbol_pipeline.zig");
const relation_aggregation = @import("relation_aggregation.zig");
const definition_at = @import("definition_at.zig");
const report = @import("report.zig");
const provider_selection = @import("provider_selection.zig");
const explain = @import("explain.zig");
const version = @import("version.zig");
const settings = @import("settings.zig");
const Io = std.Io;

pub fn run(allocator: std.mem.Allocator, io: std.Io, env: std.process.Environ.Map, args: []const [:0]const u8, stdout: *Io.Writer, stderr: *Io.Writer) !u8 {
    const mode = cli.parseForSettings(allocator, args) catch |err| {
        switch (err) {
            error.HelpRequested => {
                try stdout.writeAll(cli.usage);
                return 0;
            },
            error.MissingRepoValue => try stderr.print("error: --repo requires a local Git worktree path; use git-hotspots --repo PATH\n", .{}),
            error.MissingLimitValue => try stderr.print("error: --limit requires a positive integer value; use git-hotspots --limit N\n", .{}),
            error.InvalidLimit => try stderr.print("error: --limit must be a positive integer; use git-hotspots --limit 10\n", .{}),
            error.MissingFormatValue => try stderr.print("error: --format requires a value; use git-hotspots --format table|json|markdown\n", .{}),
            error.InvalidFormat => try stderr.print("error: --format accepts one value: table, json, or markdown\n", .{}),
            error.MissingSinceValue => try stderr.print("error: --since requires a Git revision; use git-hotspots --since REV\n", .{}),
            error.MissingIncludePrefixValue => try stderr.print("error: --include-prefix requires a repo-relative path prefix; use git-hotspots --include-prefix PATH\n", .{}),
            error.MissingExcludePrefixValue => try stderr.print("error: --exclude-prefix requires a repo-relative path prefix; use git-hotspots --exclude-prefix PATH\n", .{}),
            error.MissingInspectValue => try stderr.print("error: --inspect requires an exact repo-relative Git path; use git-hotspots --inspect PATH\n", .{}),
            error.InvalidDefinitionPosition => try stderr.writeAll("error: --definition-at requires positive decimal LINE:COLUMN (one-based line and UTF-8 byte column)\n"),
            error.InvalidDefinitionCombination => try stderr.writeAll("error: use --definition-at LINE:COLUMN once with --inspect PATH\n"),
            error.InvalidLocalLspCombination => try stderr.writeAll("error: use --local-lsp once with --inspect PATH --definition-at LINE:COLUMN\n"),
            error.MissingModuleValue => try stderr.writeAll("error: --module requires a saved module name; use --modules to list active names\n"),
            error.InvalidModuleCombination => try stderr.writeAll("error: use either --modules or --module NAME with table or json, without --inspect or symbol options\n"),
            error.UnknownOption => try stderr.print("error: unknown option; run git-hotspots --help for supported options\n", .{}),
            error.UnexpectedArgument => try stderr.print("error: unexpected positional argument; use named options such as git-hotspots --repo PATH\n", .{}),
            error.InvalidIncludePrefix => try stderr.print("error: --include-prefix must be a non-empty repo-relative path prefix without absolute roots, '..' segments, or control characters\n", .{}),
            error.InvalidExcludePrefix => try stderr.print("error: --exclude-prefix must be a non-empty repo-relative path prefix without absolute roots, '..' segments, or control characters\n", .{}),
            error.InvalidInspectPath => try stderr.print("error: --inspect must be a non-empty exact repo-relative Git path without absolute roots, '..' segments, or control characters; use git-hotspots --inspect src/main.zig\n", .{}),
            error.InvalidScope => try stderr.print("error: --scope accepts one lowercase value: all or project; use git-hotspots --scope project or git-hotspots --scope all\n", .{}),
            error.InvalidInspectLimitCombination => try stderr.print("error: --limit cannot be combined with --inspect; use git-hotspots --inspect PATH or git-hotspots --limit N\n", .{}),
            error.InvalidSymbolsCombination => try stderr.print("error: --symbols can be used with project analysis or --inspect PATH; use git-hotspots --repo . --symbols or git-hotspots --inspect src/main.zig --symbols\n", .{}),
            error.InvalidSymbolLineHistoryCombination => try stderr.print("error: --symbol-line-history requires --symbols; use git-hotspots --repo . --symbols --symbol-line-history\n", .{}),
            error.InvalidHistoricalSymbolsCombination => try stderr.print("error: --historical-symbols requires --symbols; use git-hotspots --repo . --symbols --historical-symbols\n", .{}),
            error.InvalidSymbolRelationshipsCombination => try stderr.print("error: --symbol-relationships requires --symbols; use git-hotspots --repo . --symbols --symbol-relationships\n", .{}),
            error.InvalidSymbolLimitCombination => try stderr.print("error: --symbol-limit requires --symbols; use git-hotspots --repo . --symbols --symbol-limit N\n", .{}),
            error.InvalidSymbolLimit => try stderr.print("error: --symbol-limit must be a positive integer; use git-hotspots --symbols --symbol-limit 25\n", .{}),
            error.InvalidExplainCombination => try stderr.print("error: --explain cannot be combined with analysis flags; use git-hotspots --explain\n", .{}),
            error.InvalidVersionCombination => try stderr.print("error: --version cannot be combined with --explain or analysis flags; use git-hotspots --version\n", .{}),
            error.InvalidArguments => try stderr.print("error: invalid arguments; run git-hotspots --help for supported options\n", .{}),
            else => try stderr.print("error: {s}\n", .{@errorName(err)}),
        }
        try stderr.flush();
        return 2;
    };

    var cfg = switch (mode) {
        .explain => {
            try stdout.writeAll(explain.text);
            return 0;
        },
        .version => {
            try stdout.print("git-hotspots {s}\n", .{version.value});
            return 0;
        },
        .analyze => |cfg| cfg,
    };
    defer cli.freeConfig(allocator, cfg);

    const progress_started = Io.Clock.Timestamp.now(io, .awake);
    const progress = if (cfg.progress) stderr else null;
    try writeProgress(progress, "checking repository");

    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const investigation = Investigation.select(arena.allocator(), io, cfg.repo_path, cfg.since, &env) catch |err| {
        const choose = "set git config --local git-hotspots.integrationBranch BRANCH in the repository";
        const since_error = "error: --since must resolve to an ancestor of the integration pin; use the selected branch, HEAD, a local tag or a commit ID, and end two-dot ranges at the pin\n";
        switch (err) {
            error.GitContextUnavailable => try stderr.writeAll("error: cannot create private Git metadata; set TMPDIR to a trusted writable directory outside registered worktrees and Git metadata\n"),
            error.UnverifiedWorktrees => try stderr.writeAll("error: cannot verify registered worktree locations; no report was emitted\n"),
            error.WorktreeInsideGitMetadata => try stderr.writeAll("error: a registered worktree is inside Git metadata; move it to a directory outside Git metadata before investigating\n"),
            error.CheckoutGitPolicy => try stderr.writeAll("error: effective Git configuration or attributes come from a registered checkout; use shared Git metadata or trusted operator files outside the worktrees\n"),
            error.UnverifiedGitPolicy => try stderr.writeAll("error: cannot verify effective Git configuration or attributes; use direct paths or one directory link entirely outside registered worktrees and Git metadata\n"),
            error.IntegrationConfigUnreadable => try stderr.writeAll("error: cannot read git-hotspots.integrationBranch from the shared repository config; check its syntax and permissions\n"),
            error.IntegrationConfigMultiple => try stderr.writeAll("error: shared git-hotspots.integrationBranch has multiple values; use git config --local --replace-all git-hotspots.integrationBranch BRANCH\n"),
            error.IntegrationBranchMissing => try stderr.writeAll("error: no local main or master branch exists; create a local integration branch with commits and " ++ choose ++ "\n"),
            error.IntegrationBranchAmbiguous => try stderr.writeAll("error: both local main and master branches exist; " ++ choose ++ "\n"),
            error.IntegrationBranchInvalid => try stderr.writeAll("error: the integration branch must be a literal local branch name, not a symbolic ref or revision expression; " ++ choose ++ "\n"),
            error.IntegrationBranchNotFound => try stderr.writeAll("error: configured git-hotspots.integrationBranch does not name an existing local branch; " ++ choose ++ "\n"),
            error.IntegrationCommitUnavailable => try stderr.writeAll("error: the integration branch does not point to an available local commit; missing objects were not fetched\n"),
            error.InvalidSince => try stderr.writeAll(since_error),
            error.NotGitRepository => try stderr.writeAll("error: --repo must point to a local non-bare Git worktree\n"),
            error.BareRepository => if (cfg.modules != null) {
                try stderr.writeAll("error: --repo must point to a local non-bare Git worktree\n");
            } else {
                try stderr.writeAll("error: bare repositories are not supported by this alpha; use a worktree\n");
            },
            else => try stderr.print("error: could not select local integration history: {s}\n", .{@errorName(err)}),
        }
        try stderr.flush();
        return 1;
    };
    defer investigation.deinit(io);
    var tree = Tree.init(allocator, io, &investigation) catch |err| {
        switch (err) {
            error.OutOfMemory, error.Canceled => return err,
            error.MissingPinnedAttributes => try stderr.writeAll("error: a pinned .gitattributes blob is unavailable; no report was emitted and missing objects were not fetched\n"),
            else => try stderr.writeAll("error: cannot read the pinned integration tree; no report was emitted and missing objects were not fetched\n"),
        }
        try stderr.flush();
        return 1;
    };
    defer tree.deinit();
    const mapping = settings.resolve(arena.allocator(), allocator, io, env, &tree, &cfg, stderr) catch |err| {
        if (err != error.InvalidSettings) return err;
        try stderr.flush();
        return 1;
    };

    if (cfg.modules != null) {
        modules.run(allocator, io, cfg, &investigation, &tree, mapping, stdout, progress) catch |err| {
            switch (err) {
                error.ModuleSettingsMissing => try stderr.writeAll("error: commit modules to .config/git-hotspots.json on the integration branch; see --help for its shape (legacy .git-hotspots.json is also supported)\n"),
                error.InvalidModuleSettings => try stderr.writeAll("error: invalid .git-hotspots.json; use unique module names and non-empty lists of repo-relative directories\n"),
                error.OverlappingModuleSettings => try stderr.writeAll("error: overlapping directories in .git-hotspots.json; remove duplicate or nested assignments\n"),
                error.ModuleSettingsTooLarge => try stderr.writeAll("error: .git-hotspots.json exceeds the 1 MiB settings limit\n"),
                error.ModuleSettingsUnreadable => try stderr.writeAll("error: cannot read the pinned .git-hotspots.json Git blob; missing objects were not fetched\n"),
                error.ModuleSettingsNotRegular => try stderr.writeAll("error: .git-hotspots.json is not a regular file at the integration pin\n"),
                error.UnknownModule => try stderr.writeAll("error: module name not in the active mapping; use --modules to list active names\n"),
                error.RepositoryChanged => try stderr.writeAll("error: repository changed during investigation; no report was emitted\n"),
                error.GitFailed => try stderr.writeAll("error: Git could not provide local module history; no report was emitted and missing objects were not fetched\n"),
                else => try stderr.print("error: module analysis failed: {s}\n", .{@errorName(err)}),
            }
            try stderr.flush();
            return 1;
        };
        return 0;
    }

    var analysis = git.analyze(allocator, io, cfg, &investigation, &tree, progress) catch |err| {
        switch (err) {
            error.EmptyRepository => try stderr.writeAll("error: selected history contains no commits to analyse\n"),
            error.GitFailed => try stderr.writeAll("error: Git could not provide pinned local history; no report was emitted and missing objects were not fetched\n"),
            error.RepositoryChanged => try stderr.writeAll("error: repository changed during investigation; no report was emitted\n"),
            error.InspectTargetNotFound => try stderr.print("error: --inspect target has no matching Git-history evidence in the selected scope\n", .{}),
            else => try stderr.print("error: git history analysis failed: {s}\n", .{@errorName(err)}),
        }
        try stderr.flush();
        return 1;
    };
    defer analysis.deinit();

    if (cfg.symbols) {
        if (analysis.inspect != null) {
            try provider_selection.attachInspectSymbols(allocator, &tree, &analysis);
        } else {
            try provider_selection.attachProjectSymbols(allocator, &tree, &analysis);
        }
        if (cfg.symbol_line_history) try git_line_history.attachCurrentLineHistory(allocator, io, &investigation, &analysis);
        analysis.symbol_display = .{ .limit = cfg.symbol_limit orelse model.default_symbol_display_limit, .explicit_limit = cfg.symbol_limit != null };
    }
    if (cfg.historical_symbols) {
        try writeProgress(progress, "reading historical symbol evidence");
        try historical_symbol_pipeline.attach(allocator, io, &investigation, &analysis, .{});
    }
    if (cfg.symbol_relationships) {
        try writeProgress(progress, "reading symbol relationship evidence");
        try relation_aggregation.attach(allocator, &tree, &analysis, .{});
    }

    if (cfg.definition_at) |position| {
        try writeProgress(progress, "reading current Python definition evidence");
        try definition_at.attach(allocator, io, &tree, &analysis, position, cfg.local_lsp);
    }

    try writeProgress(progress, "rendering report");

    switch (cfg.format) {
        .table => try report.renderTable(allocator, stdout, analysis),
        .json => try report.renderJson(allocator, stdout, analysis),
        .markdown => try report.renderMarkdown(allocator, stdout, analysis),
    }
    if (progress) |writer| {
        const elapsed = progress_started.durationTo(Io.Clock.Timestamp.now(io, .awake));
        try writer.print("progress: done in {d}ms\n", .{elapsed.raw.toMilliseconds()});
        try writer.flush();
    }
    return 0;
}

fn writeProgress(progress: ?*Io.Writer, message: []const u8) !void {
    if (progress) |writer| {
        try writer.print("progress: {s}\n", .{message});
        try writer.flush();
    }
}
