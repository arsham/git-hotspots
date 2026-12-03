# git-hotspots

`git-hotspots` helps maintainers find places to investigate before a refactor,
review or onboarding task. It turns local Git history into ranked file-level
evidence about change frequency, churn, recency and co-change.

A hotspot is a prompt to inspect, not a bug prediction, code-quality rating or
judgement of a developer. Reports explain their evidence and caveats; they can
also be shared with tools or coding agents without making an AI model the
runtime authority.

## Status

This is a source-buildable release. Long-term API and report-schema stability
is not guaranteed beyond what an accepted issue or feature explicitly covers.
The packaged binaries and local Linux dogfood tooling are unpublished. Build
from source to try it.

## Quickstart

You need Git with `--attr-source` support on `PATH`, Zig `0.17.1`, and a local
checkout of this repository.
From the checkout root:

```sh
zig build
./zig-out/bin/git-hotspots --repo . --limit 1 --format table
```

History comes from the sole local `main` or `master` branch, not the checked-out
branch. If neither or both exist, choose an existing local branch, for example
`git config --local git-hotspots.integrationBranch trunk`. Reports show the
branch and pinned commit. Committed scans ignore per-worktree Git config and
use private temporary Git metadata outside the repository. Project settings,
file sizes and current providers use the pinned tree, not caller files.

The example below is a table excerpt from this repository. The full report also
includes the integration pin, scope and caveats.

```text
rank  score   changes churn   confidence lineage path
1     689.7   61      4630    medium     no      tools/validate.sh
```

The default project scope excludes common build and workflow directories. Use
`--scope all` for the full local tracked-path evidence universe, and
`--explain` for the scoring contract. The [user guide](docs/user-guide.md)
covers scope, formats, [saved settings](docs/user-guide.md#saved-settings-and-offline-editor-support),
[saved modules](docs/user-guide.md#investigate-saved-modules), and further
workflows. Commit project settings and module mappings on the integration
branch; user settings remain local. Keep operator policy files outside the
checkouts. One directory link is supported if its entire route stays outside
registered worktrees and Git metadata.

File ranking and inspect JSON now use `schema_version: "2"`: the legacy
`dirty_worktree` boolean is `null` (not checked), and `current_size` is the
pinned regular blob size. Names that are not UTF-8 are lossless byte arrays.
Module list and detail JSON remain at version `"1"`.
See the [JSON migration notes](docs/user-guide.md#json-compatibility-current-means-pinned).

## What you can investigate

- Rank files using local history, with confidence, caveats, conservative
  Git-detected rename lineage and co-change evidence.
- Inspect one file or export table, JSON or Markdown reports for review or
  downstream tools.
- Add opt-in syntax evidence from the pinned tree with `--symbols`, current-line
  Git evidence with `--symbol-line-history`, revision-local hunk attribution with
  `--historical-symbols`, or bounded syntax relationships with
  `--symbol-relationships`. The latter three require `--symbols`.
- [Inspect a Python call](docs/user-guide.md#which-definition-does-this-python-call-refer-to)
  with `--inspect PATH --definition-at LINE:COLUMN`. Compare same-spelling syntax
  candidates with optional isolated local Pyright evidence (`--local-lsp`).

Symbol providers cover Zig, Go, Python, JavaScript, Lua, Rust, TypeScript and
TSX with lane-specific boundaries. Unsupported files retain file evidence;
historical attribution can fall back to file-level evidence. Provider evidence
is optional and does not change file ranking or prove dependencies, calls or
semantic lineage. See the [provider capability matrix](docs/user-guide.md#provider-capability-matrix)
for supported paths, evidence and limitations.

## Privacy and limitations

The CLI reads a local integration commit and its history without using Git
transport, uploading source, contacting remotes or emitting telemetry. A caller's
checkout only locates the repository; staged, unstaged and untracked files do
not affect the evidence. Reports use project-relative paths and flag incomplete
local history. History and provider evidence are bounded; read the caveats
before drawing conclusions. Co-change is not dependency proof.

## Documentation

- [User guide](docs/user-guide.md): setup, reports, options, provider caveats,
  large-repository recipes and troubleshooting.
- [Manual page](man/git-hotspots.1): command synopsis and reference.
- [Developer guide](docs/developer-guide.md): contribution boundaries and
  validation.
- [Documentation index](docs/README.md): further guides and evidence records.

Run `./zig-out/bin/git-hotspots --help` for options. Unpublished local Linux
packaging is described in the [user guide](docs/user-guide.md#local-linux-dogfood-package-path).

## Contributing

Issues and focused pull requests are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

Licensed under the Apache License, Version 2.0. See [LICENSE](LICENSE).
