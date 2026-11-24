#!/bin/sh
# Generate the pinned module investigation repository in a new directory.
set -eu
repo=$1
mkdir "$repo"
cd "$repo"
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
export GIT_AUTHOR_NAME=Fixture GIT_AUTHOR_EMAIL=fixture@example.invalid
export GIT_COMMITTER_NAME=$GIT_AUTHOR_NAME GIT_COMMITTER_EMAIL=$GIT_AUTHOR_EMAIL
export LC_ALL=C

git -c init.templateDir= init -q --object-format=sha1 -b main .
commit() {
  export GIT_AUTHOR_DATE="2024-01-0$1T00:00:00Z" GIT_COMMITTER_DATE="2024-01-0$1T00:00:00Z"
  git add -A
  git commit -qm "$2"
}
mkdir -p a lib b c ab
seq 1 30 > a/story.txt
printf 'one\n' > lib/helper.txt
printf 'one\n' > b/work.txt
printf 'one\n' > c/peer.txt
printf 'outside\n' > ab/outside.txt
commit 1 initial

for path in a/story.txt lib/helper.txt b/work.txt c/peer.txt; do printf 'shared\n' >> "$path"; done
commit 2 shared

git mv a/story.txt b/story.txt
{ tail -n +3 b/story.txt; printf 'move-a\nmove-b\nmove-c\n'; } > b/rewrite
mv b/rewrite b/story.txt
printf 'move day\n' >> c/peer.txt
commit 3 move

printf 'later\n' >> b/story.txt
printf 'later\n' >> c/peer.txt
commit 4 later

printf 'literal arrow\n' > 'a/literal => arrow.txt'
commit 5 literal

printf 'limit swing\n' > lib/swing.txt
commit 6 swing

printf '%s\n' '{"Zeta":["a","lib"],"Alpha":["b"],"Beta":["c"]}' > .git-hotspots.json
