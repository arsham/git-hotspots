# Historical-symbol output consistency audit

Feature 0131 audit artifact.

## Result

No stale wording was found in the inspected historical-symbol output surfaces.
No docs/validation-only repair was needed.

## Inspected surfaces

- `README.md`
- `docs/user-guide.md`
- `docs/developer-guide.md`
- `docs/historical-symbol-fixture-realism-matrix.md`
- `man/git-hotspots.1`
- `tools/validate-doc-surfaces.sh`
- `tools/validate-historical-symbol-docs.py`

## Consistency criteria

- File-level hotspot evidence remains the primary local Git-history truth.
- Historical-symbol rows stay revision-local attribution evidence, not semantic
  lineage, ownership, dependency truth, bug prediction, code-quality scoring,
  or developer ranking.
- Fallback rows and fallback hunk pressure stay distinct.
- Checked-in aggregate-bound realism stays separate from synthetic exceeded-
  bound proof.
- Relationship evidence stays separate from historical-symbol evidence.
- JSON field names and semantics stay unchanged.

## Validation evidence

- `git diff --check`: pass
- `zig build test`: pass
- `zig build validate`: pass
- `flow validate --target feature:0131`: pass
- `flow validate --target brief:B002`: pass
- `tools/flow-closeout-check.sh -Dsmoke-skip-reason=NoSecondLocalRepo`: pass

## Notes

This is a no-change proof artifact. It documents the inspected surfaces and the
consistency criteria used to confirm that the wording already matches the audit
contract.
