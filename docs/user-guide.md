# git-hotspots user guide

This guide shows how to learn `git-hotspots` from a source checkout. The
source release is local-first and source-buildable. Local Linux binary and Arch
packaged dogfood files exist for unpublished use; source builds remain the
public default until packages are published.

## Source-build setup

Prerequisites:

- Git with `--attr-source` support on `PATH`.
- Zig `0.17.1`.
- A local Git worktree to analyse.

Build from a checkout:

```sh
zig build
./zig-out/bin/git-hotspots --version
./zig-out/bin/git-hotspots --help
```

For a user-local override, run `zig build -p "$HOME/.local"` and put
`$HOME/.local/bin` first on `PATH`. The local binary can be removed manually
without changing the package; shell lookup behaviour after removal varies. The
man page is installed under the same prefix.

Before sharing changes to this repository, run the local validation workflow:

```sh
zig build validate
```

## First run

Start with the default project scope and table output. The checkout locates
its repository; committed evidence comes from its integration branch:

```sh
./zig-out/bin/git-hotspots --repo . --limit 10 --format table
```

Use `--explain` when you want the scoring semantics without analysing a
repository:

```sh
./zig-out/bin/git-hotspots --explain
```

Hotspots are investigation prompts from deterministic local Git-history
evidence. Treat a row as a place to inspect, test, document, or refactor with
more context, not as a bug prediction or a code-quality rating.

### Choose the integration branch

The default is the sole existing local branch named `main` or `master`. If
both or neither exist, or you use a different integration branch, choose it in
shared repository configuration:

```sh
git config --local git-hotspots.integrationBranch trunk
```

Use one literal UTF-8 local branch name, not `HEAD`, a `refs/...` name, a remote
or a revision expression. The branch must already exist locally, but need not
be checked out. Per-worktree config, includes (including conditional includes),
global config and environment overrides do not select this branch. The command
never checks out the branch or creates a worktree, and Git transport is denied.

Each invocation resolves the branch to one full commit ID. File reports and
inspect put `integration_branch` beside `head` in `analysis.history`; module
reports put them in `history`. Table and Markdown show the branch and pin too.
Check both fields when comparing separate commands: the next invocation may
see a newer tip. Committed history uses repository-wide Git config, without
per-worktree config or `includeIf.onbranch` from any checkout. Repository
redirects such as `GIT_DIR` and `GIT_WORK_TREE` do not override `--repo`.
The command declines if it cannot verify the registered worktree locations,
if any registered worktree is inside Git metadata, or if effective Git
configuration comes from a checkout. Ordinary shared Git metadata and external
operator files are allowed, including Git includes. Paths to effective policy
files can use one symbolic link to an external directory, including a relative
target with `..`, if the link and every step stay outside registered worktrees
and Git metadata. A final path outside the checkout is not enough. Use a
direct path if the route cannot be verified. The same pin
supplies project settings, legacy module mappings, file sizes and optional
current provider bytes. The caller's working tree locates the repository; its
files, index and status are not evidence. The same pin and effective options
produce the same report regardless of the caller, with the optional Pyright
observation conditional on the same installed backend being available. If Git
cannot supply the pinned tree or an attribute blob needed for committed diffs,
the command stops rather than reporting a partial tree or guessing at churn.

### Limit the integration history

Use `--since HEAD~1` to start after the pinned commit's first parent, even
from a topic or detached worktree. `HEAD`, `@`, and the selected branch name
refer to the pin in this option. You may also use a local tag or an unambiguous
commit ID or abbreviation. All support Git parent operators such as `~N` and
`^N`. A two-dot range such as `v1.0..HEAD` is accepted only if the right endpoint
resolves to the pin. The lower endpoint must be a provable ancestor in the
available history. Other local branches are rejected even if they point to an
ancestor. Use `refs/tags/NAME` to disambiguate a tag. Unrelated commits, reflogs,
remote-tracking refs, symmetric ranges and unprovable shallow boundaries are
rejected.
`history.range` reports the resolved full `lower..upper` IDs, or null when the
scan has no lower bound.

## Local Linux dogfood package path

The local packaging path is for Linux dogfood validation only. It is not a
published GitHub Release, AUR package, package-manager install promise, or
multi-platform distribution.

Run `./tools/package-arch.sh` on Arch to build and check a package, or
`./tools/release-linux.sh` for the archive alone. The package command prints
its output path. A release requires a clean exact release tag or a valid
`GIT_HOTSPOTS_VERSION`; dirty Git checkouts are rejected. Development builds
include the commit and dirty status when available. Neither command installs
anything into a system or user prefix.

The
default release and package commands do not contact remotes, fetch release
metadata, upload files, publish to AUR, create tags, emit telemetry, or require
credentials.

## Common workflows

### Table output for quick terminal review

```sh
./zig-out/bin/git-hotspots --repo . --limit 20 --format table
```

Table output is a compact human view for a first pass. Use it to choose a small
set of files for follow-up.

### JSON output for tools

```sh
./zig-out/bin/git-hotspots --repo . --limit 20 --format json
```

JSON output is deterministic and includes report metadata, caveats, scope
metadata, ranked rows, and evidence fields suitable for downstream tools.

### Markdown output for review notes

```sh
./zig-out/bin/git-hotspots --repo . --limit 20 --format markdown
```

Markdown output is useful when you want a shareable report with run summary,
scope, caveats, ranked hotspots, and per-result evidence.

### Progress for longer local runs

```sh
./zig-out/bin/git-hotspots --repo . --scope project --since HEAD~500 --progress --format markdown
```

`--progress` writes coarse phase lines to stderr only. It does not add progress
or timing fields to table, JSON, or Markdown reports.

## Scope, include, and exclude filters

Omitted `--scope` is the same as `--scope project`. Project
scope excludes these literal repo-root prefixes before scoring:

```text
.flow/ .zig-cache/ zig-out/ target/ node_modules/ dist/ build/ coverage/
```

Use `--scope all` when you want the full tracked-path evidence universe:

```sh
./zig-out/bin/git-hotspots --repo . --scope all --limit 20 --format markdown
```

Use literal repo-relative prefixes to narrow or exclude evidence before
scoring. Prefixes are not globs, regexes, pathspecs, or gitignore rules.
Excludes win over includes.

```sh
./zig-out/bin/git-hotspots --repo . --include-prefix src/ --limit 20 --format markdown
./zig-out/bin/git-hotspots --repo . --exclude-prefix docs/ --limit 20 --format markdown
```

Bounded scopes are exploratory views for a question. They are not more correct
than a full-history run.

## Saved settings and offline editor support

The optional user file is `git-hotspots/config.json` under an absolute
`XDG_CONFIG_HOME`. If that variable is unset, empty or relative, the file is
under `$HOME/.config` when `HOME` is absolute; otherwise there is no user file.
Commit the project file, `.config/git-hotspots.json`, at the repository root
on the selected integration branch. `--repo` can name any worktree or
subdirectory in that repository. A path absent at the pin is normal; the
command never creates or rewrites settings. User settings stay local to the
operator and do not need to be committed. Keep the user file outside every
registered worktree and its Git metadata. Direct paths and one verifiable
external directory link are supported, as for Git policy files. A missing file
under an ordinary directory still means no user settings.

Sources apply in order: defaults, user file, project file, environment and CLI.
Every loaded source is validated, even if a later source overrides it. `limit`
is a positive integer (default 10); `exclude-prefix` is an array of literal
repo-relative prefixes (default `[]`). `GIT_HOTSPOTS_LIMIT` is a positive
integer and `GIT_HOTSPOTS_EXCLUDE_PREFIX` is a JSON array. Empty environment
values are invalid. The winning array replaces the earlier array; repeated CLI
exclusions form a single list. `[]` clears earlier exclusions but not the scope
preset. An inherited limit is validated but does not affect `--inspect`;
explicit `--limit` with `--inspect` remains invalid.

A project file can also contain `modules`. Both files may include an optional
string `$schema` as inert metadata: the runtime never opens or fetches it.
Unknown keys, duplicate keys, unreadable or over-1 MiB files and invalid values
fail with a diagnostic on stderr and no report. Project files must be regular
blobs: a symlink, gitlink, directory or missing blob object is not an absent
setting. Help, version and explain do not load settings. Example project file:

```json
{"limit": 5, "exclude-prefix": ["vendor/"], "modules": {"Core": ["src"]}}
```

Schemas are installed at `<prefix>/share/git-hotspots/schemas/`, including
`user.schema.json`, `project.schema.json` and their shared local reference.
Associate each settings file with its corresponding installed schema in your
editor's local JSON settings. For example, in VS Code's user settings, replace
`<local-schema-URI>` with a file URL for the installed schema directory:

```json
{"json.schemas": [
  {"fileMatch": ["**/git-hotspots/config.json"], "url": "<local-schema-URI>/user.schema.json"},
  {"fileMatch": ["**/.config/git-hotspots.json"], "url": "<local-schema-URI>/project.schema.json"}
]}
```

Editor schemas check individual names and paths, but not every runtime rule,
such as overlapping module directories. The schema's maximum limit is the
64-bit unsigned maximum; runtime accepts only values fitting the target's
`usize`, which may be smaller. Editors using floating-point JSON numbers may
round large integers and cannot reliably enforce the exact upper boundary. The
runtime remains authoritative. No network access is required for local schema
references.

## Investigate saved modules

Add a `modules` object to `.config/git-hotspots.json` at the repository root
and commit it on the integration branch:

```json
{"modules": {"Core": ["src", "lib"], "Docs": ["docs"]}}
```

If `modules` is absent, module commands fall back to the legacy root
`.git-hotspots.json` committed at the same pin. Its entire contents are the
mapping:

```json
{"Core": ["src", "lib"], "Docs": ["docs"]}
```

If neither is present, the diagnostic directs you to commit `modules` in the
project file. A selected but invalid or unavailable file fails instead of
falling back to a checkout copy or treating the mapping as absent.

Use unique, non-empty names that do not start with `-`, and non-empty arrays
of repo-relative directory names with `/` separators. A trailing `/` is
optional. Absolute paths, empty, `.` and `..` components, control characters,
backslashes and colons are invalid. A directory can appear only once; nested
assignments are invalid even within the same module. Historical directories
need not exist at the integration pin. A present project `modules` replaces the
legacy mapping, even when empty; the unselected legacy file is not opened.
Project mappings are validated even for ordinary file reports. A mapping of
`{}` is valid and empty.

For example, while on the chosen integration branch, save the modern file and
commit it before running the module commands:

```sh
git add .config/git-hotspots.json
git commit -m "Configure hotspot modules"
./zig-out/bin/git-hotspots --repo . --modules --limit 5
./zig-out/bin/git-hotspots --repo . --module Core --limit 5
```

`--modules` lists modules with observed activity, ordered by distinct commits
and then by name. `--module NAME` lists historical contributing paths in that
module, ordered by distinct contributing commits and then by path. A commit
that touches two files in one module counts once there. A Git-detected rename
counts for both endpoints if in scope, with deletions assigned to the source
and additions to the destination. The mapping and path filters apply to the
paths recorded in each commit. Commit frequencies are not additive across
paths or modules. Unmapped activity is always separate, not a ranked module.

Copy an available inspect path to `--inspect` with the same repository,
`--since` and scope filters, without `--limit`. Compare the branch and full
pin in the two reports: the branch is resolved again on each invocation. With
the same pin and effective scope, inspect shows the file's whole observed
history in that selection, not its module contribution. A link may
be unavailable when the old and new paths cross a scope boundary, a path was
reused, the file resolver is ambiguous, or evidence is incomplete. The
historical contribution remains visible. These counts are investigation
prompts, not explanations for why a file or module changed.

Module reports support table (default) and JSON. Keep `--limit`, `--since`,
`--scope`, prefix filters and `--progress` if useful; do not combine module
modes with one another, `--inspect`, Markdown, or symbol options. Module
history is local, with Git transport denied. A shallow boundary can
appear as additions in Git's observed diff;
those lines are not evidence that the file was first created there.

### Script a module drill-down

1. Run `git-hotspots --repo PATH --modules --limit 1 --format json`. Check
   the exit status and `schema_version: "1"`, then take the first
   `rows[].name` if `rows` is not empty.
2. With the same repository, range and scope, run `--module NAME --limit 1
   --format json` using that name as one argument. This also returns schema
   `"1"`. The first `rows[].name` is
   the historical path, and `rows[].inspect_path` is the exact argument to
   pass to `--inspect` if non-null. Pass arguments directly, not through shell
   interpolation.
3. For a non-null link, use `--inspect PATH --format json` with the same
   selection and no `--limit`. Use the file decoder for schema `"2"`, not the
   module decoder. Verify that `integration_branch` and the full `head` match
   across the reports. Read the file report's `results[0].path`
   and `results[0].change_count`, not the module contribution's counters.

Module JSON has `schema_version: "1"` and `mode` (`modules` or `module`). In
module detail, `module` and `directories` identify the selected mapping;
otherwise these are null and `rows[].directories` identifies each listed
module's directories. Row `name` is a string, or for a Git path that is not
UTF-8, an array of path bytes (with no inspect link). `rows[].counts` and
`unmapped` contain `commit_count`, `additions`, `deletions`, `binary_count`
(path endpoints without line counts), and up to three commit samples in
`evidence`. Each sample has a full `commit` ID and line deltas (`additions`
and `deletions`, both null if no text line counts), plus `binary_count`.
`limit` and `total_rows` distinguish display truncation from the counted
scope. `history` gives `integration_branch`, the full pin `head`, `range`
(null for all reachable), and observed `commit_count`; `scope` gives
`selected_scope` and effective
`include_prefixes` and `exclude_prefixes`.

Successful reports exit 0, including empty `rows`. Check `history.is_shallow`,
`history.is_partial`, `history.is_bounded` and `caveats` before treating a
result as representative. The human report discloses the same limits. Exit 1
means settings, selection or local Git evidence failed; stdout has no report.
Exit 2 means invalid CLI arguments. Diagnostics and optional progress go to
stderr. Do not treat a failed command or incomplete history as zero activity.

## Inspect and symbols

### Inspect one file

Use `--inspect PATH` for one exact repo-relative file within the selected scope:

```sh
./zig-out/bin/git-hotspots --repo . --inspect src/main.zig --format markdown
```

Inspect keeps the file-level Git-history row and records the row rank in the
full scoped evidence universe. It does not rescore, bypass scope filters, or
combine with `--limit`. An accepted in-scope Git rename alias may resolve to the
canonical current path. Use the Git-style `\t` escape for a tab in a path, for
example `--inspect 'weird/tab\tname.txt'`; literal control characters are
invalid.

### Which definition does this Python call refer to?

In the matched `.py` file, pick a position inside a direct call name such as
`choose` in `choose()`, not an attribute in `obj.choose()`. Supply `LINE:COLUMN`
as positive decimal integers. Both are one-based; the column counts UTF-8
bytes, not display cells or characters. Tabs are one byte. A column within a
multi-byte character selects that character; reported range ends are exclusive.

```sh
./zig-out/bin/git-hotspots --inspect src/example.py --definition-at 12:5
./zig-out/bin/git-hotspots --inspect src/example.py --definition-at 12:5 --local-lsp --format json
```

The first command finds the call occurrence and same-spelling `def` and `class`
names in source order. It does not resolve scope or binding. An empty candidate
list can be useful: the call could refer to an assignment, an import or a
builtin. This check needs no external language tooling. It reads one UTF-8
regular blob up to 128 KiB at the integration pin. It never follows symlinks or
gitlinks, or uses checkout bytes. Syntax does not need Linux; the optional
isolated Pyright backend does.

`--local-lsp` requests one definition from Pyright using the same snapshot. It
is never saved or run by default. This needs Linux with unprivileged Bubblewrap,
system Python 3.9+ and Node, and a trusted Pyright package in the system npm or
local-account Mason layout described in the
[developer guide](developer-guide.md#python-definition-proof). Pyright receives
an in-memory document with a synthetic URI, no workspace, checkout, inherited
configuration, or host network. Runtime and package paths must not overlap a
registered worktree or its Git metadata, including when reached via symlinks. No downloads, project indexing or unsandboxed
retry are attempted. It cannot establish full-project bindings or past
behaviour. Missing or unsuccessful provider evidence does not discard the
syntax observation or change Git results, renames, score, rank or symbol rows.

JSON adds `definition_at` only when requested. It contains the matched `path`,
selected `position`, `basis`, `coordinates`, `commit_id`, `blob_id` (null if
no regular blob was selected), `snapshot_sha256` (null if no bytes were read),
two separate observations and their `comparison`. Table and
Markdown show the same evidence. Ranges have `start` and `end` points, each with
`line` and `column`. Neither view exports source snippets, foreign URIs or raw
provider diagnostics.

- `syntax.status`: `found` provides the `occurrence` and possibly empty
  `candidates`; `no_call` means a valid position outside a direct-call name;
  `invalid_position` means outside the line's bytes; `invalid_source` means
  the snapshot failed the UTF-8, NUL, line-ending or Tree-sitter parse checks.
  These checks do not validate Python compiler semantics or interpret encoding
  declarations. `unsupported` means not a `.py` file; `unavailable` covers
  absent, unavailable, non-regular or oversized pinned source;
  `failed` means syntax extraction could not run.
- `lsp.status`: `not_requested` means no opt-in, `not_run` means no admitted
  occurrence, and `unavailable`, `timed_out` and `failed` identify different
  provider limits or errors. `no_result` is an empty answer. `outside_document`
  means all answers were discarded as foreign. `resolved` and `multiple` mean
  one or several distinct accepted same-document ranges. `discarded_foreign`
  also flags mixed replies with at least one rejected foreign location.
- `comparison`: `matches_candidates` means every accepted range matches a
  syntax candidate's name range; `disagreement` means at least one does not
  match the complete candidate list. `inconclusive` marks a comparison limited
  by truncation; `not_compared` means there was no accepted Pyright range.
  Either observation reports at most 16 ranges and sets `truncated` if it
  omitted more. Agreement is not proof that candidate syntax resolves a call.

### Add current symbols

Use `--symbols` when you want current integration-tree symbol evidence for
supported file types. Providers read bounded regular blobs (up to 1 MiB).
Table and Markdown show the integration pin and repo-relative file path, but
not the blob ID in symbol-only output. For the full commit, blob and path
identity of a regular input, use `--format json` and read the symbol provider's
`provenance.input`. The separate `--definition-at` section reports its own
commit ID, blob ID and snapshot digest when available. Git can report paths
with control bytes, such as literal tabs, but symbol and relation providers do
not admit those names. Without `--inspect`, provider output is attached to
supported files among the retained ranked hotspots. With `--inspect PATH`,
provider output stays focused on the matched inspected file:

```sh
./zig-out/bin/git-hotspots --repo . --symbols --format markdown
./zig-out/bin/git-hotspots --repo . --inspect src/main.zig --symbols --format markdown
./zig-out/bin/git-hotspots --repo . --inspect path/to/file.py --symbols --format json
./zig-out/bin/git-hotspots --repo . --inspect path/to/file.rs --symbols --format json
```

Supported symbol lanes are Zig, Go, Python, JavaScript, Lua, Rust, TypeScript,
and TSX. Provider evidence is current-only enrichment. It does not change score,
rank, confidence, co-change evidence, Git rename lineage, scope, or inclusion
and exclusion decisions.

### Provider capability matrix

Provider capability summary:

| Language lane | Current symbols | Current-line history | Historical symbols | Public relationships |
| --- | --- | --- | --- | --- |
| Zig `.zig` | supported | supported | supported with revision-local provider fallback | supported by `tree-sitter-zig-relations` |
| Go `.go` | supported | supported | supported with revision-local provider fallback | supported by `tree-sitter-go-relations` |
| Python `.py` | supported | supported | supported with revision-local provider fallback | supported by `tree-sitter-python-relations` |
| JavaScript `.js`, `.mjs`, `.cjs`, `.jsx` | supported | supported | supported with revision-local provider fallback | supported by `tree-sitter-javascript-relations` |
| Lua `.lua` | supported | supported | supported with revision-local provider fallback | supported by `tree-sitter-lua-relations` |
| Rust `.rs` | supported | supported | supported with revision-local provider fallback | supported by `tree-sitter-rust-relations` |
| TypeScript `.ts`, `.mts`, `.cts` | supported | supported | supported with revision-local provider fallback | supported by `tree-sitter-typescript-relations` |
| TSX `.tsx` | supported | supported | supported with revision-local provider fallback | supported by `tree-sitter-tsx-relations` |
| Other current files | unsupported fallback | unsupported | file-level fallback only when retained | unsupported |

Detailed provider capability matrix (evidence and explicit boundaries):

| Language lane             | Inspected paths                        | `--symbols` provider     | `--symbols` evidence                                             | `--symbol-line-history` evidence               | `--historical-symbols` evidence                                                        | `--symbol-relationships` evidence                                | Explicit boundary                                                                                                                                                    |
| ------------------------- | -------------------------------------- | ------------------------ | ---------------------------------------------------------------- | ---------------------------------------------- | -------------------------------------------------------------------------------------- | ---------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Zig                       | `.zig`                                 | `tree-sitter-zig`        | current integration-tree symbols for the matched file            | current-line Git evidence for pinned line ranges | revision-local hunk attribution through `tree-sitter-zig` when parsing succeeds        | public opt-in `tree-sitter-zig-relations` syntax evidence        | no packages, build graph, comptime, generated-code truth, dependencies, semantic moves, true semantic lineage, scoring, or ownership claims                          |
| Go                        | `.go`                                  | `tree-sitter-go`         | current integration-tree symbols for the matched file            | current-line Git evidence for pinned line ranges | revision-local hunk attribution through `tree-sitter-go` when parsing succeeds         | public opt-in `tree-sitter-go-relations` syntax evidence         | no packages, modules, build tags, cgo, dependency graphs, method-set or interface semantics, true semantic lineage, scoring, or ownership claims                     |
| Python                    | `.py`                                  | `tree-sitter-python`     | current integration-tree symbols for the matched file            | current-line Git evidence for pinned line ranges | revision-local hunk attribution through `tree-sitter-python` when parsing succeeds     | public opt-in `tree-sitter-python-relations` syntax evidence     | no imports, packages, virtual environments, dependency graphs, generated-source policy, call-graph truth, scoring, or ownership claims                               |
| JavaScript                | `.js`, `.mjs`, `.cjs`, admitted `.jsx` | `tree-sitter-javascript` | current integration-tree symbols for the matched file            | current-line Git evidence for pinned line ranges | revision-local hunk attribution through `tree-sitter-javascript` when parsing succeeds | public opt-in `tree-sitter-javascript-relations` syntax evidence | no Node, packages, workspaces, module resolution, TypeScript, TSX, dependency graphs, call-graph truth, scoring, or ownership claims                                 |
| Lua                       | `.lua`                                 | `tree-sitter-lua`        | current integration-tree symbols for the matched file            | current-line Git evidence for pinned line ranges | revision-local hunk attribution through `tree-sitter-lua` when parsing succeeds        | public opt-in `tree-sitter-lua-relations` syntax evidence        | no package, require, runtime module resolution, metatables, dynamic table keys, dependency graphs, runtime execution, scoring, or ownership claims                   |
| Rust                      | `.rs`                                  | `tree-sitter-rust`       | current integration-tree symbols for the matched file            | current-line Git evidence for pinned line ranges | revision-local hunk attribution through `tree-sitter-rust` when parsing succeeds       | public opt-in `tree-sitter-rust-relations` syntax evidence       | no Cargo, crates, module resolution, macro expansion output, cfg feature selection, type checking, dependency graphs, call-graph truth, scoring, or ownership claims |
| TypeScript                | `.ts`, `.mts`, `.cts`                  | `tree-sitter-typescript` | current integration-tree symbols for the matched file            | current-line Git evidence for pinned line ranges | revision-local hunk attribution through `tree-sitter-typescript` when parsing succeeds | public opt-in `tree-sitter-typescript-relations` syntax evidence | no packages, workspaces, tsconfig, module resolution, type checking, dependency graphs, cache, call-graph truth, scoring, or ownership claims                        |
| TSX                       | `.tsx`                                 | `tree-sitter-tsx`        | current integration-tree symbols for the matched file            | current-line Git evidence for pinned line ranges | revision-local hunk attribution through `tree-sitter-tsx` when parsing succeeds        | public opt-in `tree-sitter-tsx-relations` syntax evidence        | no React, DOM, packages, type analysis, dependency graphs, cache, call-graph truth, scoring, or ownership claims                                                     |
| Unsupported current files | all other paths                        | unsupported fallback     | provider reports `unsupported` and keeps inspected file evidence | no current-line evidence                       | file-level fallback only when retained by historical attribution                       | unsupported                                                      | no parser diagnostics, source snippets, parsed symbols, relationship support, or scoring claims                                                                      |

Rust support is syntax-only for the inspected `.rs` file. It does not evaluate
Cargo metadata, crates, module resolution, macro expansion output, cfg or
feature selection, type checking, dependency graphs, or semantic Rust meaning.

### Add current-line history

Use `--symbol-line-history` when you also want current-line Git evidence for
symbol line ranges derived from the blob at the integration pin:

```sh
./zig-out/bin/git-hotspots --repo . --symbols --symbol-line-history --format markdown
./zig-out/bin/git-hotspots --repo . --inspect src/main.zig --symbols --symbol-line-history --format markdown
```

Git blame runs at the explicit integration commit on the same blob used for
symbol ranges. It describes last touch for those lines, not true symbol
history, historical identity tracking, or semantic ownership. It is not limited
by `--since`. Shallow or partial history can caveat the evidence; absent,
unavailable, unsupported, non-regular or oversized inputs do not produce
symbol ranges for this step.

### Attribute historical hunks

Use `--historical-symbols` when you want bounded true historical hunk
attribution for retained ranked-file candidates:

```sh
./zig-out/bin/git-hotspots --repo . --symbols --historical-symbols --format markdown
./zig-out/bin/git-hotspots --repo . --inspect src/main.zig --symbols --historical-symbols --format json
```

Historical symbol evidence uses regular pre- and post-image blobs from a
bounded first-parent window of the selected history (`--since` applies). It
reports revision-local symbols when the provider can parse those blobs, and
file-level fallbacks when it cannot. It is not
semantic symbol lineage, reference/use analysis, ownership, bug prediction,
scoring replacement, or a ranking input.

Historical-symbol row quick reference:

1. Start from the parent file hotspot row, such as `src/example.zig`, to decide
   why the file deserves inspection.
2. Read `Historical symbols` rows as revision-local hunk attribution. A row
   with `provider_state: ok`, a symbol name, and revision lines means the
   historical blob parsed and the changed hunk intersected that revision-local
   symbol.
3. Read `Name: file fallback`, `Provider state: skipped`, `failed`, or
   `unsupported`, and `Fallbacks` together. In the checked-in fixture,
   `src/example.zig` has one file-level fallback row with `Fallbacks: 4`, so
   one visible fallback row carries four unmatched changed hunks.
4. Keep aggregate bounds attached to the summary. The fixture reports
   `Aggregate record bound: 128` and `Aggregate record bound exceeded: false`,
   while `docs/historical-aggregate-bound-seam-proof.md` records synthetic
   exceeded-bound proof. The checked-in fixture proves non-exceeded realism; it
   does not pretend to be a repository-wide complete symbol ledger.
5. Do not use fallback rows to guess the nearest symbol. The fallback is the
   evidence boundary: the hunk stayed file-level because the provider could not
   attribute it safely.

Historical-symbol caveat glossary:

- Revision-local attribution: the provider parsed the file content from the
  historical Git blob that contributed the changed hunk. It is evidence about
  that revision, not proof that a current symbol is the same entity.
- File-level fallback: the changed hunk stayed attached to the retained file
  because the provider could not safely map it to a revision-local symbol.
  Fallback rows are intentional evidence, not missing hotspot analysis.
- Fallback hunk pressure: a fallback row may aggregate one or many changed
  hunks. Read fallback row counts and fallback hunk counts separately: a small
  number of fallback rows can still represent substantial unattributed hunk
  pressure. In a mixed parsed revision, symbol-attributed hunks do not inflate
  fallback pressure; only the unmatched hunks remain on the fallback row.
- Unattributed hunk fallback: the hunk was retained without nearest-symbol
  guessing. This avoids inventing a symbol owner for blank lines, comments,
  unsupported syntax, or root-commit evidence.
- Provider state: `ok`, `unsupported`, `skipped`, `failed`, and similar states
  explain whether the historical blob was parsed. They are not code-quality or
  maintainer signals.
- Aggregate record bound: historical attribution keeps a deterministic record
  cap. If a bound is reached, the report must say so instead of implying full
  complete repository-wide symbol tracking.

Historical provider-state guide:

| State | Fixture coverage | What it means | How to interpret it |
| --- | --- | --- | --- |
| `ok` | covered | The provider parsed the historical blob and attributed retained hunks to revision-local symbols. | Treat as bounded evidence about that revision, not proof of semantic lineage. |
| `unsupported` | covered | The retained file has no admitted historical symbol provider. | Treat as honest file-level fallback, not as missing analysis or code quality. |
| `skipped` | covered | The hunk could not be safely attributed, such as root-commit or unattributed evidence. | Treat as a deliberate no-guess fallback that preserves changed-hunk evidence. |
| `failed` | covered | A supported provider tried to parse the historical blob and failed deterministically. | Treat as parser failure evidence with file-level fallback, not as a runtime crash. |
| `timed_out` | uncovered | No deterministic historical timeout fixture exists yet. | Treat as an explicit fixture gap, not a state proven impossible. |
| `unavailable` | uncovered | No stable historical unavailable-provider fixture exists yet. | Treat as an explicit fixture gap; normal missing-provider cases currently resolve to other safe states. |

The historical-symbol fixture realism matrix in
`docs/historical-symbol-fixture-realism-matrix.md` records what the checked-in
historical golden covers: parsed Zig rows, unsupported-file fallback,
unattributed/root-commit fallback, failed parser fallback, display omission,
provider states, and aggregate-bound status. The provider-state gap audit in
`docs/historical-provider-state-fixture-gap-audit.md` records why `timed_out`
and `unavailable` are explicit uncovered fixture states rather than states
proven impossible.

When reviewing historical-symbol precision, do not collapse fallback evidence
into one rate. Fallback row count tells you how many aggregate rows used a
file-level fallback; fallback hunk pressure tells you how much changed-hunk
evidence those rows carry. Mixed parsed revisions keep direct symbol
intersections as symbol evidence and count only unmatched hunks as fallback
pressure. Whole-file fallback still applies when the provider state is
unsupported, skipped, or failed for the relevant evidence. Both are
investigation prompts, not proof of semantic lineage or code quality.

### Explore local relationships

Use `--symbol-relationships` when you want bounded local relationship evidence
for retained ranked-file candidates:

```sh
./zig-out/bin/git-hotspots --repo . --symbols --symbol-relationships --format markdown
./zig-out/bin/git-hotspots --repo . --inspect path/to/file.zig --symbols --symbol-relationships --format json
./zig-out/bin/git-hotspots --repo . --inspect path/to/file.go --symbols --symbol-relationships --format json
./zig-out/bin/git-hotspots --repo . --inspect path/to/file.py --symbols --symbol-relationships --format json
./zig-out/bin/git-hotspots --repo . --inspect path/to/file.js --symbols --symbol-relationships --format json
./zig-out/bin/git-hotspots --repo . --inspect path/to/file.lua --symbols --symbol-relationships --format json
./zig-out/bin/git-hotspots --repo . --inspect path/to/file.rs --symbols --symbol-relationships --format json
./zig-out/bin/git-hotspots --repo . --inspect path/to/file.ts --symbols --symbol-relationships --format json
./zig-out/bin/git-hotspots --repo . --inspect path/to/file.tsx --symbols --symbol-relationships --format json
```

Relationship evidence currently comes from local Zig, Go, Python, JavaScript,
Lua, Rust, TypeScript, and TSX Tree-sitter lanes. It reports source and target
endpoints, unresolved targets, provider identity, freshness, failure,
confidence, caveats, record bounds, and omitted counts. Human table and
Markdown output add a compact relationship evidence summary with non-zero
relation-kind counts, uncertainty counts for unresolved or unknown evidence,
`human_display_sample_omitted` for rows hidden only by the human display limit,
and `provider_partial_evidence_omitted` for provider-cap partial evidence;
record bound omissions remain separate. They also compact repeated row caveats
into stable `C1`-style references plus one caveat summary; JSON keeps per-record
caveat arrays. It is caveated investigation context only, not call-graph truth,
dependency proof, ownership, developer metrics, bug prediction, scoring
replacement, or a ranking input.

### Relationship caveats and provider boundaries

Use this section as the quick reference for reading relationship output safely:
first the shared terms, then the provider-lane table, then one concrete fixture
example.

Relationship row quick reference:

1. Start with `kind` and `evidence_basis` to understand the local syntax
   pattern that was observed.
2. Check `provider.name` and `provider.input` to confirm which local lane and
   project-relative file produced the evidence.
3. Read `target_unresolved`, `freshness`, `failure`, and `confidence` as
   uncertainty fields, not as quality or bug signals.
4. Keep row caveats with the record. They define the provider boundary and are
   part of the evidence.
5. Compare `source_endpoint`, `target_endpoint`, `kind`, and `evidence_basis`
   before treating duplicate-looking rows as redundant.

Relationship caveat glossary:

- Bounded syntax proof: the provider observed local syntax patterns in one
  file, within current caps and supported grammar coverage. This is useful
  evidence, but it is not package resolution, type checking, runtime execution,
  dependency truth, or a complete call graph.
- Unknown relation-like syntax: the provider found syntax that may matter near
  a relationship, but could not classify it honestly as a stronger relation
  kind such as `call`, `reference`, or `import_include`. Treat it as a prompt to
  inspect the local code, not as a failure or a hidden dependency.
- Unresolved endpoint: a record points at syntax whose local target could not
  be resolved inside the inspected file. The endpoint stays visible so the
  uncertainty is explicit instead of silently disappearing.
- External-string endpoint: an import, include, module, crate, package,
  `require`, or `@import`-style string is recorded as syntax evidence only. The
  tool does not prove where that string resolves on disk or in a build system.
- Human display omission: `human_display_sample_omitted` means table and
  Markdown output hid extra emitted rows to keep the human report compact. JSON
  still keeps the bounded record array.
- Provider-cap omission: `provider_partial_evidence_omitted` means the provider
  stopped collecting after a configured evidence cap. This is different from a
  human display limit because some provider candidates were not emitted.

Keep these caveats attached when copying relationship output into review notes
or agent prompts. They are the reason relationship evidence stays useful without
claiming dependency truth, call-graph truth, ownership, code quality, or bug
risk.

Provider caveat table:

| Lane | Main syntax evidence | Main caveats | Does not prove |
| --- | --- | --- | --- |
| Python | definitions, local references, calls, imports, unresolved names, ambiguous attributes | unresolved endpoints and ambiguous attribute syntax stay caveated | import resolution, runtime dispatch, type truth, dependency truth, or call-graph truth |
| JavaScript | definitions, local references, calls, imports/includes, unresolved identifiers, member/computed syntax | external import strings, unresolved endpoints, and member/computed syntax stay caveated | Node, package, workspace, bundler, local module, runtime, or dependency truth |
| Go | top-level declarations, imports, direct identifier calls, selector-like syntax, unresolved identifiers, unknown syntax | external import strings, unresolved endpoints, selector-like syntax, build tags, cgo, generated sources, and method-set limits stay caveated | package/module/vendor resolution, type/interface/method-set truth, build graph truth, or call-graph truth |
| Lua | module-level symbols, `require`-like imports, direct calls, table/member reference-like syntax, unresolved identifiers, unknown syntax | dynamic tables, metatables, callable syntax, module loader behaviour, and unresolved endpoints stay caveated | package.path resolution, runtime mutation, metatable truth, generated-source truth, or dependency truth |
| Rust | modules, structs/enums/functions, `mod`/`use`, direct calls, path/member syntax, unresolved identifiers, unknown syntax | Cargo/crate/module resolution, ambiguous paths, member syntax, and unresolved endpoints stay caveated | crate graph truth, trait/type resolution, macro expansion, file-system resolution, or call-graph truth |
| TypeScript | functions/classes/interfaces/types, imports, direct calls, unresolved identifiers, type-only and member syntax | type-only syntax, unresolved endpoints, imports, and member/computed syntax stay caveated | type checker truth, module resolution, JSX/runtime behaviour, dependency truth, or call-graph truth |
| TSX | components/functions/classes, imports, JSX/member syntax, unresolved identifiers, unknown syntax | JSX syntax, type-only syntax, unresolved endpoints, imports, and member/computed syntax stay caveated | React/runtime truth, type checker truth, module resolution, dependency truth, or call-graph truth |
| Zig | declarations, `@import` strings, direct calls, local references, unresolved identifiers, member/comptime-like syntax | package lookup, build graph meaning, namespace/type/method/comptime ambiguity, and unresolved endpoints stay caveated | build graph truth, package resolution, comptime execution, type/method truth, or call-graph truth |

The relationship fixture realism matrix in
`docs/relationship-fixture-realism-matrix.md` records which checked-in goldens
exercise these categories. The provider-specific caveat audit in
`docs/provider-specific-caveat-wording-audit.md` records why the current lane
wording is intentionally conservative.

Glossary example:

The checked-in Go relationship fixture has a row from
`file:src/example.go` to `symbol:src/example.go:Runner:type` with basis
`go top-level declaration containment`. That row is a bounded syntax proof: the
Go provider observed a top-level declaration relationship in one local file,
not a package, interface, method-set, dependency, call graph, ownership, or bug
risk fact. The same fixture summary includes
`human_display_sample_omitted=9`, which means table and Markdown hid nine
emitted rows for readability while JSON kept the bounded records.

For uncertainty, compare TypeScript-family rows that use `kind: "unknown"` or
`target_unresolved: true`. Those records keep uncertain local syntax visible
without fabricating a target. Provider-cap omissions are separate from both
examples: when `provider_partial_evidence_omitted` appears, it means the
provider stopped collecting some candidates at its cap rather than only hiding
already-emitted rows from the human table or Markdown sample.

### Drilling into relationship evidence

Use checked-in fixture output as a stable way to learn the relationship fields.
The Go fixture shows the same bounded evidence in table, Markdown, and JSON:

```text
Relationship evidence summary: emitted=15 kinds=contains:8,reference:2,call:1,import_include:1,unknown:2,unresolved:1 unknown=2 unresolved=1 unresolved_targets=3 human_display_sample_omitted=9
contains source_to_target source=file:src/example.go target=symbol:src/example.go:Runner:type provider=tree-sitter-go-relations basis=go top-level declaration containment
```

In Markdown, the corresponding row is a table entry with `Kind`, `Direction`,
`Source endpoint`, `Target endpoint`, `Provider`, `Provider input`,
`Freshness`, `Failure`, `Confidence`, `Evidence basis`, and caveat references.
In JSON, the same row is under `symbol_relationships.records[]`:

```json
{
  "kind": "contains",
  "direction": "source_to_target",
  "source_endpoint": "file:src/example.go",
  "target_endpoint": "symbol:src/example.go:Runner:type",
  "target_unresolved": false,
  "evidence_basis": "go top-level declaration containment",
  "provider": {
    "name": "tree-sitter-go-relations",
    "input": "commit:<commit-id>:blob:<blob-id>:path:src/example.go"
  },
  "freshness": "fresh",
  "failure": "ok",
  "confidence": "medium"
}
```

Read these fields together rather than treating one format as more truthful.
This row says the Go syntax provider saw a top-level containment relationship in
`src/example.go`; it does not prove package identity, dependencies, ownership,
runtime calls, quality, or bugs.

Omission fields describe why a human or provider view is incomplete. The Go
fixture's `human_display_sample_omitted=9` means table and Markdown hid nine
rows because of the human display limit; JSON still carries the bounded record
array. Provider-cap omissions are different: `provider_partial_evidence_omitted`
or bound-omitted counts mean the provider or record bound stopped some evidence
from being reported.

Unknown and unresolved records should stay caveated. For example, TSX fixture
rows may report `kind: "unknown"`, `target_unresolved: true`, low confidence,
and an evidence basis such as `typescript/tsx member, computed, or JSX syntax
not safely classified`. That is a prompt to inspect nearby syntax, not a local
target mapping. Duplicate-looking rows can also be meaningful when the relation
kind or evidence basis differs, so compare `kind`, `source_endpoint`,
`target_endpoint`, and `evidence_basis` before treating rows as redundant.

### Combining evidence layers

Use the layers together as a local investigation workflow:

Before adding provider evidence, run `--explain` when readers need the static
scoring contract. It describes why file-level Git-history evidence remains the
primary ranking basis; historical-symbol rows then add bounded revision-local
hunk attribution or explicit file-level fallback pressure, aggregate-bound
caveats say whether retained rows reached the deterministic cap, and
relationship rows remain separate bounded syntax evidence, not dependency or
call-graph truth.

1. Start with file hotspots to choose a small set of files that changed often,
   recently, with churn, or with repeated co-change evidence.
2. Add `--symbols` to see current integration-tree structure for supported files.
3. Add `--symbol-line-history` when the current symbol line ranges need local
   Git context at the integration pin.
4. Add `--historical-symbols` when changed hunks need revision-local symbol or
   file-level fallback attribution.
5. Add `--symbol-relationships` when bounded syntax relationships can suggest
   nearby code to inspect.

The layers are complementary evidence prompts. They keep repo-relative output
and local provenance, report unsupported provider states as normal caveats, and
do not change ranking, scoring, report schema, or file-level evidence. Treat
relationship rows as bounded syntax context, not dependency proof or a complete
call graph.

When pairing `--historical-symbols` with `--symbol-relationships`, keep the two
streams independent:

1. Choose a narrow repo-relative scope or one `--inspect PATH` target before
   adding provider evidence.
2. Enable symbols and historical attribution:
   `--symbols --historical-symbols`.
3. Read the historical-symbol rows as revision-local hunk attribution or
   file-level fallback evidence with visible caveats.
4. Rerun or extend the same scoped question with
   `--symbols --symbol-relationships`.
5. Read relationship rows as bounded current syntax context that can suggest
   nearby code to inspect.

Historical-symbol rows do not explain why churn happened, and relationship rows
do not prove what depended on or called the changed code. Unsupported provider
lanes are unavailable enrichment, not failed hotspot analysis. Keep the caveats
from both sections attached to any review note or agent prompt.

### Combined evidence FAQ

**Does this predict bugs?** No. Churn, historical-symbol attribution, and
relationship evidence are investigation prompts. They do not predict defects or
rank code quality.

**Does relationship evidence prove dependencies or calls?** No. Relationship
rows are bounded syntax evidence from local provider lanes. They do not prove a
package graph, runtime call graph, type-checker result, or module resolution.

**Does historical-symbol evidence prove semantic lineage?** No. Historical
rows describe revision-local hunk attribution or file-level fallback evidence.
They do not prove renames, moves, splits, merges, ownership, or that a current
symbol is the same semantic entity across history.

**Why are caveats part of the report?** Caveats are part of the evidence
contract. They explain unsupported lanes, provider states, display limits,
record caps, fallback rows, and unresolved endpoints so the tool does not imply
more certainty than local deterministic evidence supports.

**Which document owns provider capability claims?** The capability matrix in
this guide is the user-facing summary. `docs/developer-guide.md` records the
contributor rules for keeping capability claims validation-owned, while
`docs/provider-symbol-evidence-contract.md` and
`docs/symbol-relationship-architecture.md` describe lower-level contracts.

## Large repository recipes

For an exploratory recent run, bound history by revision and enable progress:

```sh
./zig-out/bin/git-hotspots --repo . --scope project --since HEAD~500 --progress --limit 20 --format markdown
```

For a source-focused pass, combine a literal prefix with a bounded range:

```sh
./zig-out/bin/git-hotspots --repo . --include-prefix src/ --since HEAD~1000 --limit 20 --format markdown
```

These views are not more correct than full history. Without `--since`, the tool
analyses the selected reachable local history; use `--scope all` to include
paths excluded by the project preset.

## Reading reports

Run `git-hotspots --explain` for the static scoring contract. The score adds
frequency (`change_count * 10`), churn (`min((additions + deletions) / 25,
40)`), recency (20 at the integration pin's timestamp, decaying by age in days to
0), and co-change (`min(cochange_total * 2, 20)`). Confidence is high for at
least three changes without history row caveats, medium for at least two, and
low otherwise. Caveats include shallow or partial history, binary or non-text
churn, large commits, rename lineage and scope-partial lineage. A separate
metadata caveat can identify absent, non-regular or unavailable paths at the
integration pin without affecting history confidence.

Reports include:

- run metadata and caveats;
- selected scope and effective prefixes;
- ranked file-level hotspot rows;
- frequency, churn, recency, co-change, size, confidence, and evidence fields;
- conservative Git-detected file rename lineage when both paths are in scope;
- optional current provider evidence for ranked files or one inspected file;
- optional historical hunk attribution for retained ranked-file candidates;
- optional relationship evidence for retained ranked-file candidates.

Confidence is a caveated evidence summary, not a correctness score. Co-change
means files changed in the same commits; it is not dependency analysis.

### JSON compatibility: current means pinned

Select the decoder by report kind and `schema_version`. File ranking and
inspect JSON moved from `"1"` to `"2"`. Module list and detail JSON still use
`"1"` with their existing structure and no worktree status field.

| File JSON field | Version `"1"` | Version `"2"` |
| --- | --- | --- |
| `analysis.history.dirty_worktree` | Boolean from a status check of the caller's worktree | Always `null`: status not checked, not clean |
| `results[].current_size` | Caller worktree size in bytes or `null` | Pinned regular blob size in bytes, or `null` if absent, non-regular or unavailable; see row caveats |
| `definition_at.commit_id` and `definition_at.blob_id` | Not present | When `definition_at` is requested, a commit ID string and a blob ID string or `null` if no regular blob was selected |

`definition_at.snapshot_sha256` remains a string or `null`, but now describes
pinned bytes rather than the caller's worktree snapshot. The command does not
read status to provide a version `"1"` fallback. Like module v1 path names,
file v2 names are UTF-8 strings when possible, otherwise arrays of byte values
(0-255), for example `[97, 255, 46, 112, 121]`. Decode both forms for paths,
aliases, co-changes, scope prefixes, and provider identities or endpoints
containing such bytes. Do not substitute replacement characters or discard
these fields.

Current symbol and relation provider identity uses
`commit:<commit-id>:blob:<blob-id>:path:<repo-relative-path>` for regular
entries. If none was selected it omits the `blob` component. Availability and
parse success are indicated by provider state, not by the presence of an ID.
Historical symbols keep their revision-local attribution. The existing
`current-line-range-at-head` basis means the reported integration `head`, and
the legacy `uncommitted_or_unblamable_line_count` field now counts only
unblamable lines. No uncommitted lines are inputs.

## Privacy and local-first caveats

Runtime behaviour stays local-first by default. The CLI reads local Git
history without Git transport, uploads, remote contact, telemetry or runtime
AI judgement. Older Git may start a lazy-fetch child for a missing object, but
transport is denied and no object is retrieved.

An investigation creates one owner-private temporary Git metadata directory
under `TMPDIR` (default `/tmp`) outside all registered worktrees and Git
metadata. Use a temporary directory with trusted ancestry; the safety check on
the canonical parent is not protection against concurrent path replacement.
It contains two small files, a detached placeholder `HEAD` and a pointer to the
shared Git directory. It does not copy configuration, objects, source or
reports. It is not a registered worktree or a cache. The tool removes its files
on success or ordinary failure; a crash or filesystem failure can leave the
private directory behind. If safe temporary storage is unavailable, analysis
fails instead of using the checkout's Git config. Standalone help, version and
explain do not create temporary metadata.

Public reports use repo-relative paths. They avoid author identities, raw
private report dumps, remotes, source snippets from provider failures, and
absolute local paths. Shallow or partial history is reported as a caveat because
the tool does not silently fetch more history.

## Troubleshooting

- `error: --symbol-line-history requires --symbols`: add `--symbols` before
  requesting current-line Git evidence.
- `error: --historical-symbols requires --symbols`: add `--symbols` before
  requesting historical hunk attribution.
- `error: --symbol-relationships requires --symbols`: add `--symbols` before
  requesting relationship evidence.
- `error: --format accepts one value`: use `--format table`, `--format json`,
  or `--format markdown`.
- Invalid CLI combinations exit 2 with concise diagnostics on stderr. Help and
  `-h` are standalone, repository-independent option references.
- Missing values such as `--repo`, `--limit`, `--since`, `--include-prefix`,
  `--exclude-prefix`, or `--inspect` produce flag-specific diagnostics with a
  valid command shape. Run `git-hotspots --help` for the full option reference.
- When running through `zig build run --`, the application diagnostic is emitted
  before any Zig build wrapper failure text for invalid CLI usage.
- `error: --repo must point to a local non-bare Git worktree`: choose a local
  worktree, not a bare repository or non-Git directory.
- No local `main` or `master`, or both exist: create a local integration
  branch with commits if needed, then set `git-hotspots.integrationBranch`
  with `git config --local`.
- `error: --since must resolve to an ancestor`: choose a commit reachable from
  the integration pin in available history, or omit the lower bound.
- `error: --inspect target has no matching Git-history evidence in the selected
  scope`: check the exact repo-relative path and active scope filters.
- Empty reports usually mean the selected include or exclude prefixes removed
  all tracked evidence for the chosen history range.
- Provider caveats on unsupported files are expected; file-level evidence is
  preserved when the provider cannot add symbols.

## Related documents

- [Documentation index](README.md) for guides and evidence records.
- `README.md` for the project overview and release status.
- `man/git-hotspots.1` for a source-controlled manual page.
- `docs/developer-guide.md` for contributor-facing boundaries and validation.
- `CONTRIBUTING.md` for the expected pre-PR workflow.
