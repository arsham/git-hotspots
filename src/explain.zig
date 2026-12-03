const std = @import("std");

pub const text =
    \\# git-hotspots scoring explanation
    \\
    \\## Purpose
    \\
    \\Hotspots are local Git-history investigation prompts. They point to files
    \\that changed often or recently, carried churn, or repeatedly changed with
    \\other files in the selected evidence universe. The history comes from one
    \\pinned local integration branch, not the caller's current branch.
    \\
    \\## Score components
    \\
    \\- frequency = change_count * 10
    \\- churn = min((additions + deletions) / 25, 40)
    \\- recency = 20 at the integration pin timestamp; otherwise it decays by age
    \\  in days as max(0, 20 - age_days)
    \\- cochange = min(cochange_total * 2, 20)
    \\- total = frequency + churn + recency + cochange
    \\
    \\The current score is only this sum of file-level Git-history evidence.
    \\
    \\## Confidence
    \\
    \\- high: at least 3 changes and no history row caveats
    \\- medium: at least 2 changes
    \\- low: anything else
    \\
    \\## Caveats
    \\
    \\Caveats reduce how much confidence to place in a hotspot prompt. Current
    \\caveat classes include:
    \\
    \\- shallow history, where available commits may be incomplete
    \\- partial or promisor history, where available objects may be incomplete
    \\- binary or non-text churn that Git cannot count normally
    \\- large commits whose co-change evidence may be capped or caveated
    \\- absent, non-regular or unavailable paths at the integration pin (metadata only)
    \\- Git-detected file rename lineage and scope-partial lineage
    \\
    \\## Scope filters
    \\
    \\The --scope flag selects a deterministic evidence universe. During the
    \\alpha, the default --scope project preset expands to these root literal
    \\exclude prefixes, in order: .flow/, .zig-cache/, zig-out/, target/,
    \\node_modules/, dist/, build/, coverage/. Project scope is a convenience
    \\default, not a more correct view than full local Git-history evidence.
    \\Use --scope all for the full local Git-history evidence universe with no
    \\built-in project excludes.
    \\
    \\Include and exclude prefixes are literal repo-relative prefixes using '/'
    \\separators. They are not globs, regexes, pathspecs, gitignore rules, or
    \\project configuration.
    \\
    \\Filters apply before aggregation, scoring, co-change evidence, and limit.
    \\Excludes win over includes. Scoped reports change the evidence universe, so
    \\compare scoped and unscoped reports with that boundary in mind.
    \\
    \\## Rename lineage
    \\
    \\Git-detected file renames are folded conservatively when both the old and
    \\new paths are in scope. Accepted old-path aliases contribute to the
    \\canonical current path row instead of appearing as duplicate ranked rows,
    \\and --inspect may resolve an accepted alias to that canonical row.
    \\
    \\Lineage is limited to local Git file rename edges. It is not symbol or
    \\function lineage, semantic ownership, bug prediction, quality scoring, or
    \\developer ranking.
    \\
    \\## Current symbols
    \\
    \\The --symbols flag is opt-in. Without --inspect, it adds current
    \\integration-tree Tree-sitter Zig, Go, Python, JavaScript, Lua, Rust,
    \\TypeScript, or TSX symbols for supported files among the retained ranked
    \\hotspots. With --inspect PATH, it keeps the one-file drilldown and adds
    \\symbols for the matched in-scope .zig, .go, .py, .js, .mjs, .cjs,
    \\admitted .jsx, .lua, .rs, .ts, .mts, .cts, or .tsx file. Provider output is
    \\current-only enrichment with freshness, failure, confidence, caveats, and
    \\local provenance.
    \\
    \\Symbol evidence does not change file score, rank, confidence, co-change
    \\evidence, Git rename lineage, scope, or inclusion/exclusion decisions.
    \\Unsupported ranked current files are counted; unsupported or unavailable
    \\inspected current files preserve file evidence and report provider caveats
    \\without parser diagnostics or source snippets. Go support does not evaluate
    \\packages, build tags, cgo, dependency graphs, semantic symbol lineage,
    \\scoring, or ranking. Python support does not evaluate imports, packages,
    \\virtual environments, generated-source policy, dependency graphs, scoring,
    \\ownership, or semantic moves. JavaScript support for .js, .mjs, .cjs, and
    \\admitted .jsx files does not evaluate Node, packages, workspaces, module
    \\resolution, TypeScript, TSX, dependency graphs, semantic symbol lineage,
    \\scoring, or ownership. Lua support for .lua files does not evaluate package,
    \\require, runtime module resolution, metatables, dynamic table keys,
    \\dependency graphs, runtime execution, semantic symbol lineage, scoring,
    \\or ownership; it makes no maintainer judgement, bug prediction, or
    \\code-quality claim. Rust support for .rs files does not evaluate Cargo,
    \\crates, module resolution, macro expansion output, cfg feature selection,
    \\type checking, or dependency graphs; it makes no semantic symbol lineage,
    \\scoring, or ownership claim. TypeScript/TSX support for .ts, .mts, .cts,
    \\and .tsx files does not evaluate packages, workspaces, tsconfig, module
    \\resolution, type checking, dependency graphs, or cache; it makes no
    \\semantic symbol lineage, scoring, or ownership claim.
    \\
    \\### Provider capability matrix
    \\
    \\| Language lane | Inspected paths | --symbols provider | --symbols evidence | --symbol-line-history evidence | --historical-symbols evidence | --symbol-relationships evidence | Explicit boundary |
    \\| --- | --- | --- | --- | --- | --- | --- | --- |
    \\| Zig | .zig | tree-sitter-zig | current integration-tree symbols for the matched file | current-line Git evidence for pinned line ranges | revision-local hunk attribution through tree-sitter-zig when parsing succeeds | public opt-in tree-sitter-zig-relations syntax evidence | no packages, build graph, comptime, generated-code truth, dependencies, semantic moves, true semantic lineage, scoring, or ownership claims |
    \\| Go | .go | tree-sitter-go | current integration-tree symbols for the matched file | current-line Git evidence for pinned line ranges | revision-local hunk attribution through tree-sitter-go when parsing succeeds | public opt-in tree-sitter-go-relations syntax evidence | no packages, modules, build tags, cgo, dependency graphs, method-set or interface semantics, true semantic lineage, scoring, or ownership claims |
    \\| Python | .py | tree-sitter-python | current integration-tree symbols for the matched file | current-line Git evidence for pinned line ranges | revision-local hunk attribution through tree-sitter-python when parsing succeeds | public opt-in tree-sitter-python-relations syntax evidence | no imports, packages, virtual environments, dependency graphs, generated-source policy, call-graph truth, scoring, or ownership claims |
    \\| JavaScript | .js, .mjs, .cjs, admitted .jsx | tree-sitter-javascript | current integration-tree symbols for the matched file | current-line Git evidence for pinned line ranges | revision-local hunk attribution through tree-sitter-javascript when parsing succeeds | public opt-in tree-sitter-javascript-relations syntax evidence | no Node, packages, workspaces, module resolution, TypeScript, TSX, dependency graphs, call-graph truth, scoring, or ownership claims |
    \\| Lua | .lua | tree-sitter-lua | current integration-tree symbols for the matched file | current-line Git evidence for pinned line ranges | revision-local hunk attribution through tree-sitter-lua when parsing succeeds | public opt-in tree-sitter-lua-relations syntax evidence | no package, require, runtime module resolution, metatables, dynamic table keys, dependency graphs, runtime execution, scoring, or ownership claims |
    \\| Rust | .rs | tree-sitter-rust | current integration-tree symbols for the matched file | current-line Git evidence for pinned line ranges | revision-local hunk attribution through tree-sitter-rust when parsing succeeds | public opt-in tree-sitter-rust-relations syntax evidence | no Cargo, crates, module resolution, macro expansion output, cfg feature selection, type checking, dependency graphs, call-graph truth, scoring, or ownership claims |
    \\| TypeScript | .ts, .mts, .cts | tree-sitter-typescript | current integration-tree symbols for the matched file | current-line Git evidence for pinned line ranges | revision-local hunk attribution through tree-sitter-typescript when parsing succeeds | public opt-in tree-sitter-typescript-relations syntax evidence | no packages, workspaces, tsconfig, module resolution, type checking, dependency graphs, cache, call-graph truth, scoring, or ownership claims |
    \\| TSX | .tsx | tree-sitter-tsx | current integration-tree symbols for the matched file | current-line Git evidence for pinned line ranges | revision-local hunk attribution through tree-sitter-tsx when parsing succeeds | public opt-in tree-sitter-tsx-relations syntax evidence | no React, DOM, packages, type analysis, dependency graphs, cache, call-graph truth, scoring, or ownership claims |
    \\| Unsupported current files | all other paths | unsupported fallback | provider reports unsupported and keeps inspected file evidence | no current-line evidence | file-level fallback only when retained by historical attribution | unsupported | no parser diagnostics, source snippets, parsed symbols, relationship support, or scoring claims |
    \\
    \\--symbol-line-history is opt-in and requires --symbols. It adds
    \\current-line Git evidence for current Zig, Go, Python, JavaScript, Lua,
    \\Rust, TypeScript, or TSX symbol line ranges for supported retained ranked
    \\files, or for the inspected file when --inspect PATH is present. Current-line
    \\evidence uses Git blame at the integration pin and valid ranges from the
    \\same pinned regular blob. Caller files, index and status are not read.
    \\It is not true symbol history, historical identity tracking, or git log -L.
    \\It reports commit-count and timestamp summaries without author identities,
    \\commit messages, source snippets, remotes, or absolute paths. This is not
    \\symbol lineage, ownership, scoring input, or semantic history.
    \\
    \\--historical-symbols is opt-in and requires --symbols. It adds bounded
    \\true historical hunk attribution for retained ranked-file candidates and
    \\reports revision-local symbols when the provider can parse a historical
    \\blob, with file-level fallback rows when it cannot. It uses the same
    \\current symbol provider lanes and does not change score, rank, confidence,
    \\co-change evidence, scope, lineage, or file-level evidence. This is not
    \\semantic symbol lineage, reference/use analysis, ownership, bug prediction,
    \\scoring replacement, or a ranking input.
    \\
    \\--symbol-relationships is opt-in and requires --symbols. It adds bounded
    \\local Tree-sitter relation evidence for Zig, Go, Python, JavaScript, Lua,
    \\Rust, TypeScript, and TSX retained ranked-file candidates, or for the
    \\inspected file when --inspect PATH is present. Relation evidence is
    \\syntax-only: contains, direct calls, local direct identifier references,
    \\external imports/includes, unresolved identifiers, and ambiguous syntax. It
    \\is not call-graph truth, dependency proof, semantic language analysis,
    \\scoring, ownership, developer metrics, or bug prediction.
    \\
    \\## Combining evidence layers
    \\
    \\Use the layers as progressively narrower local investigation prompts:
    \\
    \\- file hotspots choose candidate files from frequency, churn, recency, and
    \\  co-change evidence
    \\- --symbols describes current integration-tree structure for supported files
    \\- --symbol-line-history adds Git context for pinned line ranges
    \\- --historical-symbols adds revision-local hunk attribution with fallback
    \\- --symbol-relationships suggests bounded syntax-adjacent code to inspect
    \\
    \\These provider layers keep local provenance and repo-relative paths. They
    \\report unsupported states as caveats and do not change ranking, scoring,
    \\report schema, or file-level evidence. Relationship rows are bounded syntax
    \\context, not dependency proof or a complete call graph.
    \\
    \\## Limitations and non-claims
    \\
    \\Scores are not bug predictions, objective code-quality ratings, maintainer
    \\judgement, developer rankings, productivity analytics, AI/LLM judgement,
    \\semantic ownership, or technical-debt scores.
    \\
    \\## Runtime guarantees
    \\
    \\This explanation is static. It does not inspect a repository, run Git
    \\analysis, contact remotes, use providers, use cache, require network
    \\access, upload source, or emit telemetry.
    \\
;

test "explanation includes exact scoring snippets" {
    inline for (.{
        "frequency = change_count * 10",
        "churn = min((additions + deletions) / 25, 40)",
        "recency = 20 at the integration pin timestamp",
        "max(0, 20 - age_days)",
        "cochange = min(cochange_total * 2, 20)",
        "total = frequency + churn + recency + cochange",
    }) |snippet| {
        try std.testing.expect(std.mem.indexOf(u8, text, snippet) != null);
    }
}

test "explanation includes confidence and non-claim boundaries" {
    inline for (.{
        "high: at least 3 changes and no history row caveats",
        "medium: at least 2 changes",
        "low: anything else",
        "not bug predictions",
        "objective code-quality ratings",
        "developer rankings",
        "semantic ownership",
        "productivity analytics",
        "AI/LLM judgement",
        "--symbols flag is opt-in",
        "supported files among the retained ranked",
        "--symbol-line-history is opt-in and requires --symbols",
        "Tree-sitter Zig, Go, Python, JavaScript, Lua, Rust",
        "Symbol evidence does not change file score",
        "JavaScript support for .js, .mjs, .cjs, and",
        "Lua support for .lua files",
        "support for .rs files",
        "support for .ts, .mts, .cts,",
        "Provider capability matrix",
        "| Zig | .zig |",
        "| Lua | .lua |",
        "| Rust | .rs |",
        "| TSX | .tsx |",
        "Unsupported current files",
        "current-line Git evidence for pinned line ranges",
        "--historical-symbols evidence",
        "--symbol-relationships evidence",
        "not true symbol history, historical identity tracking, or git log -L",
        "--symbol-relationships is opt-in and requires --symbols",
        "local Tree-sitter relation evidence for Zig, Go, Python, JavaScript, Lua",
        "Relation evidence is",
        "Combining evidence layers",
        "file hotspots choose candidate files",
        "Relationship rows are bounded syntax",
        "public opt-in tree-sitter-zig-relations syntax evidence",
        "public opt-in tree-sitter-go-relations syntax evidence",
        "public opt-in tree-sitter-lua-relations syntax evidence",
        "public opt-in tree-sitter-typescript-relations syntax evidence",
        "| Zig | .zig | tree-sitter-zig | current integration-tree symbols for the matched file | current-line Git evidence for pinned line ranges | revision-local hunk attribution through tree-sitter-zig when parsing succeeds | public opt-in tree-sitter-zig-relations syntax evidence |",
    }) |snippet| {
        try std.testing.expect(std.mem.indexOf(u8, text, snippet) != null);
    }
}
