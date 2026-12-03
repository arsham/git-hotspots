#!/bin/sh
set -eu

if [ "$#" -lt 2 ] || [ "$#" -gt 3 ] || { [ "$#" -eq 3 ] && [ "$3" != '--qemu-x86_64' ]; }; then
  echo 'usage: sh tests/archive-smoke.sh <archive> <expected-version> [--qemu-x86_64]' >&2
  exit 2
fi
root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
archive=$1
version=$2
arch=$(uname -m)
name=git-hotspots-$version-linux-$arch
if [ "${archive##*/}" != "$name.tar.gz" ]; then
  echo "archive-smoke: expected archive named $name.tar.gz" >&2
  exit 1
fi
case $archive in /*) ;; *) archive=$(pwd)/$archive ;; esac
work=$(mktemp -d "${TMPDIR:-/tmp}/git-hotspots-archive-smoke.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT HUP INT TERM
mkdir "$work/extracted" "$work/bin"
tar -xzf "$archive" -C "$work/extracted"
release=$work/extracted/$name
[ -x "$release/git-hotspots" ]
install -m755 "$release/git-hotspots" "$work/bin/git-hotspots"
[ "$(cd "$work" && "$work/bin/git-hotspots" --version)" = "git-hotspots $version" ]
(cd "$work" && "$work/bin/git-hotspots" --help) > "$work/help"
grep -Fq -- '--version' "$work/help"
grep -Fq -- '--repo' "$work/help"
grep -Fq -- 'git config --local git-hotspots.integrationBranch trunk' "$work/help"
sh "$root/tests/fixtures/module-repo.sh" "$work/repo"
git -C "$work/repo" branch archive-integration main~1
git -C "$work/repo" config --local git-hotspots.integrationBranch archive-integration
pin=$(git -C "$work/repo" rev-parse refs/heads/archive-integration)
"$work/bin/git-hotspots" --repo "$work/repo" --since HEAD~1 --limit 1 > "$work/report"
grep -Fq -- "integration branch: \"archive-integration\"; pin $pin" "$work/report"
grep -Fq -- 'commits=1 ' "$work/report"
if [ "${3:-}" = '--qemu-x86_64' ]; then
  [ "$arch" = x86_64 ]
  if ! command -v qemu-x86_64 >/dev/null; then
    echo 'archive-smoke: qemu-x86_64 is required for the CPU smoke test' >&2
    exit 1
  fi
  # Nehalem has x86-64-v2 features but no AVX. Check that the host's
  # dynamically linked glibc can start under this model before testing the app.
  echo 'archive-smoke: Nehalem system preflight'
  qemu-x86_64 -cpu Nehalem /usr/bin/true
  echo 'archive-smoke: Nehalem packaged --version'
  [ "$(cd "$work" && qemu-x86_64 -cpu Nehalem "$release/git-hotspots" --version)" = "git-hotspots $version" ]
  echo 'archive-smoke: Nehalem packaged --help'
  (cd "$work" && qemu-x86_64 -cpu Nehalem "$release/git-hotspots" --help) > "$work/qemu-help"
  grep -Fq -- '--repo' "$work/qemu-help"
  cmp "$work/help" "$work/qemu-help"
  echo 'archive-smoke: Nehalem CPU startup passed'
fi
for file in LICENSE THIRD_PARTY_NOTICES.md man/git-hotspots.1; do
  [ -s "$release/$file" ]
  cmp "$root/$file" "$release/$file"
done
for schema in common user project; do
  file=share/git-hotspots/schemas/$schema.schema.json
  [ -s "$release/$file" ]
  cmp "$root/schemas/$schema.schema.json" "$release/$file"
done
cmp "$root/packaging/README-linux.md" "$release/README.md"
grep -Fq '[manual](man/git-hotspots.1)' "$release/README.md"
grep -Fq 'https://github.com/arsham/git-hotspots)' "$release/README.md"
# Relative Markdown destinations must exist next to the extracted README.
python3 - "$release" <<'PY'
import pathlib
import re
import sys

root = pathlib.Path(sys.argv[1])
text = (root / 'README.md').read_text(encoding='utf-8')
for target in re.findall(r'\]\(([^)]+)\)', text):
    if target.startswith(('https://', 'http://')):
        continue
    path = target.split('#', 1)[0]
    if path and not (root / path).exists():
        raise SystemExit(f'archive-smoke: missing README link target: {target}')
PY
printf 'archive-smoke: %s passed\n' "$name"
