# git-hotspots

> Before you refactor, ask Git where the pain is.

`git-hotspots` is a planned local-first CLI for finding files that deserve
engineering attention because they change often. It turns Git history into
clear, reproducible hotspot evidence for maintainers, refactoring work, code
review, onboarding, and coding-agent context.

The project is intentionally early. The current public alpha is source-buildable
and proves that a small, transparent command-line tool can surface useful
file-level hotspots before adding deeper language-aware analysis. The public
default remains source builds; local Linux binary and Arch package files are
unpublished dogfood tooling.

## Why

Code that changes often is worth attention. It may be fragile, strategically
important, under-tested, or simply central to how a project evolves.

`git-hotspots` starts from a simple idea:

> The riskiest code is not always the ugliest code. It is often the code
> everyone keeps changing.

That does not mean a hotspot is bad code. A hotspot is an investigation prompt:
a place to inspect, understand, test, document, or refactor with better context.

## What it should help with

`git-hotspots` should help answer questions like:

- where should we inspect first?
- where might tests or documentation pay off?
- where should a refactor proposal start?
- which files deserve extra review attention?
- which files should a coding agent understand before suggesting changes?

The tool should be evidence-first and careful. It should not claim to predict
bugs, measure objective code quality, or rank developers.

## First useful layer

The first implementation target is file-level evidence from local Git history:

- change frequency;
- churn from additions and deletions;
- recency;
- co-change with other files;
- conservative file lineage from Git-detected renames;
- file size or similar scale signals;
- confidence and caveats;
- explainable evidence for each result.

The goal is to produce reports that humans can read and tools can consume,
without uploading source code or depending on runtime AI judgement.

## Local-first by default

The project should preserve trust by default:

- analyse local repositories;
- avoid network access by default;
- avoid telemetry by default;
- prefer project-relative paths in shareable output;
- treat author identity and ownership metrics as sensitive;
- report shallow or partial history honestly instead of silently fetching more.

## Provider direction

The alpha includes one narrow opt-in provider path: `--symbols` can add
current working-tree Tree-sitter syntax evidence for retained ranked files, or
for one inspected file when combined with `--inspect PATH`. File-level Git
evidence remains the core product truth; provider output is optional
current-only enrichment.

Broader language and dependency insight should arrive through optional
providers rather than become the foundation of the project. Possible future
provider areas include:

- broader tree-sitter symbol spans;
- LSP data for richer language-aware relationships;
- ctags for broad symbol discovery;
- dependency graph data;
- line-attribution or history enrichers;
- test and coverage evidence.

Provider output should be enrichment, not hidden truth. Providers should expose
source, version, freshness, confidence, and failure state so reports can degrade
gracefully when a provider is unavailable or uncertain.

## Agent-ready, not agent-dependent

`git-hotspots` may produce Markdown, JSON, or other export formats that users
can pass to coding agents. Those exports should carry deterministic evidence,
provenance, and caveats.

The product truth remains local Git evidence. Agents are consumers of reports,
not the runtime authority for hotspot findings.

## Public alpha status

Run `git-hotspots --version` to identify the installed build.

This repository contains a narrow public alpha for local source builds. It does
not provide published packaged binaries, package-manager availability, release
tags, or a hosted service. Runtime behaviour is local-first: the CLI reads
local Git history and does not fetch, push, upload source, contact remotes, or
emit telemetry.

## Install from source

Prerequisites:

- Git available on `PATH`;
- Zig `0.17.1`, which is the currently validated Zig version for this alpha.

Build and run from a local checkout:

```sh
git clone <repo-url>
cd git-hotspots
zig build
./zig-out/bin/git-hotspots --version
./zig-out/bin/git-hotspots --help
```

Replace `<repo-url>` with the repository URL you intend to use. To try a local
build ahead of an installed package, run `zig build -p "$HOME/.local"` and put
`$HOME/.local/bin` first on `PATH`. The local binary can be removed manually
without changing the package. The build also installs the man page and offline
configuration schemas under the prefix; shell command lookup behaviour after
removal varies.

## Local Linux dogfood packaging

The repository also contains an unpublished local-only packaging path for Linux
dogfood use. It is intended to prove the release archive and Arch package shape
before any manual publication work exists.

On Arch, run `./tools/package-arch.sh` to build and check a native package;
its path is printed on completion. For an archive only, run
`./tools/release-linux.sh`. Both require a clean checkout at an exact release
tag, or an explicit release version set with `GIT_HOTSPOTS_VERSION`. A dirty
Git checkout is never packaged. Neither command installs the package.

Clean tagged builds report the release version; other checkouts report a
development identity with their commit and, when modified, a dirty marker.
An export without Git reports an unknown development identity unless an
explicit version is supplied.

Generated release archives and package files stay in ignored local output
directories. The default commands do not call GitHub APIs, upload files,
publish to AUR, fetch remote release metadata, create tags, emit telemetry, or
require credentials. GitHub Releases, AUR publication, signing, official
checksums, multi-platform builds, and hosted release automation remain future
work.

## Saved investigations

Optional user and project JSON settings remember a result `limit`, literal
`exclude-prefix` filters and project module mappings. Environment and explicit
CLI options override saved values. No files are created or rewritten. Use
`--help` for the quick reference and the [user guide](docs/user-guide.md#saved-settings-and-offline-editor-support)
for precedence, module migration and local editor schema associations.

## Documentation

- [`docs/user-guide.md`](docs/user-guide.md) covers first runs, common
  workflows, scope filters, inspect and symbol examples, and troubleshooting.
- [`man/git-hotspots.1`](man/git-hotspots.1) is the source-controlled manual
  page for synopsis, options, report semantics, caveats, and exit status.
- [`docs/developer-guide.md`](docs/developer-guide.md) records contributor
  boundaries, validation, docs drift rules, and public-claim guardrails.

Terminal help remains the quickest option reference:

```sh
./zig-out/bin/git-hotspots --help
./zig-out/bin/git-hotspots --explain
```

## CLI usage

Run the current local alpha with Zig:

```sh
zig build
./zig-out/bin/git-hotspots --repo . --limit 10 --format table
./zig-out/bin/git-hotspots --repo . --limit 10 --format json
./zig-out/bin/git-hotspots --repo . --limit 10 --format markdown
./zig-out/bin/git-hotspots --repo . --scope all --limit 10 --format markdown
./zig-out/bin/git-hotspots --repo . --scope project --limit 10 --format markdown
./zig-out/bin/git-hotspots --repo . --include-prefix src/ --limit 10 --format markdown
./zig-out/bin/git-hotspots --repo . --exclude-prefix .flow/ --limit 10 --format markdown
./zig-out/bin/git-hotspots --repo . --inspect src/main.zig --format markdown
./zig-out/bin/git-hotspots --repo . --symbols --format markdown
./zig-out/bin/git-hotspots --repo . --inspect src/main.zig --symbols --format markdown
./zig-out/bin/git-hotspots --repo . --inspect path/to/file.go --symbols --format markdown
./zig-out/bin/git-hotspots --repo . --inspect path/to/file.py --symbols --format markdown
./zig-out/bin/git-hotspots --repo . --inspect path/to/file.js --symbols --format markdown
./zig-out/bin/git-hotspots --repo . --inspect path/to/file.lua --symbols --format markdown
./zig-out/bin/git-hotspots --repo . --inspect path/to/file.rs --symbols --format markdown
./zig-out/bin/git-hotspots --repo . --inspect path/to/file.ts --symbols --format markdown
./zig-out/bin/git-hotspots --repo . --inspect path/to/file.tsx --symbols --format markdown
./zig-out/bin/git-hotspots --repo . --inspect src/main.zig --symbols --symbol-line-history --format markdown
./zig-out/bin/git-hotspots --repo . --inspect path/to/file.ts --symbols --symbol-line-history --format markdown
./zig-out/bin/git-hotspots --repo . --symbols --historical-symbols --format markdown
./zig-out/bin/git-hotspots --repo . --symbols --symbol-relationships --format markdown
./zig-out/bin/git-hotspots --repo . --inspect path/to/file.zig --symbols --symbol-relationships --format json
./zig-out/bin/git-hotspots --repo . --inspect path/to/file.go --symbols --symbol-relationships --format json
./zig-out/bin/git-hotspots --repo . --inspect path/to/file.py --symbols --symbol-relationships --format json
./zig-out/bin/git-hotspots --repo . --inspect path/to/file.js --symbols --symbol-relationships --format json
./zig-out/bin/git-hotspots --repo . --inspect path/to/file.lua --symbols --symbol-relationships --format json
./zig-out/bin/git-hotspots --repo . --inspect path/to/file.rs --symbols --symbol-relationships --format json
./zig-out/bin/git-hotspots --repo . --inspect path/to/file.ts --symbols --symbol-relationships --format json
./zig-out/bin/git-hotspots --repo . --inspect path/to/file.tsx --symbols --symbol-relationships --format json
./zig-out/bin/git-hotspots --repo . --progress --format json
./zig-out/bin/git-hotspots --explain
./zig-out/bin/git-hotspots --version
```

Supported options are `--repo`, `--limit`, `--format table|json|markdown`,
`--since`, `--scope all|project`, repeatable `--include-prefix`, repeatable
`--exclude-prefix`, `--modules`, `--module`, `--inspect`, `--symbols`,
`--symbol-line-history`, `--historical-symbols`, `--symbol-relationships`, `--progress`, `--explain`,
`--version`, and `--help`.
Invalid CLI combinations exit 2 with concise stderr diagnostics that name the
failed flag and, when deterministic, show a valid next command shape. For
example, `--symbol-line-history` requires `--symbols`, so use
`git-hotspots --repo . --symbols --symbol-line-history`; `--help` and `-h`
remain standalone, repository-independent option references.
During the alpha, omitted `--scope` defaults to `--scope project`, which
expands to the root literal exclude prefixes `.flow/`, `.zig-cache/`,
`zig-out/`, `target/`, `node_modules/`, `dist/`, `build/`, and `coverage/`, in
that order. Project scope is a convenience default, not a more correct view
than full local Git-history evidence. Use `--scope all` for the full local
Git-history evidence universe with no built-in project excludes. Include and
exclude prefixes are literal repo-relative Git path prefixes using `/`
separators; they are applied before hotspot scoring and co-change evidence,
with excludes winning over includes. They are not globs, pathspecs, gitignore
rules or regexes. `--inspect PATH` performs an exact
file drilldown within the selected scope, returning only that file's existing
hotspot row plus its rank in the full scoped evidence universe. If an old path
was accepted as an in-scope Git rename alias, `--inspect` may resolve that alias
to the canonical current path row. Use the Git-style `\t` escape to target a
path that contains a tab, for example `--inspect 'weird/tab\tname.txt'`;
literal control characters remain invalid. It does not rescore or bypass scope,
include, or exclude filters, and it cannot be combined with `--limit`. Reports
include scope metadata showing the selected scope, effective prefixes, and
bounded counts for paths and changes omitted by include or exclude filters.
Markdown output is a deterministic stdout report with run summary, scope,
caveats, ranked hotspots, and per-result evidence. `--version` is standalone
and prints the alpha version without requiring a Git repository.

**Investigate saved modules.**

Save `{"modules":{"Core":["src","lib"],"Docs":["docs"]}}` in
`.config/git-hotspots.json` at the repository root. Directory assignments
cannot repeat or overlap. If `modules` is absent, module commands use the
legacy root `.git-hotspots.json` mapping instead. If neither exists, the
command suggests adding `modules` to the project file. Then run:

```sh
./zig-out/bin/git-hotspots --repo . --modules --limit 5
./zig-out/bin/git-hotspots --repo . --module Core --limit 5
```

The first command counts distinct commits per module; the second ranks paths
as recorded in those commits. A move can contribute to both modules. Unmapped
activity is reported separately. Ordinary file ranking does not use the mapping,
but validates a present project mapping.
Follow an available inspect path with `--inspect`, using the same scope and
range, to see the file's whole observed history. Use `--format json` for the
[scriptable drill-down](docs/user-guide.md#investigate-saved-modules).

`--symbols` is opt-in. Without `--inspect`, it adds current working-tree
Tree-sitter syntax evidence for supported files among the retained ranked
hotspots. With `--inspect PATH`, it keeps the existing one-file drilldown and
adds symbols for the matched in-scope file. Supported paths are `.zig`, `.go`,
`.py`, `.js`, `.mjs`, `.cjs`, admitted `.jsx`, `.lua`, `.rs`, `.ts`, `.mts`,
`.cts`, and `.tsx`, with provider freshness, failure, confidence, caveats, and
local provenance in the report.
Symbol evidence is current-only enrichment: it does not change file score,
rank, confidence, co-change evidence, Git rename lineage, scope, or
inclusion/exclusion decisions. Unsupported ranked current files are counted;
unsupported or unavailable inspected current files preserve file evidence and
report provider caveats without parser diagnostics, source snippets, absolute
paths, remotes, author identities, or commit messages. Go support does not
evaluate packages, build tags, cgo, dependency graphs, semantic symbol lineage,
scoring, or ranking. Python support does not evaluate imports, packages,
virtual environments, dependency graphs, generated-source policy, scoring,
ownership, or semantic moves. JavaScript support for `.js`, `.mjs`, `.cjs`,
and admitted `.jsx` files does not evaluate Node, packages, workspaces, module
resolution, TypeScript, TSX, dependency graphs, semantic symbol lineage,
scoring, or ownership. Lua symbol output for `.lua` files does not evaluate
packages, `require`, runtime modules, types, metatables, dynamic table keys,
dependency graphs, runtime execution, semantic symbol lineage, scoring,
or ownership; it makes no maintainer judgement, bug prediction, or code-quality
claim. Rust support for `.rs` files does not evaluate Cargo, crates, module
resolution, macro expansion output, cfg feature selection, type checking, or
dependency graphs; it makes no semantic symbol lineage, scoring, or ownership
claim. TypeScript/TSX support for
`.ts`, `.mts`, `.cts`, and `.tsx` files does not evaluate packages,
workspaces, tsconfig, module resolution, type checking, dependency graphs, or
cache; it makes no semantic symbol lineage, scoring, or ownership claim.

Provider capability matrix:

| Language lane | Inspected paths | `--symbols` provider | `--symbols` evidence | `--symbol-line-history` evidence | `--historical-symbols` evidence | `--symbol-relationships` evidence | Explicit boundary |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Zig | `.zig` | `tree-sitter-zig` | current working-tree symbols for the matched file | current-line Git evidence for HEAD line ranges | revision-local hunk attribution through `tree-sitter-zig` when parsing succeeds | public opt-in `tree-sitter-zig-relations` syntax evidence | no packages, build graph, comptime, generated-code truth, dependencies, semantic moves, true semantic lineage, scoring, or ownership claims |
| Go | `.go` | `tree-sitter-go` | current working-tree symbols for the matched file | current-line Git evidence for HEAD line ranges | revision-local hunk attribution through `tree-sitter-go` when parsing succeeds | public opt-in `tree-sitter-go-relations` syntax evidence | no packages, modules, build tags, cgo, dependency graphs, method-set or interface semantics, true semantic lineage, scoring, or ownership claims |
| Python | `.py` | `tree-sitter-python` | current working-tree symbols for the matched file | current-line Git evidence for HEAD line ranges | revision-local hunk attribution through `tree-sitter-python` when parsing succeeds | public opt-in `tree-sitter-python-relations` syntax evidence | no imports, packages, virtual environments, dependency graphs, generated-source policy, call-graph truth, scoring, or ownership claims |
| JavaScript | `.js`, `.mjs`, `.cjs`, admitted `.jsx` | `tree-sitter-javascript` | current working-tree symbols for the matched file | current-line Git evidence for HEAD line ranges | revision-local hunk attribution through `tree-sitter-javascript` when parsing succeeds | public opt-in `tree-sitter-javascript-relations` syntax evidence | no Node, packages, workspaces, module resolution, TypeScript, TSX, dependency graphs, call-graph truth, scoring, or ownership claims |
| Lua | `.lua` | `tree-sitter-lua` | current working-tree symbols for the matched file | current-line Git evidence for HEAD line ranges | revision-local hunk attribution through `tree-sitter-lua` when parsing succeeds | public opt-in `tree-sitter-lua-relations` syntax evidence | no package, require, runtime module resolution, metatables, dynamic table keys, dependency graphs, runtime execution, scoring, or ownership claims |
| Rust | `.rs` | `tree-sitter-rust` | current working-tree symbols for the matched file | current-line Git evidence for HEAD line ranges | revision-local hunk attribution through `tree-sitter-rust` when parsing succeeds | public opt-in `tree-sitter-rust-relations` syntax evidence | no Cargo, crates, module resolution, macro expansion output, cfg feature selection, type checking, dependency graphs, call-graph truth, scoring, or ownership claims |
| TypeScript | `.ts`, `.mts`, `.cts` | `tree-sitter-typescript` | current working-tree symbols for the matched file | current-line Git evidence for HEAD line ranges | revision-local hunk attribution through `tree-sitter-typescript` when parsing succeeds | public opt-in `tree-sitter-typescript-relations` syntax evidence | no packages, workspaces, tsconfig, module resolution, type checking, dependency graphs, cache, call-graph truth, scoring, or ownership claims |
| TSX | `.tsx` | `tree-sitter-tsx` | current working-tree symbols for the matched file | current-line Git evidence for HEAD line ranges | revision-local hunk attribution through `tree-sitter-tsx` when parsing succeeds | public opt-in `tree-sitter-tsx-relations` syntax evidence | no React, DOM, packages, type analysis, dependency graphs, cache, call-graph truth, scoring, or ownership claims |
| Unsupported current files | all other paths | unsupported fallback | provider reports `unsupported` and keeps inspected file evidence | no current-line evidence | file-level fallback only when retained by historical attribution | unsupported | no parser diagnostics, source snippets, parsed symbols, relationship support, or scoring claims |

`--symbol-line-history` is a second opt-in layer that requires `--symbols`. It
adds current-line Git evidence for current Zig, Go, Python, JavaScript, Lua,
Rust, TypeScript, or TSX symbol line ranges using one local current-line Git
evidence command per supported retained ranked file, or for the inspected file
when `--inspect PATH` is present. Current-line evidence is collected only when
symbol ranges are valid and the current file is clean. Current-line evidence is
for the lines occupied by a symbol at HEAD;
it is not true symbol history, historical identity tracking, or `git log -L`.
Output is summary-only: commit counts, bounded sample commit ids, timestamps,
confidence, freshness, failure state, and caveats. It does not emit author
identities, commit messages, source snippets, remotes, private repo names, or
absolute paths, and it does not change file score, rank, confidence,
co-change evidence, scope, or lineage.

`--historical-symbols` is a third opt-in layer that requires `--symbols`. It
adds bounded true historical hunk attribution for retained ranked-file
candidates and reports parent file rank/score, revision-local symbol
name/kind/range where available, status, change counts, line-pressure
aggregates, sample commits, provider state, confidence, fallback counts, and
caveats. It uses the same current symbol provider lanes, with file-level
fallback rows when a historical blob cannot be parsed. It is local-only
evidence, not semantic symbol lineage, reference/use analysis, ownership, bug
prediction, scoring replacement, or a ranking input.

See `docs/user-guide.md` for the historical-symbol caveat glossary and
`docs/historical-symbol-fixture-realism-matrix.md` for the checked-in fixture
coverage matrix.

`--symbol-relationships` is an opt-in relationship layer that requires
`--symbols`. It currently adds bounded local Tree-sitter relation evidence for
retained ranked-file candidates in Zig, Go, Python, JavaScript, Lua, Rust,
TypeScript, and TSX lanes, and reports source and target endpoints, unresolved
targets, provider identity, freshness, failure, confidence, caveats, record
bounds, and omitted counts. Human table and Markdown output add a compact
relationship evidence summary with non-zero relation-kind counts, uncertainty
counts for unresolved or unknown evidence, `human_display_sample_omitted` for
rows hidden only by the human display limit, and
`provider_partial_evidence_omitted` for provider-cap partial evidence; record
bound omissions remain separate. They also compact repeated row caveats into
stable `C1`-style references plus one caveat summary. JSON keeps per-record
caveat arrays. Relationship evidence is caveated investigation
context only: it is not call-graph truth, dependency proof, ownership,
developer metrics, bug prediction, scoring replacement, or a ranking input.

To drill into a relationship record, read the human summary first, then match a
shown row to the JSON fields. For example, the checked-in Go relationship
fixture reports
`emitted=15 kinds=contains:8,reference:2,call:1,import_include:1,unknown:2,unresolved:1`
and `human_display_sample_omitted=9` in table and Markdown output. One shown
row links `file:src/example.go` to
`symbol:src/example.go:Runner:type` with provider
`tree-sitter-go-relations`, input `working-tree:src/example.go`, freshness
`fresh`, failure `ok`, confidence `medium`, and evidence basis
`go top-level declaration containment`. In JSON, the same evidence appears
under `symbol_relationships.records[]` as `kind`, `direction`,
`source_endpoint`, `target_endpoint`, `target_unresolved`, `evidence_basis`,
provider name and input, freshness, failure, confidence, and per-record
`caveats`. Read those fields together: the provider name says which local
syntax lane produced the record, the evidence basis says what syntax pattern was
observed, and the caveats preserve the boundary that this is investigation
context rather than dependency, call-graph, ownership, quality, or bug truth.

Omission wording also matters. `human_display_sample_omitted` means table and
Markdown hid extra rows only to keep the human report compact; JSON still keeps
the bounded records. `provider_partial_evidence_omitted` and bound-omitted
counts are different: they mean provider or record bounds stopped some evidence
from being reported. Unknown or unresolved targets, such as TSX rows for JSX or
type-only syntax, are still useful prompts when paired with low confidence and
caveats; they do not fabricate a local target. Duplicate-looking records can be
meaningful when their relation kind or evidence basis differs.

See `docs/user-guide.md` for the relationship caveat glossary and provider
caveat table covering bounded syntax proof, unknown relation-like syntax,
unresolved endpoints, external-string endpoints, and the difference between
human display omissions and provider-cap omissions.

Provider capability claims are summarised in this README and the user guide;
contributor rules for keeping those claims validation-owned live in
`docs/developer-guide.md`.

Use these layers together as progressively narrower local evidence, not as a
replacement for review. Start with file hotspots to choose where to inspect,
add `--symbols` to see current working-tree structure, add
`--symbol-line-history` when the current line ranges need recent Git context,
use `--historical-symbols` when changed hunks need revision-local attribution,
and add `--symbol-relationships` when bounded syntax relationships can suggest
nearby code to inspect. Each layer keeps repo-relative output, local provenance,
and caveats; none changes the file ranking or proves dependencies, calls,
ownership, bugs, or code quality.

Use `--explain` before sharing a provider-heavy report when a reader needs the
static scoring contract first. It explains the file-level ranking evidence that
remains primary; historical-symbol rows then add bounded revision-local hunk
attribution or explicit file-level fallback pressure, aggregate-bound caveats
say whether retained historical rows reached the deterministic cap, and
relationship rows stay a separate bounded syntax prompt rather than dependency
or call-graph truth.

For a focused historical-symbol and relationship workflow, choose a narrow
repo-relative scope or one `--inspect PATH` target first. Run
`--symbols --historical-symbols` to inspect revision-local hunk attribution and
fallback evidence, then run the same scoped question with
`--symbols --symbol-relationships` to inspect bounded current syntax
relationships. Keep the streams independent: historical attribution does not
explain why churn happened, and relationship evidence does not prove dependency
truth, call-graph truth, ownership, quality, or bug risk. Unsupported provider
lanes are unavailable enrichment, not failed hotspot analysis.

When reading historical-symbol rows, start with the parent file hotspot, then
read each row as either revision-local symbol evidence or file-level fallback
evidence. A fixture row such as `src/example.zig` with `Name: file fallback`,
`Provider state: skipped`, and `Fallbacks: 4` means one fallback row carries
four unmatched hunks; it is not permission to guess the nearest symbol. If the
summary says `Aggregate record bound exceeded: false`, that checked-in fixture
proved the non-exceeded case. Synthetic tests, not enlarged public goldens,
prove the exceeded-bound branch.

Git-detected file renames are folded conservatively when both the old and new
paths are in scope. This is file-path lineage from local Git history only, not
symbol or function lineage, semantic ownership, bug prediction, quality scoring,
or developer ranking.

Use `--progress` when a long local analysis would benefit from coarse runtime
feedback. It is opt-in, writes bounded phase and elapsed-time lines to stderr
only, and does not add timing or progress fields to table, JSON, or Markdown
reports.

## Large repository recipes

Large repositories can start with explicit exploratory scopes while preserving a
clear escape hatch to full local Git-history evidence. These recipes use only
supported local CLI options and do not change scoring, report schemas, or
local-first runtime behaviour.

For a project-focused recent run that keeps workflow metadata out of the first
pass, bound history by revision and enable progress feedback:

```sh
./zig-out/bin/git-hotspots --repo . --scope project --since HEAD~500 --progress --limit 20 --format markdown
```

For a source-focused pass, combine a literal repo-relative prefix with a bounded
revision range:

```sh
./zig-out/bin/git-hotspots --repo . --include-prefix src/ --since HEAD~1000 --limit 20 --format markdown
```

Bounded runs are exploratory scopes: they reduce the selected history or output
for a specific question, but they are not more correct than a full-history run
and are not hidden correctness claims. If you omit `--since`, `git-hotspots`
analyses the full reachable local history selected by the scope and prefix
options. Use `--scope all` when you want the full tracked-path evidence universe
instead of the alpha project preset.

## How to read scores

Run `git-hotspots --explain` to print the static scoring explanation without
requiring a Git repository. The current score is the sum of frequency, churn,
recency, and co-change evidence:

- frequency = `change_count * 10`;
- churn = `min((additions + deletions) / 25, 40)`;
- recency is `20` at the selected HEAD timestamp and otherwise decays by age in
  days to a floor of `0`;
- co-change = `min(cochange_total * 2, 20)`.

Confidence is `high` when a row has at least three changes and no caveats,
`medium` when it has at least two changes, and `low` otherwise. Caveats call
out shallow history, partial or promisor history, dirty worktrees, binary or
non-text churn, large commits, Git-detected rename lineage, scope-partial
lineage, and paths deleted or not present at HEAD.

Hotspots are local Git-history investigation prompts. They are not bug
predictions, objective code-quality ratings, maintainer judgement, developer
rankings, productivity analytics, AI/LLM judgement, or technical-debt scores.

Use the full local validation workflow before release or maintainer close-out:

```sh
zig build validate-all
```

`zig build pre-commit` remains the faster commit gate. `zig build validate`
runs the broader local ladder and prints a privacy-safe evidence summary;
`zig build validate-all` adds the provider proof aggregate.

## Current limitations

- This alpha is source-buildable, with unpublished local Linux dogfood
  packaging for release archive and Arch package checks.
- Report truth is deterministic file-level Git-history evidence.
- Broad provider, cache, dependency, test, and coverage enrichers are future
  work; the current provider path supports opt-in current working-tree
  Tree-sitter syntax evidence for retained ranked files or one inspected file
  across Zig, Go, Python, JavaScript, Lua, Rust, TypeScript, and TSX symbols.
- Runtime defaults remain local-only and do not perform network access.

## Contributing

Issues and small focused pull requests are welcome during alpha. Please see
[`CONTRIBUTING.md`](CONTRIBUTING.md) before proposing changes.

## License

`git-hotspots` is licensed under the Apache License, Version 2.0. See
[`LICENSE`](LICENSE).

## Status

This repository has an executable file-level public alpha. It is not a
published packaged release yet.
