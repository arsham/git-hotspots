#!/bin/sh
set -eu

if [ "$#" -ne 2 ]; then
  echo 'usage: sh tests/archive-smoke.sh <archive> <expected-version>' >&2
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
