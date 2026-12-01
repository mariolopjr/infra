#!/usr/bin/env bash
# Checks pick-base.sh picks origin/main when behind, main when ahead, and refuses diverged history.
set -euo pipefail
pick=$(cd "$(dirname "$0")" && pwd)/pick-base.sh
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
git init -q -b main "$dir/repo"
cd "$dir/repo"
commit() { git commit -q --allow-empty -m "$1" && git rev-parse HEAD; }
fail() {
  echo "$1" >&2
  exit 1
}

a=$(commit a)
git update-ref refs/remotes/origin/main "$a"
[[ $("$pick" .) == "$a" ]] || fail "equal: want main"

b=$(commit b)
[[ $("$pick" .) == "$b" ]] || fail "ahead: want main"

git update-ref refs/remotes/origin/main "$b"
git reset -q --hard "$a"
[[ $("$pick" .) == "$b" ]] || fail "behind: want origin/main"

# Another branch checked out: still main's history
git checkout -q -b side
commit side >/dev/null
[[ $("$pick" .) == "$b" ]] || fail "other branch: want origin/main"
git checkout -q main

commit c >/dev/null
if "$pick" . 2>/dev/null; then fail "diverged: want failure"; fi
echo ok
