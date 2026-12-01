#!/bin/sh
set -eu

ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
cd "$ROOT" || exit 1

if [ "$(uname -s)" != "Linux" ]; then
  echo "release-linux: local Linux host required; cross-platform release builds are future work" >&2
  exit 2
fi

VERSION=$(sh tools/resolve-version.sh --release)

ARCH=$(uname -m)
case "$ARCH" in
  x86_64|aarch64) ;;
  *)
    echo "release-linux: unsupported local Linux architecture: $ARCH" >&2
    echo "release-linux: native Linux dogfood builds currently support x86_64 and aarch64" >&2
    exit 2
    ;;
esac

NAME=git-hotspots-${VERSION}-linux-${ARCH}
DIST_DIR=dist
mkdir -p "$DIST_DIR"
WORK_DIR=$(mktemp -d "${TMPDIR:-/tmp}/git-hotspots-release.XXXXXXXX")
trap 'rm -rf -- "$WORK_DIR"' EXIT HUP INT TERM
INSTALL_PREFIX=$WORK_DIR/install
STAGE_DIR=$WORK_DIR/stage
ARCHIVE=$DIST_DIR/$NAME.tar.gz

mkdir -p "$INSTALL_PREFIX" "$STAGE_DIR/$NAME/man"

# Zig otherwise tunes a native build to the packaging host's CPU.
if [ "$ARCH" = x86_64 ]; then
  GIT_HOTSPOTS_VERSION=$VERSION zig build -Doptimize=ReleaseSafe -Dcpu=baseline -p "$INSTALL_PREFIX"
else
  GIT_HOTSPOTS_VERSION=$VERSION zig build -Doptimize=ReleaseSafe -p "$INSTALL_PREFIX"
fi

install -Dm755 "$INSTALL_PREFIX/bin/git-hotspots" "$STAGE_DIR/$NAME/git-hotspots"
install -Dm644 LICENSE "$STAGE_DIR/$NAME/LICENSE"
install -Dm644 packaging/README-linux.md "$STAGE_DIR/$NAME/README.md"
install -Dm644 man/git-hotspots.1 "$STAGE_DIR/$NAME/man/git-hotspots.1"
for schema in common user project; do
  install -Dm644 "$INSTALL_PREFIX/share/git-hotspots/schemas/$schema.schema.json" \
    "$STAGE_DIR/$NAME/share/git-hotspots/schemas/$schema.schema.json"
done
install -Dm644 THIRD_PARTY_NOTICES.md "$STAGE_DIR/$NAME/THIRD_PARTY_NOTICES.md"

ACTUAL_VERSION=$("$STAGE_DIR/$NAME/git-hotspots" --version)
EXPECTED_VERSION="git-hotspots $VERSION"
if [ "$ACTUAL_VERSION" != "$EXPECTED_VERSION" ]; then
  echo "release-linux: built binary reported '$ACTUAL_VERSION', expected '$EXPECTED_VERSION'" >&2
  exit 1
fi

mkdir -p "$DIST_DIR"
TMP_ARCHIVE=$WORK_DIR/archive.tar.gz
(
  cd "$STAGE_DIR"
  tar -czf "$TMP_ARCHIVE" "$NAME"
)
mv "$TMP_ARCHIVE" "$ARCHIVE"

printf 'release-linux: built %s\n' "$ARCHIVE"
