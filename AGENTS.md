# Agent guidance

## Project boundaries

- Keep the public repository OSS/publicity-oriented.
- Do not add monetisation plans, pricing, hosted product strategy, or sales
  strategy to repo artefacts.
- Treat hotspots as investigation prompts, not accusations, bug predictions,
  code-quality scores, or developer-performance metrics.
- Runtime defaults should remain local-first: no network access, telemetry,
  background upload, or remote enrichment by default.
- Agent-ready exports may help users feed their own tools, but runtime product
  truth must remain deterministic evidence.

## Public documentation

- Keep `README.md` polished and visitor-facing.
- Keep internal planning/process detail out of the README.
- Prefer project-relative paths in examples and shareable output.
- Avoid claims that the tool predicts bugs, judges maintainers, or ranks
  developers.
- When changing CLI parsing, help, or diagnostic wording, update
  `tests/integration.sh`, `tools/validate.sh`, `README.md`,
  `docs/user-guide.md`, `docs/developer-guide.md`, and `man/git-hotspots.1`
  together.

## Release decisions

- Select the commit that completes the shipped changes. Later validation-only
  commits do not qualify just because they are at the branch tip.
- Include the changelog entry with the shipped change and use `Unreleased`
  until a version is agreed. Follow the [release runbook](docs/release-workflow.md#choosing-a-release-commit)
  for commit selection, approval and exact-tag validation.

## Local project memory

- In checkouts explicitly opted in to local project memory, use
  `project-memory` to read `.pi/memory/core.md` before substantive work unless
  its current contents are already in context. Other checkouts do not need
  memory storage.

## Working style

- For implementation features, include real-repository smoke validation once an
  executable exists; default to this repo plus one suitable sibling/local repo,
  and record privacy-safe evidence without committing absolute local paths or
  raw private report output.
- For future undertaking work, use Loom Plan, Shape and Deliver according to
  the authority granted. Do not infer an active undertaking or backlog.
- Before close-out, run `zig build validate-all -Dcloseout=true` with a
  privacy-safe second smoke repo or an explicit skip reason.
