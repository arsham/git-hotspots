const std = @import("std");
const provider = @import("provider.zig");
const Tree = @import("pinned_tree.zig").Tree;

pub const default_max_file_bytes = 1024 * 1024;

pub const Extraction = struct {
    provider: provider.ProviderEvidence,
    symbols: []provider.CurrentSymbolEvidence,

    pub fn deinit(self: *Extraction, allocator: std.mem.Allocator) void {
        allocator.free(self.provider.input.identity);
        freeSymbols(allocator, self.symbols);
        self.* = undefined;
    }
};

pub fn makeExtraction(
    allocator: std.mem.Allocator,
    provider_name: []const u8,
    provider_version: []const u8,
    repo_relative_path: []const u8,
    failure: provider.Failure,
    freshness: provider.Freshness,
    confidence: provider.Confidence,
    caveats: []const []const u8,
    symbols: []provider.CurrentSymbolEvidence,
) !Extraction {
    return makeExtractionWithConfig(allocator, provider_name, provider_version, null, repo_relative_path, failure, freshness, confidence, caveats, symbols);
}

pub fn makeExtractionWithConfig(
    allocator: std.mem.Allocator,
    provider_name: []const u8,
    provider_version: []const u8,
    config_fingerprint: ?[]const u8,
    repo_relative_path: []const u8,
    failure: provider.Failure,
    freshness: provider.Freshness,
    confidence: provider.Confidence,
    caveats: []const []const u8,
    symbols: []provider.CurrentSymbolEvidence,
) !Extraction {
    errdefer freeSymbols(allocator, symbols);
    const identity = try std.fmt.allocPrint(allocator, "source:{s}", .{repo_relative_path});
    return .{
        .provider = .{
            .name = provider_name,
            .kind = .symbol,
            .version = provider_version,
            .config_fingerprint = config_fingerprint,
            .input = .{ .identity = identity },
            .freshness = freshness,
            .failure = failure,
            .confidence = confidence,
            .caveats = caveats,
            .provenance = .{ .provider_name = provider_name, .input_identity = identity },
        },
        .symbols = symbols,
    };
}

pub fn retargetHistoricalInput(
    allocator: std.mem.Allocator,
    extraction: *Extraction,
    input: provider.HistoricalProviderInput,
) !void {
    const identity = try provider.historicalIdentity(allocator, input);
    retargetInput(allocator, &extraction.provider, identity);
}

/// Take ownership of the new identity, shared by input and provenance.
pub fn retargetInput(allocator: std.mem.Allocator, evidence: *provider.ProviderEvidence, identity: []const u8) void {
    allocator.free(evidence.input.identity);
    evidence.input.identity = identity;
    evidence.provenance.input_identity = identity;
}

pub fn pinnedIdentity(a: std.mem.Allocator, tree: *const Tree, commit: []const u8, path: []const u8) ![]u8 {
    if (tree.lookup(path)) |entry| {
        if (entry.kind == .regular) return provider.historicalIdentity(a, .{ .path = path, .commit_id = commit, .blob_id = entry.oid });
    }
    return std.fmt.allocPrint(a, "commit:{s}:path:{s}", .{ commit, path });
}

pub fn freeCandidateSymbols(allocator: std.mem.Allocator, candidates: anytype) void {
    for (candidates) |candidate| freeSymbol(allocator, candidate.symbol);
}

pub fn freeSymbols(allocator: std.mem.Allocator, symbols: []provider.CurrentSymbolEvidence) void {
    for (symbols) |symbol| freeSymbol(allocator, symbol);
    allocator.free(symbols);
}

pub fn freeSymbol(allocator: std.mem.Allocator, symbol: provider.CurrentSymbolEvidence) void {
    allocator.free(symbol.path);
    allocator.free(symbol.name);
    if (symbol.current_line_history) |line_history| {
        for (line_history.sample_commits) |commit| allocator.free(commit);
        allocator.free(line_history.sample_commits);
        for (line_history.caveats) |caveat| allocator.free(caveat);
        allocator.free(line_history.caveats);
    }
}

/// Optional evidence is unavailable on a local object failure, never live.
pub fn readPinnedSource(a: std.mem.Allocator, tree: *const Tree, path: []const u8, max_bytes: usize) !?[]u8 {
    return tree.readRegular(a, path, max_bytes) catch |err| switch (err) {
        error.OutOfMemory, error.Canceled => return err,
        else => null,
    };
}
