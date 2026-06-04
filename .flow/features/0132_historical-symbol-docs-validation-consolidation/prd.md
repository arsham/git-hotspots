# Historical-symbol docs validation consolidation

## Summary

Audit the historical-symbol documentation validation surface and consolidate the
maintenance story if the current guards are fragmented. This is a
validation/docs-only slice over the historical-symbol documentation checks.

## Problem

Recent historical-symbol work added validation anchors for row-reading examples,
`--explain` examples, fallback pressure, aggregate-bound caveats, and output
consistency proof. The guardrails now span multiple validation helpers. Before
adding more product behaviour, we need a clean proof that the validation surface
is understandable and maintainable, or a narrow docs/validation refactor that
makes it so.

## Requirements

### REQ-001 Audit the historical-symbol docs validation surface

Inspect the current validation responsibilities across:

- `tools/validate-doc-surfaces.sh`
- `tools/validate-historical-symbol-docs.py`
- `tools/validate.sh`

Determine whether historical-symbol docs validation responsibilities are clear,
non-duplicative enough to maintain, and aligned with public docs/man surfaces.

### REQ-002 Preserve historical-symbol evidence boundaries

The slice must preserve existing public evidence boundaries:

- file-level hotspot evidence remains primary;
- historical-symbol rows are attribution evidence;
- fallback rows and fallback hunk pressure remain distinct;
- aggregate-bound fixture truth and synthetic exceeded-bound proof remain
  distinct;
- relationship evidence remains separate;
- no nearest-symbol, semantic-lineage, prediction, scoring, maintainer ranking,
  ownership, or code-quality judgement claims may be introduced.

### REQ-003 Deliver either no-change proof or narrow consolidation

If the current validation layout is clear enough, add a tracked no-change proof
at `docs/historical-symbol-docs-validation-consolidation.md` explaining the
inspected surfaces, current ownership split, and why no refactor is needed.

If the layout is fragmented or stale, apply the narrowest docs/validation-only
consolidation needed and record the rationale in the same proof artifact.

### REQ-004 Keep implementation surfaces protected

Do not change runtime behaviour, CLI behaviour, JSON/schema output, scoring,
provider admission, fixture golden data, release/tag/package metadata, remote
behaviour, network behaviour, telemetry, or cache behaviour.

### REQ-005 Keep validation executable

The final state must pass the repo validation ladder for this slice, including:

- `git diff --check`
- `zig build test`
- `zig build validate`
- `flow validate --target feature:0132`
- `flow validate --target brief:B002`

### REQ-006 Record public readiness without release side effects

Close-out must record no-tag public readiness. This slice must not push, publish,
create or move tags, create or update GitHub Releases, upload packages, or make
external side effects.

## Acceptance

- Historical-symbol docs validation ownership is audited across the three named
  validation surfaces.
- A tracked proof artifact exists at
  `docs/historical-symbol-docs-validation-consolidation.md`, whether or not code
  changes are needed.
- Any implementation is limited to docs/validation helper consolidation and
  remains narrow.
- Protected runtime, CLI, schema, fixture, provider, scoring, release, package,
  remote, network, telemetry, and cache surfaces do not change.
- Validation passes and Flow close-out can prove all required rows.

## Non-goals

- No runtime feature changes.
- No CLI option or help semantic changes.
- No fixture golden regeneration.
- No provider admission changes.
- No release, tag, package, push, or GitHub publication action.
- No history cleanup.

## Packet plan

### P1 Audit validation ownership

Inspect the named validation helpers and public historical-symbol validation
anchors. Decide whether current ownership is clear or fragmented.

### P2 Add proof or narrow validation consolidation

Add `docs/historical-symbol-docs-validation-consolidation.md`. If the audit finds
fragmentation, apply only the narrow docs/validation helper repair needed and
record why.

### P3 Validate and close proof

Run the slice validation ladder, confirm protected surfaces, and record no-tag
public readiness for close-out.
