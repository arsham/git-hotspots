# Changelog

## Unreleased

- File, inspect and module reports now recognise partial history from Git's
  promisor boolean settings, partial clone filters and partial clone extension.
- Run file, inspect and module investigations on one pinned local integration
  branch. Use the sole local `main` or `master`, or choose one with the shared
  `git-hotspots.integrationBranch` setting. Reports show the branch and full
  pin. Commit scans ignore checkout-specific Git config and use a temporary
  read-only view of shared Git history. `--since HEAD~1` is relative to the pin;
  other local branches cannot set bounds. Commit project settings and legacy
  module mappings on the integration branch. File sizes, current syntax and
  relationships, and explicit current-line blame use that same tree, never the
  caller's files, index or status. File and inspect JSON move to schema `"2"`:
  `dirty_worktree` changes from a boolean to `null` (not checked), and
  `current_size` is the pinned regular blob size. Current providers identify
  the commit, blob and path. Non-UTF-8 names are lossless byte arrays. Module
  list and detail JSON stay at schema `"1"`.
- Bind discovery to the named repository, not Git environment redirects.
  Reject effective Git policy and user settings sourced from a registered
  checkout. Do not launch Pyright if its runtime or package overlaps one.
- Inspect one direct Python call with `--definition-at LINE:COLUMN`. Compare
  same-spelling syntax candidates with optional isolated local Pyright evidence
  using `--local-lsp`. Both see the same bounded pinned blob, identified by
  commit, blob and SHA-256, without changing Git evidence or ranking. The v2
  `definition_at` object adds `commit_id` and nullable `blob_id`.
- Use bounded, ordered Git batches for uncached file inspection on eligible
  large Linux histories. Reports and ineligible inspections still use the
  serial scan. Batching adds no cache or option and preserves report evidence.
- Build x86_64 Linux release archives with Zig's baseline CPU rather than the
  packaging host's CPU, including archives used for Arch packages. CI checks
  extracted archive startup with a CPU-constrained emulator as well as natively.

## v0.1.0

- Save investigation defaults in optional user and project settings, with
  environment and CLI overrides and locally installed editor schemas.
- Define project modules and investigate activity with `--modules` and
  `--module`. Reports rank by distinct commits, support table and JSON, and
  keep unmapped activity separate.
- Build with Zig 0.17.1, the currently validated Zig version. Build and local
  packaging versions now use a shared resolver: development builds identify
  the commit and dirty state when available, while release packaging requires
  a clean exact tag or explicit version.

## v0.1.0-alpha.5

This alpha is a deterministic, local-first CLI that turns local Git history
into evidence for investigation. Reports are prompts for human review, not bug
predictions, objective code-quality ratings, ownership analysis, dependency
truth, or complete call-graph semantics.

Highlights include:

- File-level hotspot evidence from local Git history, including churn, change
  frequency, recency, co-change context, Git-detected rename lineage, file scale
  signals, confidence, caveats, and explainable per-result evidence.
- Public table, JSON, Markdown, inspect, scope, include-prefix, exclude-prefix,
  explain, and progress workflows documented for source-build users.
- Optional current working-tree symbol evidence through Tree-sitter lanes for
  Zig, Go, Python, JavaScript, Lua, Rust, TypeScript, and TSX. Symbol evidence is
  enrichment only and does not change score, rank, scope, Git history evidence,
  or inclusion decisions.
- Optional current-line history and bounded historical-symbol attribution for
  supported files, with caveats for shallow, partial, dirty, missing,
  unsupported, symlinked, generated, or too-large inputs.
- Optional public symbol-relationship evidence for supported language lanes.
  Relationship output is syntax evidence from supported providers, not package,
  module, dependency graph, type-analysis, runtime, or complete call-graph truth.
- Public documentation for combining historical-symbol attribution with
  relationship evidence while keeping the two streams independent and caveated.
- Human relationship-output readability improvements, including compact caveat
  summaries, relationship evidence summaries, clearer display-limit versus
  provider-cap omission wording, and guardrails that preserve duplicate-looking
  records when relation kind or evidence basis differs.
- Relationship fixture realism coverage, including a realistic Zig relationship
  golden and a validation matrix for admitted relationship lanes. These checks
  make fixture coverage expectations explicit without changing runtime provider
  behaviour or report schema.
- Local validation coverage for integration fixtures, provider output, public
  documentation guardrails, prohibited-claim checks, privacy scans,
  relationship fixture realism checks, and performance-budget smoke checks.
- Unpublished Linux archive and Arch dogfood packaging paths for local
  validation. These paths do not publish packages, create releases, create or
  push tags, upload artefacts, contact remotes, or require credentials by
  default.

### Usage notes

- At alpha.5 preparation, source builds used Zig 0.16.0 and changes were
  checked with `zig build validate`. See v0.1.0 above for the current Zig
  version.
- Use `--repo`, `--scope`, `--include-prefix`, and `--exclude-prefix` to choose
  the local evidence universe before scoring.
- Use `--symbols`, `--symbol-line-history`, `--historical-symbols`, and
  `--symbol-relationships` only when optional provider evidence is useful for
  the investigation.
- Treat provider and relationship sections as evidence with provenance and
  caveats. Do not treat them as runtime AI judgement, dependency analysis, or
  semantic ownership.
