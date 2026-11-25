#!/bin/sh
set -eu
root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/git-hotspots-build-test.XXXXXXXX")
trap 'rm -rf -- "$tmp"' EXIT HUP INT TERM
mkdir "$tmp/source" "$tmp/prefix"
(cd "$root" && git archive HEAD) | (cd "$tmp/source" && tar -xf -)
cp "$root/build.zig" "$tmp/source/build.zig"
cp "$root/src/version.zig" "$tmp/source/src/version.zig"
cp "$root/tools/resolve-version.sh" "$tmp/source/tools/resolve-version.sh"
cd "$tmp/source"
git init -q
git config user.name Test
git config user.email test@example.invalid
git add .
git commit -qm initial
git tag v1.2.3
zig build -p "$tmp/prefix"
[ "$("$tmp/prefix/bin/git-hotspots" --version)" = 'git-hotspots 1.2.3' ]
cmp man/git-hotspots.1 "$tmp/prefix/share/man/man1/git-hotspots.1"
printf 'change\n' > change
git add change
git commit -qm next
zig build -p "$tmp/prefix"
case $("$tmp/prefix/bin/git-hotspots" --version) in 'git-hotspots 0.0.0-dev.'*-dirty) exit 1 ;; 'git-hotspots 0.0.0-dev.'*) ;; *) exit 1 ;; esac
printf 'dirty\n' >> change
GIT_HOTSPOTS_VERSION=1.2.4 zig build -p "$tmp/prefix"
case $("$tmp/prefix/bin/git-hotspots" --version) in 'git-hotspots 0.0.0-dev.'*-dirty) ;; *) exit 1 ;; esac
printf 'version rebuild and prefix installation passed\n'
