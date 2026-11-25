#!/bin/sh
set -eu
root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/git-hotspots-version-test.XXXXXXXX")
trap 'rm -rf -- "$tmp"' EXIT HUP INT TERM
mkdir "$tmp/repo" "$tmp/export"
cp "$root/tools/resolve-version.sh" "$tmp/repo/resolve.sh"
cp "$root/tools/resolve-version.sh" "$tmp/export/resolve.sh"
cd "$tmp/export"
[ "$(sh resolve.sh)" = 0.0.0-dev.unknown ]
[ "$(GIT_HOTSPOTS_VERSION=1.2.3 sh resolve.sh --release)" = 1.2.3 ]
if GIT_HOTSPOTS_VERSION="$(printf '1.2.3\nunsafe')" sh resolve.sh >/dev/null 2>&1; then exit 1; fi
cd "$tmp/repo"
git init -q
git config user.name Test
git config user.email test@example.invalid
git add resolve.sh
git commit -qm initial
git tag v1.2.3
[ "$(sh resolve.sh)" = 1.2.3 ]
if GIT_HOTSPOTS_VERSION=1.2.4 sh resolve.sh >/dev/null 2>&1; then exit 1; fi
git tag 1.2.4
if sh resolve.sh >/dev/null 2>&1; then exit 1; fi
git tag -d 1.2.4 >/dev/null
printf 'dirty\n' > dirty
case $(sh resolve.sh) in 0.0.0-dev.*-dirty) ;; *) exit 1 ;; esac
case $(GIT_HOTSPOTS_VERSION=1.2.3 sh resolve.sh) in 0.0.0-dev.*-dirty) ;; *) exit 1 ;; esac
if GIT_HOTSPOTS_VERSION=1.2.3 sh resolve.sh --release >/dev/null 2>&1; then exit 1; fi
git add dirty
git commit -qm next
case $(sh resolve.sh) in 0.0.0-dev.*-dirty) exit 1 ;; 0.0.0-dev.*) ;; *) exit 1 ;; esac
if sh resolve.sh --release >/dev/null 2>&1; then exit 1; fi
mkdir "$tmp/bin"
real_git=$(command -v git)
# The positional parameters are expanded by the generated Git wrapper.
# shellcheck disable=SC2016
printf '#!/bin/sh\nif [ "$1" = status ]; then exit 42; fi\nexec "%s" "$@"\n' "$real_git" > "$tmp/bin/git"
chmod +x "$tmp/bin/git"
if PATH="$tmp/bin:$PATH" GIT_HOTSPOTS_VERSION=1.2.3 sh resolve.sh --release >/dev/null 2>&1; then exit 1; fi
printf 'version resolver cases passed\n'
