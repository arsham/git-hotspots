# Historical-symbol docs validation command discoverability

This audit examined the historical-symbol docs validation surfaces so a fresh
contributor can find the command owner for each guard without reading planning
chat. The existing command split is usable, but the ownership map was only
implicit across prior proof notes. This document is the small discoverability
index.

## Branch decision

Keep the existing validation commands unchanged and add this docs-only index.
No new validation command, helper refactor, fixture golden change, runtime
change, CLI/help change, schema change, provider admission change, release
change, or remote action is needed.

## Command ownership index

| Guard or evidence boundary | Owning command | Surface checked |
| --- | --- | --- |
| Public historical-symbol guide, README, developer guide, and man-page anchors | `sh tools/validate-doc-surfaces.sh` | Required public anchors, privacy-safe public text, and cross-document historical-symbol wording |
| Historical provider-state fixture coverage | `python3 tools/validate-historical-symbol-docs.py provider-states ...` | `docs/historical-symbol-fixture-realism-matrix.md`, `docs/historical-provider-state-fixture-gap-audit.md`, and `fixtures/expected/historical-symbols.json` |
| Fallback row count versus fallback hunk pressure | `python3 tools/validate-historical-symbol-docs.py fallback-pressure ...` | `docs/historical-symbol-fixture-realism-matrix.md`, `docs/user-guide.md`, and `fixtures/expected/historical-symbols.json` |
| Aggregate-bound fixture truth versus synthetic exceeded-bound proof | `python3 tools/validate-historical-symbol-docs.py aggregate-bound ...` | `docs/historical-symbol-fixture-realism-matrix.md`, `docs/historical-aggregate-bound-seam-proof.md`, `src/historical_symbol_pipeline.zig`, and `fixtures/expected/historical-symbols.json` |
| Validation ladder wiring for those docs guards | `zig build validate` through `tools/validate.sh` | Calls `tools/validate-doc-surfaces.sh` and all three `tools/validate-historical-symbol-docs.py` modes |

The ellipses above stand for required positional arguments, not literal command
arguments. For executable invocations and their current input paths, see the
historical checks in [`tools/validate.sh`](../tools/validate.sh). Running
`zig build validate` invokes them through that script.

`tools/validate.sh` is the orchestration owner, not the semantic owner for the
individual docs guards. It records pass/fail rungs and fallback notes while the
shell and Python helpers keep their narrower responsibilities.

## Audit evidence

Inspected validation surfaces:

- `tools/validate-doc-surfaces.sh`
- `tools/validate-historical-symbol-docs.py`
- `tools/validate.sh`
- `docs/historical-symbol-docs-validation-consolidation.md`
- `docs/historical-symbol-fixture-realism-matrix.md`
- `docs/historical-provider-state-fixture-gap-audit.md`
- `docs/historical-aggregate-bound-seam-proof.md`
- `docs/historical-symbol-output-consistency-audit.md`
- `docs/historical-symbol-release-readiness-proof.md`
- `docs/historical-symbol-precision-audit.md`

The audit found a discoverability gap, not a command-ownership gap: the
commands already own distinct guard classes, but a contributor had to infer the
map from prior proofs and helper code. This index records the map directly.

## Protected surface proof

This change preserves the existing evidence boundaries:

- file-level Git-history evidence remains the primary hotspot truth;
- historical-symbol rows remain revision-local attribution evidence;
- file-level fallback rows and fallback hunk pressure remain distinct;
- checked-in aggregate-bound fixture truth remains separate from synthetic
  exceeded-bound proof;
- relationship evidence remains separate bounded syntax evidence; and
- no bug prediction, semantic-lineage, ownership, maintainer-ranking, scoring,
  telemetry, cache, release, package, or remote-publishing claim is added.

## Public readiness

No tag, release, package publication, push, remote action, GitHub publication,
or history cleanup is needed. The readiness decision is `no_tag_needed` because
this feature only adds a local docs/validation discoverability index and leaves
runtime and public-output semantics unchanged.
