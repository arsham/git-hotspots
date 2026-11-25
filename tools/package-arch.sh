#!/bin/sh
set -eu
ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
cd "$ROOT"
VERSION=$(sh tools/resolve-version.sh --release)
ARCH=$(uname -m)
case $ARCH in x86_64|aarch64) ;; *) echo 'package-arch: unsupported architecture' >&2; exit 1 ;; esac

# Epoch 1 moves beyond the legacy alpha packages. The numeric suffix orders
# prereleases before the final version under pacman's vercmp rules.
case $VERSION in
  *-*) base=${VERSION%%-*}; pre=${VERSION#*-}; pkgver=$base.0.$pre ;;
  *) pkgver=$VERSION.1 ;;
esac
work=$(mktemp -d "${TMPDIR:-/tmp}/git-hotspots-package.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT HUP INT TERM
sh tools/release-linux.sh
archive=git-hotspots-$VERSION-linux-$ARCH.tar.gz
cp "dist/$archive" "$work/$archive"
{
  printf 'pkgver=%s\n_upstream_version=%s\n' "$pkgver" "$VERSION"
  printf '\n'
  cat packaging/aur/git-hotspots-bin/PKGBUILD
} > "$work/PKGBUILD"
mkdir "$work/build"
(cd "$work" && BUILDDIR="$work/build" PKGDEST="$work" PKGEXT=.pkg.tar.zst makepkg --config /etc/makepkg.conf --noconfirm)
package=$work/git-hotspots-bin-1:$pkgver-1-$ARCH.pkg.tar.zst
if [ ! -f "$package" ]; then
  echo 'package-arch: expected package not produced' >&2
  exit 1
fi
bsdtar -xOf "$package" .PKGINFO | grep -Fx "pkgver = 1:$pkgver-1" >/dev/null
mkdir -p dist
cp "$package" "dist/"
printf 'package-arch: built %s/dist/%s\n' "$ROOT" "${package##*/}"
