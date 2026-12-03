const std = @import("std");
const model = @import("model.zig");
const provider = @import("provider.zig");
const tree_sitter_zig = @import("tree_sitter_zig.zig");
const tree_sitter_go = @import("tree_sitter_go.zig");
const tree_sitter_python = @import("tree_sitter_python.zig");
const tree_sitter_javascript = @import("tree_sitter_javascript.zig");
const tree_sitter_lua = @import("tree_sitter_lua.zig");
const tree_sitter_rust = @import("tree_sitter_rust.zig");
const tree_sitter_typescript = @import("tree_sitter_typescript.zig");
const common = @import("tree_sitter_common.zig");
const Tree = @import("pinned_tree.zig").Tree;

const Extraction = tree_sitter_zig.Extraction;

pub fn isSupportedPath(path: []const u8) bool {
    return std.mem.endsWith(u8, path, ".zig") or
        std.mem.endsWith(u8, path, ".go") or
        std.mem.endsWith(u8, path, ".py") or
        tree_sitter_lua.isSupportedPath(path) or
        tree_sitter_rust.isSupportedPath(path) or
        tree_sitter_javascript.isSupportedJavaScriptPath(path) or
        tree_sitter_typescript.isSupportedPath(path);
}

fn extractPinned(allocator: std.mem.Allocator, tree: *const Tree, commit: []const u8, path: []const u8) !Extraction {
    provider.validateRepoRelativePath(path) catch {
        // Git can report paths outside the symbol provider's path contract.
        // Preserve the file report without passing the name or bytes inward.
        var unavailable = try common.makeExtraction(allocator, "symbol-input", provider.contract_version, "", .unsupported, .unknown, .unknown, &.{"path is outside the current symbol provider's repo-relative path contract"}, &.{});
        errdefer unavailable.deinit(allocator);
        common.retargetInput(allocator, &unavailable.provider, try std.fmt.allocPrint(allocator, "commit:{s}:invalid-path", .{commit}));
        return unavailable;
    };
    const source = if (isSupportedPath(path)) try common.readPinnedSource(allocator, tree, path, common.default_max_file_bytes) else null;
    defer if (source) |bytes| allocator.free(bytes);
    var extraction = try extractSource(allocator, path, source);
    errdefer extraction.deinit(allocator);
    common.retargetInput(allocator, &extraction.provider, try common.pinnedIdentity(allocator, tree, commit, path));
    return extraction;
}

pub fn extractHistoricalSource(
    allocator: std.mem.Allocator,
    repo_relative_path: []const u8,
    commit_id: []const u8,
    blob_id: []const u8,
    source: []const u8,
) !Extraction {
    const input: provider.HistoricalProviderInput = .{
        .path = repo_relative_path,
        .commit_id = commit_id,
        .blob_id = blob_id,
    };
    var extraction = try extractSource(allocator, repo_relative_path, source);
    errdefer extraction.deinit(allocator);
    try common.retargetHistoricalInput(allocator, &extraction, input);
    return extraction;
}

fn extractSource(allocator: std.mem.Allocator, repo_relative_path: []const u8, source: ?[]const u8) !Extraction {
    return if (std.mem.endsWith(u8, repo_relative_path, ".go"))
        try tree_sitter_go.extractSource(allocator, repo_relative_path, source)
    else if (std.mem.endsWith(u8, repo_relative_path, ".py"))
        try tree_sitter_python.extractSource(allocator, repo_relative_path, source)
    else if (tree_sitter_lua.isSupportedPath(repo_relative_path))
        try tree_sitter_lua.extractSource(allocator, repo_relative_path, source)
    else if (tree_sitter_rust.isSupportedPath(repo_relative_path))
        try tree_sitter_rust.extractSource(allocator, repo_relative_path, source)
    else if (tree_sitter_javascript.isSupportedJavaScriptPath(repo_relative_path))
        try tree_sitter_javascript.extractSource(allocator, repo_relative_path, source)
    else if (tree_sitter_typescript.isSupportedPath(repo_relative_path))
        try tree_sitter_typescript.extractSource(allocator, repo_relative_path, source)
    else
        try tree_sitter_zig.extractSource(allocator, repo_relative_path, source);
}

pub fn attachInspectSymbols(allocator: std.mem.Allocator, tree: *const Tree, analysis: *model.Analysis) !void {
    const matched_path = analysis.inspect.?.matched_path;
    const symbol_report = try extractPinned(allocator, tree, analysis.history.head, matched_path);
    analysis.symbol_report = .{ .provider = symbol_report.provider, .symbols = symbol_report.symbols };
}

pub fn attachProjectSymbols(allocator: std.mem.Allocator, tree: *const Tree, analysis: *model.Analysis) !void {
    var files: std.array_list.Managed(model.ProjectSymbolFile) = .init(allocator);
    errdefer {
        for (files.items) |file| {
            allocator.free(file.file_path);
            allocator.free(file.provider.input.identity);
            for (file.symbols) |symbol| {
                allocator.free(symbol.path);
                allocator.free(symbol.name);
                if (symbol.current_line_history) |line_history| {
                    for (line_history.sample_commits) |commit| allocator.free(commit);
                    allocator.free(line_history.sample_commits);
                    for (line_history.caveats) |caveat| allocator.free(caveat);
                    allocator.free(line_history.caveats);
                }
            }
            allocator.free(file.symbols);
        }
        files.deinit();
    }

    var unsupported_count: usize = 0;
    var unavailable_count: usize = 0;
    var failed_count: usize = 0;
    var skipped_count: usize = 0;

    for (analysis.results, 0..) |row, index| {
        if (!isSupportedPath(row.path)) {
            unsupported_count += 1;
            continue;
        }
        var extraction = try extractPinned(allocator, tree, analysis.history.head, row.path);
        errdefer extraction.deinit(allocator);
        switch (extraction.provider.failure) {
            .unsupported => unsupported_count += 1,
            .unavailable => unavailable_count += 1,
            .failed, .timed_out => failed_count += 1,
            .skipped => skipped_count += 1,
            .ok => {},
        }
        try files.ensureUnusedCapacity(1);
        files.appendAssumeCapacity(.{
            .file_path = try allocator.dupe(u8, row.path),
            .parent_rank = index + 1,
            .parent_score = row.score.total,
            .provider = extraction.provider,
            .symbols = extraction.symbols,
        });
    }

    analysis.project_symbol_report = .{
        .files = try files.toOwnedSlice(),
        .unsupported_count = unsupported_count,
        .unavailable_count = unavailable_count,
        .failed_count = failed_count,
        .skipped_count = skipped_count,
    };
}
