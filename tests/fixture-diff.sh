# shellcheck shell=sh
# Source after setting EXE. Compare report fixtures against the actual embedded
# version without changing any other expected report content.
fixture_version=$("$EXE" --version) || exit 1
fixture_version=${fixture_version#git-hotspots }
case $fixture_version in ''|*[!0-9A-Za-z.-]*) echo 'invalid binary version' >&2; exit 1 ;; esac

diff() (
  if [ "$#" -eq 3 ] && [ "$1" = -u ]; then
    case $2 in
      fixtures/expected/*)
        expected=$(mktemp)
        trap 'rm -f -- "$expected"' EXIT HUP INT TERM
        sed -e "/\"tool\": { \"name\": \"git-hotspots\", \"version\":/s/0\.1\.0-alpha\.5/$fixture_version/" \
            -e "/^- Tool: git-hotspots /s/0\.1\.0-alpha\.5/$fixture_version/" "$2" > "$expected"
        command diff "$1" "$expected" "$3"
        exit $?
        ;;
    esac
  fi
  command diff "$@"
)
