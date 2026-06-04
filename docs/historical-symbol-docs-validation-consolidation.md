# Historical-symbol docs validation consolidation

Feature 0132 audited the historical-symbol docs validation surface. The current
ownership is clear enough to maintain, so no docs/validation helper refactor was
needed.

## Decision

No narrow consolidation change is required. The named helpers already split the
surface by responsibility:

- `tools/validate-doc-surfaces.sh` owns broad public docs and man-page anchor
  checks, privacy-safe public text checks, prohibited public wording checks, and
  cross-document presence checks for user-facing historical-symbol and
  relationship evidence language.
- `tools/validate-historical-symbol-docs.py` owns golden-backed
  historical-symbol fixture documentation checks for provider states, fallback
  hunk pressure, and aggregate-bound proof separation.
- `tools/validate.sh` owns orchestration: it calls both helpers from the broader
  validation ladder and keeps the docs/man checks executable with the rest of
  repo validation.

This split is non-duplicative enough to maintain: shell anchors guard public
surface drift, the Python helper guards structured fixture semantics, and the
main validation script wires those checks into the local ladder.

## Inspected surfaces

- `tools/validate-doc-surfaces.sh`
- `tools/validate-historical-symbol-docs.py`
- `tools/validate.sh`
- `README.md`
- `docs/user-guide.md`
- `docs/developer-guide.md`
- `man/git-hotspots.1`

## Protected surface proof

The audit did not modify runtime, CLI or schema code, fixture goldens, scoring,
provider admission, release or package metadata, remotes, network behaviour,
telemetry, or cache behaviour.

The inspected public docs and man page keep these evidence boundaries intact:

- file-level Git-history evidence remains the primary hotspot truth;
- historical-symbol rows remain revision-local attribution evidence;
- file-level fallback rows and fallback hunk pressure remain distinct;
- checked-in aggregate-bound fixture truth remains separate from synthetic
  exceeded-bound proof;
- relationship evidence remains a separate bounded syntax prompt;
- no nearest-symbol, semantic-lineage, prediction, scoring, maintainer ranking,
  ownership, or code-quality judgement claim was introduced.

## Public readiness

No tag, release, package publication, push, remote action, or GitHub publication
is needed for this docs/validation proof. The readiness decision is
`no_tag_needed` because this feature only records local validation ownership
proof and does not change shipped runtime behaviour or public release assets.

## Validation evidence

Fresh validation for this feature:

- `git diff --check`: pass
- `zig build test`: pass
- `zig build validate`: pass
- `flow validate --target feature:0132`: pass
- `flow validate --target brief:B002`: pass

## Notes

This is a no-change proof artifact. The only tracked change is this document,
which records the inspected surfaces, ownership split, decision, protected
surfaces, and no-tag public readiness for reviewer and reconcile close-out.
