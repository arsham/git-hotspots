# Release workflow operator runbook

This runbook describes the intended release gates, not permission to perform
release actions. Obtain explicit approval for the target commit and version,
and separately before creating a tag, pushing it, or publishing a release. Stop
if the commit, validation evidence, assets, or approval changes. Do not alter
another operator's dirty work to make a checkout clean. Release wording and
announcements are deferred for separate review and approval.

## Choosing a release commit

Compare the candidate with the previous release. Choose the commit that
completes the changes users will receive, such as a runtime fix, a CPU target
change, a corrected offline schema or man page, or a packaging fix that changes
what gets installed. If later commits only update tests, CI validation or
maintainer notes, validate the selected commit at its exact SHA. Leave the
existing release in place when there is no shipped change to release.

Include the changelog entry with the shipped change. If the version has been
agreed, use its heading in that commit or PR. Otherwise keep `Unreleased`.
A changelog-only edit at the branch tip is not grounds for a release tag.
The approval and exact-tag validation gates below apply to the selected SHA.

## Current automation and boundaries

The workspace's `.github/workflows/ci.yml` runs `zig build validate-all` on
pull requests and pushes to `master`, with full Git history and Zig 0.17.1. Its
PR-only archive smoke job builds from an isolated `git archive HEAD` export
using version `0.0.0-ci.1`; it does not upload a release asset.
`.github/workflows/release.yml` declares validation and archive upload on pushes
of `v*` tags, not publication. Both archive jobs install `qemu-user` and run
native and QEMU Nehalem CPU startup checks on the extracted binary. Nehalem
provides x86-64-v2 features for the runner's glibc but lacks AVX. The runner's
userspace must also run under Nehalem; both archive jobs use `ubuntu-24.04` for
this gate. This is a startup smoke test, not a complete CPU or glibc
compatibility guarantee. The x86_64 release build uses Zig 0.17.1's baseline
CPU, including when consumed by the Arch package script; aarch64 and normal
development builds are unchanged.
These local workflow definitions are not proof of a hosted CI run. Check that
they are committed and present on the intended remote, then inspect the actual
run before relying on its results.

A PR validation result concerns the PR checkout. An isolated sample archive is
only a packaging smoke test, not a release asset or evidence that a version tag
was validated. A version-tag release instead requires validation and an archive
built from the exact clean tagged commit, without a version override. For this
workflow only native Linux x86_64 is in scope, even though the local packaging
script also accepts aarch64. The intended CI output is a downloadable workflow
artifact, not an automatic GitHub Release or publication. If that artifact job
is not available, stop rather than describing a local archive as a CI artifact.

## Local close-out and sample

Use Zig 0.17.1. Before close-out, validate this repository and a suitable
privacy-safe second local repository. Replace the example path with an
operator-selected repository and use a non-identifying label:

```sh
zig build validate-all -Dcloseout=true -Dsmoke-repo=../other-repo -Dsmoke-label=other-repo
```

If no suitable second repository is available, record the reason and use the
explicit alternative `zig build validate-all -Dcloseout=true
-Dsmoke-skip-reason=NoSuitableSecondLocalRepo`. Record pass/fail and safe labels,
not private paths or raw private reports. This local close-out does not replace
validation of the eventual clean release commit.

For a sample archive, use an isolated clean checkout or disposable export on
native Linux x86_64, not the working checkout with unrelated edits. In that
isolation, set a valid sample version, for example:

```sh
GIT_HOTSPOTS_VERSION=0.0.0-sample.1 sh tools/release-linux.sh
```

Inspect the resulting `dist/git-hotspots-0.0.0-sample.1-linux-x86_64.tar.gz`
and its binary version, notices, man page and schemas. With `qemu-x86_64`
installed, exercise the same native and CPU-constrained checks as CI:

```sh
sh tests/archive-smoke.sh dist/git-hotspots-0.0.0-sample.1-linux-x86_64.tar.gz 0.0.0-sample.1 --qemu-x86_64
```

Keep the sample separate from release assets. The script writes its archive to
`dist/` and replaces an archive of the same name; do not run it where that would
overwrite needed work.

## Exact-tag validation and artifact

1. Identify the approved commit and canonical `v`-prefixed version tag. On native Linux
   x86_64, use an isolated checkout of that exact commit. Check `uname -s`,
   `uname -m`, `git status --porcelain --untracked-files=normal`, and
   `git rev-parse HEAD`. Resolve any tracked or untracked changes outside the
   release checkout, without deleting or modifying others' work.
2. Obtain explicit approval before creating the tag. After creation, verify
   `git rev-parse HEAD` equals `git rev-parse <tag>^{commit}` and inspect
   `git tag --points-at HEAD` for conflicting release versions. Obtain separate
   approval before pushing the tag; confirm the intended remote and target.
3. On the clean exact-tag checkout, unset `GIT_HOTSPOTS_VERSION` and run
   `zig build validate-all`, then `sh tools/release-linux.sh`. Verify the
   resolved version, archive name and binary version match the tag. The script
   checks cleanliness and tag versions, but also permits explicit versions, so
   the operator must enforce the no-override rule. Recheck the commit and clean
   status; if they differ, stop and repeat validation on the correct commit.
4. For the tag CI job, confirm its logs establish the same exact commit, clean
   checkout, native Linux x86_64, no version override, successful validation,
   build, native archive smoke test and Nehalem CPU startup check. In the
   successful run's GitHub Actions page,
   download the artifact named `git-hotspots-<version>-linux-x86_64`. Extract the
   downloaded artifact container to obtain its same-name `.tar.gz` file; use
   that exact archive for review and publication, without rebuilding it.
   Inspect its contents and binary version. Record the run, commit, tag, artifact
   name and SHA-256. A missing tag job or downloadable artifact is a blocker,
   not a publication invitation. CI must not publish the release.

## Notes, preview and separately approved draft publication

The installed `git-release 0.2.0` generates notes from local Git history. Check
`git-release --version` and `git-release --help`; use an explicit tag and the
reviewed downloaded archive path. Replace placeholders in these examples; use
`--prerelease` as well if appropriate. `--print` and `--dry-run` do not require
authentication or call the GitHub API. Supply `--repo` to `--print` only if
links are wanted; dry-run otherwise inspects the selected remote URL locally.

```sh
git-release --tag <tag> --repo <owner/repo> --artifact <archive> --print
git-release --tag <tag> --repo <owner/repo> --draft --artifact <archive> --dry-run
sha256sum <archive>
```

Review the generated notes, target, draft/prerelease flags, artifact basename,
archive digest and generated `SHA256SUMS` content against the independently
calculated digest. The tool generates `SHA256SUMS` when artifacts are supplied;
do not treat previewed checksums as signatures. Defer final release wording and
any announcement until separately approved.

Only after separate explicit publication approval, the tag is on the intended
remote, and notes and checksums are reviewed, an authorised operator may run:

```sh
git-release --tag <tag> --repo <owner/repo> --draft --artifact <archive> --publish
```

Publishing uses `GITHUB_TOKEN`, then `GH_TOKEN`; do not print or record tokens.
It creates a draft and uploads the artifact and generated `SHA256SUMS`. Draft
publication is still a remote release action, not a preview. Making a draft
public or announcing it requires separate approval.

If creation, upload, or finalisation fails, stop. The tool does not automatically
clean up partial releases. Inspect the remote release and assets, compare their
names and checksums with the approved plan, and determine what is missing before
seeking approval for recovery. Do not blindly retry creation or use
`--replace-assets`: replacement deletes matching assets and is destructive.
Use `--update-existing` only after inspection and appropriate approval; do not
assume it safely overwrites existing assets. Escalate conflicts or uncertain
remote state rather than deleting or replacing anything to force a retry.
