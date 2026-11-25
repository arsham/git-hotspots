# Packaging smoke evidence

This note records the privacy-safe local packaging evidence expected for the
current unpublished Linux dogfood path. Do not commit generated archives,
packages, absolute local paths, upload logs, or machine-specific raw output.

Expected validation sequence:

1. In a clean exact release checkout or disposable export with a valid explicit
   release version, run `./tools/package-arch.sh` on native Arch Linux. For an
   archive alone, run `./tools/release-linux.sh`.
2. Unpack the archive and the printed package into disposable directories. Check
   the binaries' `--version` and `--help`, package metadata, licence, notices
   and man page, and confirm version agreement.
3. Check upgrade order with `vercmp`, including the legacy alpha and final.
4. Install a build into an isolated prefix and check its binary and man page.
5. Record unavailable Arch tooling explicitly. Generated `dist/` outputs remain
   local and are not committed.

Current status: local dogfood only. Publishing GitHub Releases, AUR uploads,
release signing, official checksums, multi-platform builds, and hosted release
automation remain future work.

## Tag-derived local package and prefix install

On native x86_64 Arch with Zig 0.17.1, a disposable clean checkout tagged
`v0.1.0-alpha.6` produced an archive and package without a version override.
Both extracted binaries reported `0.1.0-alpha.6`; the package included the man
page, licence and third-party notices. `vercmp` confirmed the upgrade order
`0.1.0_alpha.5-1` < `1:0.1.0.0.alpha.6-1` < `1:0.1.0.1-1`. This is evidence
for that migration sequence, not general prerelease ordering.

A separate prefix install produced the tagged binary and a man page identical
to the source. The dirty tagged checkout reported a development identity even
with a matching explicit version, and release packaging rejected it. No system
package installation, publication or aarch64 execution was tested.

## Release-readiness validation evidence, 2026-05-29

Privacy-safe local release-readiness validation for the future tag decision ran
without creating or pushing tags, releases, package uploads, or remote metadata.

- `git diff --check`: passed.
- `zig build test`: passed.
- `zig build validate -Dcloseout=true -Dsmoke-repo=../git-hotspots.rs
  -Dsmoke-label=sibling-rs`: passed.
- The historical close-out check with the sibling smoke repository passed.

Bounded smoke evidence from the validation summary:

- `this-repo`: commits=250, tracked_files=679, results=10,
  project_excluded_paths=213, project_excluded_changes=548.
- `sibling-rs`: commits=30, tracked_files=54, results=10,
  project_excluded_paths=0, project_excluded_changes=0.
- Deterministic fixture budgets passed for file hotspots, current symbols,
  historical symbols, and relationship enrichment within the named validation
  limits.
- Source-install copy smoke passed with version `0.1.0-alpha.5`.

The recorded evidence uses labels and bounded counts only; raw reports,
absolute local paths, generated archives, and private output were not committed.
