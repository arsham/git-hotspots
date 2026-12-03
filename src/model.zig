const std = @import("std");
const settings_facts = @import("settings_facts.zig");
const provider = @import("provider.zig");
const historical_symbol_attribution = @import("historical_symbol_attribution.zig");

pub const Format = enum { table, json, markdown };

pub const ScopePreset = enum { all, project };

pub fn scopePresetName(scope: ScopePreset) []const u8 {
    return @tagName(scope);
}

pub const ModuleMode = union(enum) { list, detail: []const u8 };

pub const Config = struct {
    modules: ?ModuleMode = null,
    repo_path: []const u8,
    limit: usize = settings_facts.default_limit,
    cli_limit_seen: bool = false,
    cli_exclude_seen: bool = false,
    symbol_limit: ?usize = null,
    format: Format = .table,
    progress: bool = false,
    symbols: bool = false,
    symbol_line_history: bool = false,
    historical_symbols: bool = false,
    symbol_relationships: bool = false,
    since: ?[]const u8 = null,
    inspect_path: ?[]const u8 = null,
    definition_at: ?Position = null,
    local_lsp: bool = false,
    scope: ScopePreset = .project,
    include_prefixes: []const []const u8 = &.{},
    exclude_prefixes: []const []const u8 = &.{},

    pub fn isOrdinaryInspect(self: Config) bool {
        return self.modules == null and self.inspect_path != null and self.since == null and self.definition_at == null and
            !self.symbols and !self.historical_symbols and !self.symbol_relationships;
    }
};

pub const Inspect = struct {
    requested_path: []const u8,
    matched_path: []const u8,
    rank: usize,
};

pub const Position = struct {
    line: u32,
    column: u32,
};

pub const DefinitionRange = struct {
    start: Position,
    end: Position,
};

pub const definition_range_limit = 16;

pub const DefinitionSyntax = struct {
    source: []const u8 = "tree-sitter-python",
    status: enum { unsupported, unavailable, invalid_source, invalid_position, no_call, found, failed },
    occurrence: ?DefinitionRange = null,
    candidates: []const DefinitionRange = &.{},
    truncated: bool = false,
};

pub const DefinitionLsp = struct {
    source: []const u8 = "pyright",
    status: enum { not_requested, not_run, unavailable, timed_out, failed, no_result, outside_document, resolved, multiple },
    ranges: []const DefinitionRange = &.{},
    discarded_foreign: bool = false,
    truncated: bool = false,
};

pub const DefinitionAt = struct {
    path: []const u8,
    position: Position,
    basis: []const u8 = "current integration-tree snapshot (not historical evidence)",
    commit_id: []const u8,
    // Borrowed from the request's tree; null if no regular blob was selected.
    blob_id: ?[]const u8 = null,
    coordinates: []const u8 = "one-based lines and UTF-8 byte columns; range ends are exclusive",
    snapshot_sha256: ?[64]u8 = null,
    syntax: DefinitionSyntax = .{ .status = .unsupported },
    lsp: DefinitionLsp,
    comparison: enum { not_compared, matches_candidates, disagreement, inconclusive } = .not_compared,
    caveats: []const []const u8 = &.{
        "Syntax candidates are same-spelling def/class names, not resolved bindings.",
        "Pyright, if used, sees only this document and bundled runtime data, not the checkout or its configuration.",
        "Neither observation changes Git evidence, score or rank.",
    },
};

pub const Scope = struct {
    selected_scope: ScopePreset,
    filters_active: bool,
    include_prefixes: [][]const u8,
    exclude_prefixes: [][]const u8,
    outside_include_path_count: usize,
    outside_include_change_count: usize,
    excluded_path_count: usize,
    excluded_change_count: usize,
};

pub const History = struct {
    head: []const u8,
    integration_branch: []const u8,
    head_timestamp: i64,
    range: ?[]const u8,
    is_shallow: bool,
    is_partial: bool,
    auto_fetch: bool = false,
    commit_count: usize,
};

pub const Evidence = struct {
    commit: []const u8,
    timestamp: i64,
    additions: ?u64,
    deletions: ?u64,
};

pub const CoChange = struct {
    path: []const u8,
    count: u32,
};

pub const ScoreBreakdown = struct {
    frequency: f64,
    churn: f64,
    recency: f64,
    cochange: f64,
    total: f64,
};

pub const Result = struct {
    path: []const u8,
    lineage_aliases: [][]const u8,
    lineage_partial: bool = false,
    score: ScoreBreakdown,
    change_count: u32,
    additions: u64,
    deletions: u64,
    churn: u64,
    last_changed_timestamp: i64,
    last_changed_commit: []const u8,
    current_size: ?u64,
    cochanges: []CoChange,
    confidence: []const u8,
    caveats: [][]const u8,
    evidence: []Evidence,
};

pub const SymbolReport = struct {
    provider: provider.ProviderEvidence,
    symbols: []provider.CurrentSymbolEvidence,
};

pub const ProjectSymbolFile = struct {
    file_path: []const u8,
    parent_rank: usize,
    parent_score: f64,
    provider: provider.ProviderEvidence,
    symbols: []provider.CurrentSymbolEvidence,
};

pub const ProjectSymbolReport = struct {
    files: []ProjectSymbolFile,
    unsupported_count: usize,
    unavailable_count: usize,
    failed_count: usize,
    skipped_count: usize,

    pub fn totalSymbols(self: ProjectSymbolReport) usize {
        var total: usize = 0;
        for (self.files) |file| total += file.symbols.len;
        return total;
    }
};

pub const HistoricalSymbolReport = struct {
    candidate_path_count: usize,
    retained_candidate_path_count: usize,
    aggregate_record_bound: usize,
    aggregate_record_bound_exceeded: bool,
    aggregates: []historical_symbol_attribution.AggregateRecord,
    caveats: [][]const u8,

    pub fn deinit(self: HistoricalSymbolReport, allocator: std.mem.Allocator) void {
        historical_symbol_attribution.deinitAggregateRecords(allocator, self.aggregates);
        for (self.caveats) |caveat| allocator.free(caveat);
        allocator.free(self.caveats);
    }
};

pub const RelationProviderReport = struct {
    file_path: []const u8,
    parent_rank: usize,
    provider: provider.ProviderEvidence,
    candidate_count: usize,
    omitted_count: usize,
    cap_reached: bool,
};

pub const RelationRecord = struct {
    kind: provider.RelationKind,
    direction: provider.RelationDirection,
    source_key: []const u8,
    target_key: []const u8,
    evidence_basis: []const u8,
    provider_name: []const u8,
    provider_input_identity: []const u8,
    freshness: provider.Freshness,
    failure: provider.Failure,
    confidence: provider.Confidence,
    caveats: [][]const u8,
    sort_key: []const u8,

    pub const unresolved_prefix = "unresolved:";

    // Frees owned fields only; the enclosing record storage remains caller-owned.
    pub fn deinit(self: RelationRecord, allocator: std.mem.Allocator) void {
        allocator.free(self.source_key);
        allocator.free(self.target_key);
        allocator.free(self.evidence_basis);
        allocator.free(self.provider_name);
        allocator.free(self.provider_input_identity);
        for (self.caveats) |caveat| allocator.free(caveat);
        allocator.free(self.caveats);
        allocator.free(self.sort_key);
    }

    pub fn targetUnresolved(self: RelationRecord) bool {
        return std.mem.startsWith(u8, self.target_key, unresolved_prefix);
    }
};

pub const RelationAggregationReport = struct {
    candidate_file_count: usize,
    retained_candidate_file_count: usize,
    current_symbol_candidate_count: usize,
    relation_record_bound: usize,
    relation_record_bound_exceeded: bool,
    omitted_record_count: usize,
    providers: []RelationProviderReport,
    records: []RelationRecord,
    caveats: [][]const u8,

    pub fn deinit(self: RelationAggregationReport, allocator: std.mem.Allocator) void {
        for (self.providers) |file| {
            allocator.free(file.file_path);
            allocator.free(file.provider.input.identity);
        }
        allocator.free(self.providers);
        for (self.records) |record| record.deinit(allocator);
        allocator.free(self.records);
        for (self.caveats) |caveat| allocator.free(caveat);
        allocator.free(self.caveats);
    }
};

pub const default_symbol_display_limit: usize = 25;

pub const SymbolDisplay = struct {
    limit: usize = default_symbol_display_limit,
    explicit_limit: bool = false,
};

pub const Analysis = struct {
    allocator: std.mem.Allocator,
    history: History,
    scope: Scope,
    inspect: ?Inspect = null,
    definition_at: ?DefinitionAt = null,
    symbol_report: ?SymbolReport = null,
    project_symbol_report: ?ProjectSymbolReport = null,
    historical_symbol_report: ?HistoricalSymbolReport = null,
    relation_report: ?RelationAggregationReport = null,
    symbol_display: SymbolDisplay = .{},
    results: []Result,
    caveats: [][]const u8,

    pub fn deinit(self: *Analysis) void {
        for (self.results) |row| {
            self.allocator.free(row.path);
            for (row.lineage_aliases) |alias| self.allocator.free(alias);
            self.allocator.free(row.lineage_aliases);
            self.allocator.free(row.last_changed_commit);
            for (row.cochanges) |cc| self.allocator.free(cc.path);
            self.allocator.free(row.cochanges);
            for (row.caveats) |c| self.allocator.free(c);
            self.allocator.free(row.caveats);
            for (row.evidence) |ev| self.allocator.free(ev.commit);
            self.allocator.free(row.evidence);
        }
        self.allocator.free(self.results);
        if (self.symbol_report) |symbols| {
            self.allocator.free(symbols.provider.input.identity);
            for (symbols.symbols) |symbol| {
                self.allocator.free(symbol.path);
                self.allocator.free(symbol.name);
                if (symbol.current_line_history) |line_history| {
                    for (line_history.sample_commits) |commit| self.allocator.free(commit);
                    self.allocator.free(line_history.sample_commits);
                    for (line_history.caveats) |caveat| self.allocator.free(caveat);
                    self.allocator.free(line_history.caveats);
                }
            }
            self.allocator.free(symbols.symbols);
        }
        if (self.project_symbol_report) |project_symbols| {
            for (project_symbols.files) |file| {
                self.allocator.free(file.file_path);
                self.allocator.free(file.provider.input.identity);
                for (file.symbols) |symbol| {
                    self.allocator.free(symbol.path);
                    self.allocator.free(symbol.name);
                    if (symbol.current_line_history) |line_history| {
                        for (line_history.sample_commits) |commit| self.allocator.free(commit);
                        self.allocator.free(line_history.sample_commits);
                        for (line_history.caveats) |caveat| self.allocator.free(caveat);
                        self.allocator.free(line_history.caveats);
                    }
                }
                self.allocator.free(file.symbols);
            }
            self.allocator.free(project_symbols.files);
        }
        if (self.historical_symbol_report) |historical_symbols| historical_symbols.deinit(self.allocator);
        if (self.relation_report) |relations| relations.deinit(self.allocator);
        if (self.definition_at) |definition| {
            self.allocator.free(definition.syntax.candidates);
            self.allocator.free(definition.lsp.ranges);
        }
        if (self.inspect) |inspect| {
            self.allocator.free(inspect.requested_path);
            self.allocator.free(inspect.matched_path);
        }
        for (self.scope.include_prefixes) |prefix| self.allocator.free(prefix);
        self.allocator.free(self.scope.include_prefixes);
        for (self.scope.exclude_prefixes) |prefix| self.allocator.free(prefix);
        self.allocator.free(self.scope.exclude_prefixes);
        for (self.caveats) |c| self.allocator.free(c);
        self.allocator.free(self.caveats);
        self.allocator.free(self.history.head);
        self.allocator.free(self.history.integration_branch);
        if (self.history.range) |r| self.allocator.free(r);
    }
};
