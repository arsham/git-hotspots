#!/bin/sh
set -eu

# Only canonical release versions are accepted as explicit values or tags.
is_release() {
  case $1 in *[!0-9A-Za-z.-]*|'') return 1 ;; esac
  printf '%s\n' "$1" | LC_ALL=C grep -Eq '^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-[0-9A-Za-z]+(\.[0-9A-Za-z]+)*)?$'
}

if [ "${1-}" = --zig ]; then
  version=$(sh "$0")
  printf 'pub const value = "%s";\n' "$version" > "$2"
  exit
fi

explicit=${GIT_HOTSPOTS_VERSION-}
if [ "${GIT_HOTSPOTS_VERSION+x}" = x ] && ! is_release "$explicit"; then
  echo 'resolve-version: invalid GIT_HOTSPOTS_VERSION' >&2
  exit 1
fi
release=
dirty=
commit=unknown
if root=$(git rev-parse --show-toplevel 2>/dev/null) && [ "$root" = "$(pwd -P)" ]; then
  commit=$(git rev-parse --short=12 HEAD)
  status=$(git status --porcelain --untracked-files=normal)
  [ -z "$status" ] || dirty=-dirty
  tags=$(git tag --points-at HEAD)
  set -f
  for tag in $tags; do
    candidate=${tag#v}
    if is_release "$candidate"; then
      if [ -n "$release" ] && [ "$release" != "$candidate" ]; then
        echo 'resolve-version: conflicting release tags' >&2
        exit 1
      fi
      release=$candidate
    fi
  done
fi
if [ -n "$explicit" ] && [ -n "$release" ] && [ "$explicit" != "$release" ]; then
  echo 'resolve-version: explicit version conflicts with release tag' >&2
  exit 1
fi
if [ "${1-}" = --release ]; then
  if [ -n "$dirty" ] || { [ -z "$explicit" ] && [ -z "$release" ]; }; then
    echo 'resolve-version: release requires a clean tag or explicit version' >&2
    exit 1
  fi
  printf '%s\n' "${explicit:-$release}"
elif [ -n "$dirty" ]; then
  printf '0.0.0-dev.%s%s\n' "$commit" "$dirty"
elif [ -n "$explicit" ]; then
  printf '%s\n' "$explicit"
elif [ -n "$release" ] && [ -z "$dirty" ]; then
  printf '%s\n' "$release"
else
  printf '0.0.0-dev.%s%s\n' "$commit" "$dirty"
fi
