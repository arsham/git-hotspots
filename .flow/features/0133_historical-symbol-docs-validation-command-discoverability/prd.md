# Historical-symbol docs validation command discoverability

## Problem

Historical-symbol documentation guardrails now span several validation surfaces:
`tools/validate-doc-surfaces.sh`, `tools/validate-historical-symbol-docs.py`,
and `tools/validate.sh`. The ownership is proven by recent consolidation work,
but contributors still need a fast way to identify which command owns each
historical-symbol docs guard without rediscovering it from validation scripts.

## Outcome

Provide a docs/validation-only discoverability slice that makes validation
command ownership for historical-symbol docs guards easy to inspect. The slice
must either add a small durable index/note, or record a tracked no-change proof
if the existing proof artifact is already sufficient.

## Requirements

1. Audit the current historical-symbol docs validation ownership surfaces:
   `tools/validate-doc-surfaces.sh`, `tools/validate-historical-symbol-docs.py`,
   `tools/validate.sh`, and the current historical-symbol proof/audit docs.
2. Decide whether contributors need a new or updated index/note to discover
   which validation command owns each historical-symbol docs guard.
3. If a discoverability gap exists, add or update a narrow docs/validation note
   or index without changing runtime behaviour or output semantics.
4. If no gap exists, add or update a tracked proof explaining why no additional
   index is needed.
5. Preserve historical evidence boundaries: file-level evidence remains primary,
   historical-symbol rows remain attribution evidence, fallback row vs fallback
   hunk pressure stays distinct, aggregate-bound caveats stay distinct, and
   relationship evidence remains separate.
6. Do not change runtime behaviour, CLI/help semantics, JSON/schema shape,
   fixture golden data, scoring, provider admission, release/tag/package,
   GitHub publication, remote/network/telemetry/cache behaviour, or files
   outside this repository.
7. Do not push, publish, package, or perform history cleanup.

## Acceptance

- A fresh contributor can identify the validation command ownership for the
  historical-symbol docs guards without reading this planning discussion.
- The delivered artifact is either a narrow index/note/proof document or a
  narrow validation/docs helper change justified by the audit.
- The scope remains docs/validation-only.
- Existing validation passes: `git diff --check`, `zig build test`,
  `zig build validate`, `flow validate --target feature:0133`, and
  `flow validate --target brief:B002`.
- Close-out includes no-tag public readiness and either a privacy-safe second
  smoke repo for `tools/flow-closeout-check.sh` or an explicit skip reason.

## Verification

- Inspect the named validation surfaces and any historical-symbol proof/audit
  docs used as discoverability anchors.
- Run the validation commands listed in Acceptance.
- Reviewer independently verifies protected surfaces and command-ownership
  discoverability.
