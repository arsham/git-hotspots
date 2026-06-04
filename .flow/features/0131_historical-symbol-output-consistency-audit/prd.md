# Historical symbol output consistency audit

## Summary

Audit historical-symbol output interpretation across public and validation
surfaces after the recent row-reading and explain examples. The feature either
adds a tracked no-change readiness proof or applies narrow docs/validation-only
repairs when stale wording, caveat naming, fallback pressure wording, or
aggregate-bound wording drifts across surfaces.

## Requirements

- REQ-001: Inspect table, JSON, Markdown, `--explain`, README, user guide, man
  page, and validation anchor surfaces that describe historical-symbol evidence.
- REQ-002: Compare wording for historical-symbol rows, file-level evidence,
  fallback row pressure, fallback hunk pressure, provider fallback states, and
  aggregate-bound caveats.
- REQ-003: Preserve the distinction that file hotspot evidence remains primary
  and historical-symbol rows are attribution evidence.
- REQ-004: Preserve the distinction between checked-in fixture non-exceeded
  aggregate-bound truth and synthetic exceeded-bound proof.
- REQ-005: Preserve the distinction between fallback rows and fallback hunk
  pressure.
- REQ-006: Preserve the distinction between historical-symbol evidence and
  relationship evidence.
- REQ-007: Avoid claims that hotspots predict bugs, judge code quality, rank
  developers, prove dependency/call-graph truth, or infer ownership.
- REQ-008: If all inspected surfaces are consistent, add a tracked no-change
  proof artifact at `docs/historical-symbol-output-consistency-audit.md`.
- REQ-009: If stale wording is found, apply narrow docs/validation-only repairs
  and record the inspected surfaces in `docs/historical-symbol-output-consistency-audit.md`.
- REQ-010: Add or update validation anchors only when they guard the audited
  consistency contract and do not duplicate broad prose checks unnecessarily.
- REQ-011: Do not change runtime behavior, CLI flags/options, JSON schema,
  fixture golden data, scoring/ranking/confidence, provider admission, release
  tags, package metadata, remotes, network behavior, telemetry, or cache
  behavior.
- REQ-012: Leave the worktree clean and pass the required validation ladder.

## Acceptance

- ACC-001: A fresh reader can see which surfaces were inspected and whether the
  result was no-change proof or docs/validation repair.
- ACC-002: Public wording remains evidence-only and local-first, without bug
  prediction, quality scoring, developer ranking, ownership, dependency truth,
  or semantic-lineage overclaims.
- ACC-003: Historical-symbol table/JSON/Markdown/`--explain` documentation stays
  internally consistent about fallback pressure and aggregate-bound caveats.
- ACC-004: The feature closes with reviewer-visible proof for `git diff
  --check`, `zig build test`, `zig build validate`, relevant Flow validation,
  and no-tag public readiness.

## Edge cases

- Table and Markdown may use human wording, but JSON schema and field semantics
  must remain unchanged.
- A no-change proof is acceptable when all surfaces are already consistent.
- Validation anchors should be stable and specific; do not create brittle full
  paragraph matches.

## Verification

- `git diff --check`
- `zig build test`
- `zig build validate`
- `flow validate --target feature:0131`
- `flow validate --target brief:B002`
- `tools/flow-closeout-check.sh` with a privacy-safe sibling smoke or skip
  reason during close-out
