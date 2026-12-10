# git-hotspots developer guide

This guide records the small repo-local boundaries contributors should preserve
while changing documentation, help text, validation, or implementation code.
Keep `README.md` and `CONTRIBUTING.md` concise entry points, and put deeper
usage or contributor detail here or in `docs/user-guide.md`. Long-term API and
report-schema stability is not guaranteed beyond what an accepted issue or
feature explicitly covers.

For other guides and evidence records, see the [documentation index](README.md).

For task-specific detail:

- [Find implementation owners](#repository-structure) before changing code.
- [Keep provider contracts aligned](#report-and-provider-boundaries) when
  changing evidence or language lanes.
- [Choose validation commands](#validation-ladder) before hand-off. The
  [historical-symbol docs command index](historical-symbol-docs-validation-command-discoverability.md)
  points to specialised documentation guards.
- Consult the [historical fixture realism matrix](historical-symbol-fixture-realism-matrix.md)
  or [relationship fixture realism matrix](relationship-fixture-realism-matrix.md)
  for proof coverage, rather than treating the public summaries as proof.

## Repository structure

- `src/cli.zig` owns argument parsing, user-facing validation errors, and the
  terminal `--help` text.
- `src/app.zig` owns orchestration from parsed config to analysis, optional
  provider enrichment, and report rendering. `src/settings.zig` resolves and
  validates saved settings; `src/settings_facts.zig` owns v1 setting facts.
  `tools/check-settings-facts.py` checks those facts against schemas, help and
  the manual. Settings integration compares schema path constraints with
  executable validation on accepted and rejected values.
- `src/git_investigation.zig` selects the branch, resolves immutable history
  bounds, and prepares the local-only Git environment. `src/git_metadata_context.zig`
  provides an unregistered bare metadata view for committed Git commands.
  `src/repo_context.zig` binds discovery and live inputs to the caller. `src/git.zig` is the
  local file-history analysis facade.
- `src/modules.zig` owns `--modules` and `--module NAME`: settings validation,
  historical-path tallies, inspect-link checks and both module report formats.
  It shares the bounded Git streaming transport in `src/git_log.zig`, not the
  ordinary file rank or its rename-text parser for module counting.
- `src/git_history.zig`, `src/git_log.zig`, `src/git_path.zig`, and related
  modules own deterministic Git-history collection and path handling.
- `src/pinned_tree.zig` owns request-wide tree metadata and bounded, verified
  regular-blob reads. `src/scoring.zig` owns ranking and confidence rules.
- `src/provider.zig` owns provider evidence contracts and current-only plus
  revision-local symbol semantics.
- `src/provider_selection.zig` chooses bounded symbol providers for retained
  ranked files or for one inspected path; it is not a runtime plugin framework.
- `src/historical_symbol_*.zig` owns bounded historical hunk attribution over
  retained ranked-file candidates.
- `src/relation_aggregation.zig` owns bounded opt-in relationship aggregation
  for retained ranked-file candidates.
- `src/tree_sitter_*.zig` modules own language-specific current-symbol and
  revision-local extraction. `src/definition_at.zig` owns the selected Python
  call snapshot, comparison and embedded Pyright adapter launch. The Python
  grammar provider owns occurrence and syntax candidate extraction.
- `src/report*.zig` owns deterministic table, JSON, Markdown, and symbol report
  rendering.
- `tests/integration.sh` protects executable behaviour and public output
  contracts with fixtures.
- `tools/validate.sh` owns the broader local validation ladder and privacy-safe
  evidence summary.
- `tools/release-linux.sh` owns the native Linux dogfood release archive. It
  builds a release-mode binary and stages redistributable notices and offline
  settings schemas under ignored `dist/` output.
- `packaging/aur/git-hotspots-bin/` owns the unpublished local Arch dogfood
  package setup that consumes the generated release archive.
- `docs/user-guide.md` and `docs/developer-guide.md` may cover unpublished
  packaging workflows. `man/git-hotspots.1` is the installed CLI usage manual
  and must stay focused on command behaviour rather than dogfood packaging.

## Argument and help ownership

When changing CLI wording or parser behaviour:

1. Update `src/cli.zig` first.
2. Keep `--help` and `-h` standalone, repository-independent, and
   high-precedence when other flags are present.
3. Preserve existing invalid-combination contracts unless the active feature
   explicitly changes them.
4. Keep diagnostics concise and actionable: name the failed flag, avoid dumping
   full help for one error, and include a valid command shape when it is
   deterministic.
5. Update `tests/integration.sh` and `tools/validate.sh` greps for new required
   help anchors and CLI misuse matrix rows covering symbol dependencies,
   missing values, invalid enum values, unknown flags, standalone combinations,
   help precedence, and order-sensitive variants.
6. Align `README.md`, `docs/user-guide.md`, and `man/git-hotspots.1` when public
   option wording changes.

Do not add flags, subcommands, shell completions, interactive help, install
hooks, or packaging work as part of a docs/help-only change.

## Report and provider boundaries

One investigation carries the selected local branch, full object ID and optional
full-ID range through timestamps, file and module history, module inspect-link
replay and batch recovery. Never resolve the integration ref again within a
run. Shared selection reads only the repository's common `config` file without
following includes. Discovery and rechecks clear caller Git repository
redirects; injected command-line Git config is not used for discovery.
`--since` accepts local tags, unambiguous object IDs and
integration aliases, not other local heads. Its lower bound must be a provable
ancestor. A private temporary directory supplies a detached placeholder `HEAD`
and `commondir` for all committed Git commands. Git reads the real shared
objects, refs, shallow boundary and repository-wide config without loading any
checkout's `config.worktree` or `includeIf.onbranch`. Committed producers run
from the shared Git directory, not from any checkout, so relative Git options
are resolved from the same directory. `src/repo_policy.zig` bounds the Git
worktree registry and checks canonical paths. Effective Git config origins,
`diff.orderFile`, and shared attributes cannot point into a registered
checkout, except for legitimate shared Git metadata. Worktrees inside Git
metadata are rejected so this exception cannot cover a checkout. User settings
must be outside all those roots, including Git metadata. For effective policy
files, the verifier checks each path component. It permits one external
symbolic link to a directory and checks its target component by component,
including parent-directory steps, then checks the remaining path. The entire
route must stay outside protected roots and cannot use the metadata exception.
A final canonical location alone would miss a traversal into and out of a
checkout. When Git cannot identify the primary checkout of a separately
located Git directory from a linked caller,
the command declines. This policy assumes stable paths and trusted local Git
and operator configuration, not defence against a concurrent same-UID actor.

Committed diffs use the integration tree for `.gitattributes`, not the caller's
files or index. System and user attribute files are disabled for these diffs;
repository-shared `info/attributes` can still apply. Replace refs and grafts
do not alter the committed walk. Git transport is denied even if an older Git
starts a prohibited lazy-fetch child. The temporary metadata parent and its
ancestors must be trusted; a crash can leave private files to remove locally.
One bounded tree index supplies project settings, mappings and metadata for
file rows, and selects regular blob inputs for current providers. An absent
entry, an unavailable object and a non-regular entry are not interchangeable.
A failed or over-bound enumeration emits no partial report (50 MiB of tree
metadata and 200,000 entries maximum). User settings, environment and CLI
remain operator controls. See the [JSON compatibility notes](user-guide.md#json-compatibility-current-means-pinned)
for the migration of status, size and provenance fields. File ranking and
inspect now emit schema `"2"` because the v1 status boolean became `null`.
`definition_at` also adds a string `commit_id` and nullable string `blob_id`.
Module list and detail retain their v1 JSON structure. Both formats use
lossless byte arrays for non-UTF-8 Git names; v2 applies that encoding also to
aliases, co-changes and path-bearing provider fields. Tests must dispatch by
report kind and version rather than applying the v1 file decoder to v2.

File-level local Git-history evidence is the product truth. Provider output is
optional current-file enrichment for ranked files with `--symbols`, optional
current-line evidence with `--symbol-line-history`, optional historical hunk
attribution with `--historical-symbols`, or optional relationship evidence with
`--symbol-relationships`. `--definition-at LINE:COLUMN` adds a separate
snapshot-based observation for one inspected Python direct call, with
`--local-lsp` enabling one same-document comparison. Provider output must not
change score, rank, confidence, co-change evidence, Git rename lineage, scope,
or inclusion and exclusion decisions.

History and provider routes must stay bounded and deterministic on large
repositories. File-level Git log parsing enforces internal commit and changed
file-row bounds, `--limit` bounds displayed file candidates, historical symbol
attribution bounds candidate files, commits, changed files, hunks, blobs, and
aggregate records, and relationship aggregation bounds retained candidates and
records. Human table and Markdown output should keep display sampling wording
separate from provider partial-evidence wording so display limits are not read
as missing provider evidence. When a bound truncates evidence, reports should
emit a caveat instead of silently implying complete evidence.

Provider changes should expose source, freshness, confidence, failure state, and
caveats. They should not emit parser diagnostics, source snippets, author
identities, remotes, absolute local paths, package graphs, semantic moves, true
symbol history, ownership claims, or repo-wide scans unless a later feature
explicitly shapes that scope.

Provider capability claims are validation-owned. When adding or changing a
language lane, update the public matrix and fixture checks in the same change.
The current public matrix is:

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

Public docs should present file, current-symbol, current-line, historical-symbol,
and relationship evidence as complementary local investigation prompts. A safe
workflow is: file hotspots choose candidates, current symbols describe the
pinned shape, explicit Git blame adds context for those same ranges, historical
symbols attribute changed hunks with revision-local fallback, and relationships
suggest bounded syntax-adjacent code to inspect. Do not describe any provider
layer as changing ranking, replacing file evidence, proving dependencies or
calls, identifying ownership, or judging code quality.

Capability documentation has one direction of travel:

- `README.md` gives the visitor-facing summary and links to the guide.
- `docs/user-guide.md` owns the detailed provider capability matrix and
  summary, historical-symbol caveat glossary, relationship caveat glossary,
  provider caveat table, and combined evidence workflow. The matrix retains the
  per-lane paths, provider evidence and boundaries checked against `--explain`.
- `man/git-hotspots.1` mirrors command-facing behaviour and must stay concise.
- `docs/provider-symbol-evidence-contract.md`,
  `docs/historical-symbol-attribution-architecture.md`, and
  `docs/symbol-relationship-architecture.md` own deeper provider contracts.
- `docs/historical-symbol-fixture-realism-matrix.md` and
  `docs/relationship-fixture-realism-matrix.md` own fixture coverage metadata.

When those documents disagree, prefer the executable fixtures and validation
checks, then update the user-facing summary. Do not add a second competing
capability matrix.

## Python definition proof

`tests/python-definition.py` exercises the CLI on a temporary synthetic Git
history and uses a fake peer at the embedded adapter's stdio protocol boundary.
The product has no command override or test transport. Normal validation does
not require or start Pyright. To require the real isolated proof as well:

```sh
zig build
python3 tests/python-definition.py zig-out/bin/git-hotspots --require-pyright
python3 tests/pinned-investigation.py zig-out/bin/git-hotspots --require-pyright
```

The required proof sends only synthetic Python. It checks different shadowed
bindings in one pinned document, Unicode offsets, disagreement with the syntax
candidate list, an unbound call, provider absence, and report parity in the
presence of unrelated caller bytes. The pinned investigation proof requires a
resolved response with matching ranges and blob digest from integration,
topic, detached and subdirectory callers. Its default validation is syntax-only. Test-only mount namespaces
also exercise the actual CLI supervisor with a TERM-ignoring adapter and
worker on a deadline and on oversized adapter output, and with the parent
exiting during discovery. A separate Bubblewrap probe verifies that launcher
exit terminates a server and its worker. No real checkout source is sent in
these checks.

The optional adapter resolves fixed `/usr/bin/python3` to an installed
interpreter outside every registered worktree and the repository's Git
metadata before launching isolated mode with an
empty environment and neutral working directory. The server requires an
installed `/usr/bin/bwrap`, `/usr/bin/node`, and a compatible glibc Node
runtime (x86_64 or AArch64). It recognises the `pyright` npm package in
`/usr/lib/node_modules` or `/usr/local/lib/node_modules`, or under the calling
local account's `.cache/nvim/mason/packages/pyright/node_modules`. These are
trusted, stable installations, not project dependencies or user-selected
commands. Resolved runtime files and package mount roots must not overlap any
of those worktrees or metadata directories. Unrecognised layouts, including
a runtime requiring other system data, can fail closed.

The adapter launches Bubblewrap with separate network, IPC, process and mount
namespaces, a private home and temp directory, no inherited env, and only
read-only Node, ELF dependencies, and Pyright code/data mounts. It does not
mount the host root, home, checkout, socket directories or Python environment.
The synthetic LSP file URI names `/work/input.py`, with no file on disk.
There is no workspace, indexing configuration, or external-location output.
Protocol limits are 64 KiB per inbound message and 256 KiB total inbound
traffic; the exchange has a four-second adapter deadline and an outer
six-second guard. On cleanup the CLI hard-kills and reaps its owned process
group, including adopted children in that group. Linux parent-death signals
stop the adapter and discovery process if their parents disappear; if the CLI
is already gone, Linux reparents orphans for reaping. Bubblewrap ties the server
and its private PID namespace to the launcher's lifetime. Neither a shell nor
an unsandboxed fallback is used.

These controls limit source exposure, protocol sizes and ordinary elapsed
time. They do not impose host-wide process or memory quotas, defend against a
hostile or concurrently changing trusted install, or guarantee a hard
real-time deadline. A task stuck in uninterruptible kernel I/O can delay
termination and reaping.

## Validation ladder

Enable the repository hooks in local checkouts before feature work:

```sh
git config core.hooksPath .githooks
```

The commit hook runs `git diff --cached --check` and `zig build pre-commit`.
The push hook runs `zig build validate-all` once for non-delete pushes, so
provider proof coverage stays enforced before publication without slowing every
commit.

Use the narrowest useful gate while iterating, then run the broader gate before
hand-off:

```sh
zig fmt --check build.zig src tests
zig build pre-commit
zig build test
python3 tools/check-settings-facts.py
zig build validate
```

To run just the saved-module Git oracle and drill-down checks after a build:

```sh
scratch=$(mktemp -d)
python3 tests/module-investigation.py zig-out/bin/git-hotspots "$scratch"
```

The test commits the saved mapping to its integration branch, checks line
deltas with Git, compares table and JSON evidence, drills via returned
identifiers and covers a shallow clone. The validation smoke uses a disposable
local clone of this repository's committed history. Set `MODULE_BASELINE_EXE`
to compare the fixture's ordinary file JSON with an older executable; the
comparison allows the added `integration_branch`. For a file v1 baseline,
it checks `dirty_worktree: false` against the clean fixture before comparing
shared evidence with file v2, whose status is `null`.

`tests/pinned-paths.py` compares ordinary and module-link reports against native
Git rename and blob evidence in SHA-1 and SHA-256 fixtures.
`tests/pinned-investigation.py` verifies matching file, module and provider
evidence from integration, dirty topic, detached and subdirectory callers. It
compares provenance, counts and last-touch commits to native Git and checks a
ref advance,
missing objects, non-regular inputs and settings bounds.
To provide a separate fixture for a help-only investigation, run
`sh tests/fixtures/module-repo.sh PATH` with a new destination directory.

### Uncached history baseline

`tools/history-baseline.py` measures the full project-scope history report with
its displayed ranking bounded to ten files, followed by `--inspect` of the first
returned file. Both use JSON, progress and new processes, without optional
providers or an application cache. The tool requires a clean, complete checkout
of the full pin, checks it before and after each sample, and verifies that the
reported integration pin matches. It compares SHA-256 digests of
complete output bytes within each series; a private oracle checks across series.
The oracle contains a commit ID and output digests: keep it in private scratch,
never publish it. A changed input or report fails the comparison. Do not use
`--since` as a substitute for a pin.

Use an isolated ReleaseFast build, trusted local Git and clean disposable clones,
not a live source worktree. Inputs must not configure Git clean or process
filters, including through config includes, and must not contain submodules in
the pinned tree or index. The preflight rejects these before checking status;
it is not a general sandbox for untrusted repositories or concurrent changes.
The following is an optional small public fixture exercise, not a large-history
performance proxy:

```sh
zig build -Doptimize=ReleaseFast
scratch=$(mktemp -d)
sh tests/fixtures/module-repo.sh "$scratch/repo"
pin=fe5e9425995cad3566ed7fff9d93a29dae9bee33
python3 tools/history-baseline.py --exe zig-out/bin/git-hotspots \
  --repo "$scratch/repo" --pin "$pin" --write-oracle "$scratch/oracle.json"
python3 tools/history-baseline.py --exe zig-out/bin/git-hotspots \
  --repo "$scratch/repo" --pin "$pin" --check-oracle "$scratch/oracle.json"
python3 tests/history-baseline.py zig-out/bin/git-hotspots
```

For real histories, clone locally with hooks disabled and no hardlinks, pin a
full commit in each disposable clone, and choose a local integration branch
at that pin in each clone. Ensure neither clone is shallow, partial, dirty or
configured with project settings. Use the same executable,
settings, scope and output mode for comparisons. Disable lazy fetching and
network protocols; do not run tools in the source repositories. Keep clone
paths, private pins, oracles and raw output out of retained evidence. The
harness uses an empty home and global Git configuration, disables Git hooks,
replace objects, optional locks and lazy fetch, and permits only local Git
transport. Run a series for each input with `--write-oracle`, then compare a
future series on the same pinned clones using `--check-oracle`. It does not
flush OS caches. Use the machine lock for builds and the entire timed series
when sharing a machine with another benchmark; do not nest lock acquisition.

Each series reports its first observation separately from seven or more
subsequent new-process samples, with median and range. The inspection follows
all report samples, so its first observation is already OS-warmed. External
wall includes process startup and pipe collection. Linux `wait4` peak RSS is
the maximum of the process and its descendants, not their simultaneous total;
it does not measure the entire machine. Progress phases are internal timings;
`outside_phases_ms` is wall minus their sum and includes startup, rendering,
other uninstrumented work and measurement overhead. Phase medians need not sum
to the wall median. First observation is not a claim of cold or flushed cache.

#### Local baseline observation

On one local machine, ReleaseFast at `26cc0c4` scanned a clean public clone
(335 commits) and a private complete-history clone (3,250 commits). Both ran
full project-scope history, with ten displayed file rows and no time bound.
The public clone had already had an exploratory report; clone preparation and
input checks also warmed the OS cache. No flushed-cache claim is possible.
Report preceded inspection for each input. Seven subsequent samples gave:

| Input and workload | First wall ms | Subsequent wall median (range) ms | Peak RSS median (range) KiB | Git read/parse median ms | Other phases median ms | Outside phases median ms |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Public report | 324.8 | 306.2 (300.1-308.7) | 75,316 (74,052-77,304) | 205 | 83 check, 12 score | 6.1 |
| Public inspect | 291.4 | 308.0 (295.7-315.0) | 75,272 (73,900-78,152) | 207 | 82 check, 12 score | 6.0 |
| Larger report | 1,261.2 | 1,259.1 (1,191.8-1,283.8) | 141,884 (141,472-142,360) | 1,070 | 37 check, 128 score | 15.8 |
| Larger inspect | 1,259.5 | 1,248.9 (1,185.9-1,272.8) | 142,064 (141,384-142,288) | 1,069 | 39 check, 128 score | 15.3 |

The larger input's observed wall ranges span about 92 ms and 87 ms respectively;
Git read/parse dominates the measured phases. A second, already warmed series,
which also rejected partial-clone configuration and checked the private oracle,
had report medians of 306.6 and 1,316.9 ms, and inspection medians of 315.9
and 1,250.7 ms, for the public and larger inputs respectively. Its larger-input
report range was 1,230.4-1,368.7 ms; inspection was 1,167.2-1,287.0 ms. The
spread includes machine and OS effects that these measurements do not isolate.
These sequential samples do not establish a confidence interval, a portable
budget, or a meaningful improvement threshold. Fix the threshold, workload and
regression guard before measuring or selecting any optimisation. Repeat evidence
checks against the private oracle.

#### Bounded uncached inspection

Large ordinary `--inspect` requests can use an ordered batch producer on Linux.
Git enumerates the pinned walk and produces the same NUL-delimited numstat
frames in 256-commit batches. Serial and batched parsing preserve literal
arrow names, raw bytes and separate old/new rename endpoints. Up to four workers run at once, limited by CPU affinity and
visible cgroup v2 quota. A batch is limited to 512 KiB and the whole tentative
stream to 4 MiB. Discovery and rechecking each have a 600 ms budget inside the
attempt's eight-second deadline. Eligibility checks the committed Git
configuration and repository graph, without probing the caller's branch,
status, index or attributes. Batch and serial use the same pinned attribute
source. Nothing reaches the parser until all batches pass order, byte and
committed-context checks. A failed attempt discards its output and starts a
serial scan with the original pin and bounds, without fetching or resolving
the branch again.

This is limited to eligible ordinary inspections on Linux. File reports,
revision ranges, modules, optional providers, histories below 1,024 commits,
and repositories with unrecognised Git configuration or graph overrides stay
serial. There is no
cache or user setting, and users do not need to change their Git configuration.

```sh
zig build -Doptimize=ReleaseFast
python3 tests/inspect-batches.py zig-out/bin/git-hotspots --deadline
```

This local fixture exercises both producers, verifies table, Markdown and JSON
byte equality, and checks ref moves, failure, bounds and reaping without needing
private history. `tests/integration-branch.py` independently checks selection,
worktree views, attributes, range resolution, and moves between Git operations. To compare builds on the pinned real inputs, use the same public
version in ReleaseFast build artefacts so the report's tool version does not
mask evidence equality. Warm both executables, then alternate order within
matched pairs and reverse the starting order for the second series. Time
external fresh processes and verify complete JSON against the private oracle;
measure concurrent memory in a separate pass, not as a single child's peak.

On the same pinned inputs as above, two warmed, order-balanced series of eight
matched ReleaseFast pairs gave these external wall medians. Complete JSON
matched both input oracles in each sample.

| Workload | Series 1 serial to candidate (ms) | Series 2 serial to candidate (ms) |
| --- | ---: | ---: |
| Public report | 291.6 to 287.6 | 289.2 to 285.3 |
| Public inspect | 288.5 to 302.8 | 292.6 to 300.6 |
| Larger report | 1,188.4 to 1,196.2 | 1,199.5 to 1,195.5 |
| Larger inspect | 1,180.1 to 798.9 | 1,196.8 to 803.4 |

Larger inspection used about 34-37% more total CPU time to reduce elapsed time
by 32-33% on this machine. A separate pass sampled the sum of application and
worker RSS every 4 ms. The largest observed sum for larger inspection was
207,072 KiB serial and 212,784 KiB batched (about 2.8% higher). This sampled
sum includes shared pages and can miss short peaks. These are local warmed-OS
observations for one supported workload, not a portable performance promise.

### Validation details and close-out

Module counts use `git log --numstat -z` with explicit rename endpoints.
Merge commits appear in the history walk, but no per-parent merge diffs are
counted, matching the ordinary default evidence. A detail report uses Git raw
status to detect scope breaks or observed path reuse. It replays the existing
file resolver on the same pinned history using local Git only, and publishes
an inspect argument only where the raw lineage and the legacy row agree.
The module tally never consumes those legacy rows. Both passes enforce local
history bounds; the details disclose when the module scan was truncated.

Use `zig build validate-all` before publishing, pushing a validation-sensitive
change, or changing CI. It is intentionally heavier than `validate`: it runs the
full proof aggregate, including fixture determinism, docs/man anchors, provider
capability drift, relationship fixture realism, relationship caveat classes,
performance budgets, packaging dogfood, privacy checks, and real-repo smoke.

Docs-only changes usually start with `git diff --check` plus
`zig build validate`. If they touch `tools/validate.sh`, docs anchors, fixture
goldens, capability matrices, release notes, or provider caveats, keep the
validation update in the same commit as the docs update so the guard and the
surface stay reviewable together. For historical-symbol docs guard ownership,
use `docs/historical-symbol-docs-validation-command-discoverability.md` as the
command index.

Before close-out, run the full validation with a second privacy-safe smoke
target or an explicit privacy-safe skip reason:

```sh
zig build validate-all -Dcloseout=true -Dsmoke-repo=../other-repo -Dsmoke-label=other-repo
# or
zig build validate-all -Dcloseout=true -Dsmoke-skip-reason=NoSuitableSecondLocalRepo
```

`tools/validate.sh` also owns the deterministic fixture performance budget
harness. The budget rung records privacy-safe rows in the validation evidence
summary for these named lanes:

- `FILE_HOTSPOTS`: baseline Git-history hotspot analysis over the medium
  fixture.
- `CURRENT_SYMBOLS`: current integration-tree symbol enrichment over a fixed Python
  fixture file.
- `HISTORICAL_SYMBOLS`: revision-local historical symbol attribution over the
  Zig symbols fixture.
- `RELATIONSHIP_ENRICHMENT`: opt-in relationship enrichment over a fixed Python
  fixture file.

Each row should include only the lane name, phase, provider label, fixture scope,
bounded counts, elapsed milliseconds, and the active limit. Repeated fixture
runs must diff cleanly before the rung passes. Future provider features should
add a new row by reusing that pattern, not by printing raw reports, absolute
paths, remotes, commit messages, source snippets, or author identities. Budget
limits may be overridden locally with `BUDGET_<NAME>_MS` while investigating,
but committed defaults should remain broad enough to avoid machine-specific
flakes and narrow enough to catch obvious regressions.

Run shell syntax checks when shell files change:

```sh
for file in .githooks/* tools/*.sh tests/*.sh; do
  [ -f "$file" ] || continue
  sh -n "$file" || exit 1
done
```

When touching packaged dogfood delivery, run `./tools/package-arch.sh` in a
clean release checkout or disposable export with an explicit release version.
Inspect the resulting package metadata, extract it and exercise its binary;
check the archive as well. `./tools/release-linux.sh` builds only the archive.
Use an isolated prefix to verify binary and man page installation. If Arch
tooling is unavailable, record that explicitly. Do not require root or system package
installation for automated validation.

For x86_64 release packaging changes, test the extracted binary on a CPU other
than the build host's native target. With `qemu-x86_64` on `PATH`, run:

```sh
sh tests/archive-smoke.sh "$archive" "$version" --qemu-x86_64
```

Set `archive` to the built tarball path and `version` to its expected version
without the `v` prefix. This runs `--version` and `--help` both natively and
under the Nehalem CPU model (no AVX). A native pass alone is not evidence for
this gate. If QEMU is unavailable locally, require the PR's `archive-smoke`
job to pass before merging. See the [release runbook](release-workflow.md)
for sample build and tag verification commands.

Run `zig build validate-all` when touching provider lanes, vendored
Tree-sitter proof wiring, language query contracts, or proof aggregate logic.
For docs/help-only changes, `zig build validate` is the expected full local
validation gate.

## Documentation drift rules

Keep public docs accurate and source-controlled:

- Update `--help`, `README.md`, `docs/user-guide.md`, and `man/git-hotspots.1`
  together when user-facing option text changes.
- Keep `docs/developer-guide.md` aligned with module ownership and validation
  commands.
- Prefer project-relative paths or placeholders in examples.
- Do not paste raw private report output, absolute local paths, remotes, author
  identities, or commit messages into public docs.
- Keep examples local and deterministic; do not require network access or global
  documentation generators.
- Keep packaged dogfood wording local and unpublished until release publishing
  or package-manager availability is explicitly implemented.

`tools/validate.sh` should protect new docs and manual paths with presence,
anchor, prohibited-claim, and privacy checks.

## Public-claim guardrails

Public documentation and help text must frame hotspots as investigation prompts
from deterministic local Git-history evidence. Avoid claims that the tool:

- predicts bugs;
- measures objective code quality;
- scores technical debt as product truth;
- ranks developers or judges maintainers;
- measures productivity or ownership;
- uploads source, contacts remotes, or uses telemetry;
- relies on runtime model judgement for hotspot truth.

Also avoid commercial, hosted-service, pricing, sales, release automation, or
package-manager promises in this public repository unless a future feature
explicitly changes the public boundary.

Local dogfood archive and Arch package files may be documented as unpublished
validation tooling. Do not describe them as published binaries, public AUR
availability, signed releases, official checksums, hosted automation, or
multi-platform support until those behaviours exist.

## Local-first implementation guardrails

Runtime defaults must remain deterministic and local. Do not add network access,
remote enrichment, background upload, telemetry, cache requirements, package
publishing, release automation, global CLI dependencies, or provider runtime
requirements inside unrelated implementation work. Local release packaging must
not call remote APIs, upload files, fetch release metadata, create tags, or
require credentials by default. If a documentation claim needs behaviour that
does not exist, reshape the claim instead of implementing new runtime scope
inside docs work.
