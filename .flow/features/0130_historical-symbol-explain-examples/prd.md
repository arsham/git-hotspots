# Historical symbol explain examples

## Summary

Add public documentation examples that explain how `--explain` relates to
historical-symbol evidence. The examples must help users read file-level Git
history evidence, historical-symbol attribution rows, fallback pressure, and
aggregate-bound caveats without implying semantic lineage, dependency truth,
code-quality scoring, bug prediction, or ownership judgement.

## Requirements

- REQ-001: Audit current README, user guide, man page, and relevant validation
  checks for historical-symbol and `--explain` workflow wording.
- REQ-002: Add concise examples or update existing examples showing that
  file-level evidence remains primary and `--historical-symbols` adds bounded
  attribution evidence.
- REQ-003: Explain how fallback rows and fallback hunk pressure should be read
  when historical symbol attribution is unavailable, skipped, unsupported, or
  only partly matched.
- REQ-004: Explain how aggregate-bound caveats relate to retained historical
  symbol rows and why bounded output is still evidence, not complete lineage.
- REQ-005: Explain that relationship evidence is independent from historical
  symbol attribution and must not be read as dependency graph, call-graph, or
  semantic lineage truth.
- REQ-006: Preserve CLI flags, JSON schema, runtime behaviour, fixture goldens,
  scoring/ranking/confidence semantics, provider admission, cache, network,
  telemetry, release, tag, package, and remote behaviour.
- REQ-007: Keep public wording evidence-only: no bug prediction, developer
  performance, ownership, code-quality score, dependency-truth, or complete
  call-graph claims.
- REQ-008: Update validation anchors only if needed to keep the new examples
  from drifting.
- REQ-009: If the audit finds no useful docs change, add a tracked no-change
  proof instead of forcing churn.

## Acceptance

- ACC-001: A fresh reader can understand how `--explain` file evidence and
  `--historical-symbols` attribution evidence work together.
- ACC-002: The docs distinguish file-level evidence, historical-symbol rows,
  fallback pressure, aggregate-bound caveats, and relationship evidence.
- ACC-003: Protected runtime, schema, fixture, scoring, provider, release, and
  remote surfaces remain unchanged.
- ACC-004: Validation proves docs/man/examples remain coherent and prohibited
  claims are not introduced.
- ACC-005: Public readiness is recordable as `no_tag_needed` unless execution
  discovers a release-facing reason otherwise.

## Edge cases

- If the examples would require fresh fixture output, prefer existing checked-in
  snippets or prose summaries over changing goldens.
- If examples mention aggregate bounds, distinguish fixture non-exceeded truth
  from synthetic exceeded-bound test proof.
- If examples mention relationship evidence, state that it is separate evidence
  and not dependency or semantic call-graph truth.

## Verification

- `git diff --check`
- `zig build test`
- `zig build validate`
- `flow validate --target feature:0130`
- `flow validate --target brief:B002`
