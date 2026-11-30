# Documentation index

Choose a task below. Guides describe current usage and contributor workflows;
proofs, audits, spikes, and decisions record evidence at a point in time and
may not describe current behaviour. Check the guides and implementation for
current behaviour.

## Use and contribute

- [Use git-hotspots](user-guide.md), or see the [demo report](demo-report.md).
- [Develop and validate changes](developer-guide.md).
- For current checks, use the [validation ladder](developer-guide.md#validation-ladder).
  For earlier results, see [real-repository validation](real-repo-validation.md)
  and [packaging smoke evidence](packaging-smoke-evidence.md).
- [Build and review a release archive](release-workflow.md).
- The [alpha.5 tag checklist](release-tag-checklist.md) records that release's
  preparation; it is not a runbook for the next release.

## Understand evidence and provider design

- [Provider and symbol evidence contract](provider-symbol-evidence-contract.md).
- [Symbol relationship architecture](symbol-relationship-architecture.md) and
  [provider expansion strategy](relation-provider-expansion-strategy.md).
- [Tree-sitter language records](tree-sitter.md), including admission, queries,
  imports, and proofs.

## Review recorded investigations

These records provide context and validation evidence, not a current feature
inventory or an instruction to implement their recommendations.

- Historical symbol attribution: [architecture](historical-symbol-attribution-architecture.md),
  [aggregate bound proof](historical-aggregate-bound-seam-proof.md),
  [failed-state proof](historical-failed-state-seam-proof.md),
  [provider-state fixture audit](historical-provider-state-fixture-gap-audit.md),
  [fixture matrix](historical-symbol-fixture-realism-matrix.md),
  [precision audit](historical-symbol-precision-audit.md),
  [output consistency audit](historical-symbol-output-consistency-audit.md),
  [release readiness proof](historical-symbol-release-readiness-proof.md),
  [docs validation consolidation](historical-symbol-docs-validation-consolidation.md),
  and [validation command index](historical-symbol-docs-validation-command-discoverability.md).
- Relationships: [fixture matrix](relationship-fixture-realism-matrix.md),
  [output noise audit](relationship-output-noise-audit.md), and
  [sample realism audit](relationship-output-sample-realism-audit.md).
- Cross-provider caveats: [wording audit](provider-specific-caveat-wording-audit.md).
- Performance: [cache decision](performance-cache-decision.md) and
  [streaming Git ingestion spike](streaming-git-ingestion-spike.md).
