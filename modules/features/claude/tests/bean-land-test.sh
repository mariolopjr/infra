#!/usr/bin/env bash
# bean-land-test.sh: run claude-bean and claude-land against scratch repos and check each outcome.
set -euo pipefail
shopt -s inherit_errexit

scripts="$(cd "$(dirname "$0")/../scripts" && pwd)"
bean="$scripts/claude-bean"
land="$scripts/claude-land"
tmp="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$tmp"' EXIT
export GIT_CONFIG_GLOBAL="$tmp/gitconfig"
git config --global user.email test@example.invalid
git config --global user.name test
git config --global commit.gpgsign false
git config --global init.defaultBranch main

fails=0
fail() {
  echo "FAIL: $1" >&2
  fails=$((fails + 1))
}
# expect <want> <got> <what>
expect() {
  if [ "$1" != "$2" ]; then
    fail "$3: want '$1', got '$2'"
  fi
}

new_repo() {
  repo="$tmp/$1"
  mkdir -p "$repo/.beans"
  cd "$repo"
  git init --quiet
  printf 'beans:\n    path: .beans\n    prefix: t-\n    id_length: 4\n' >.beans.yml
  printf '.claude/worktrees/\n.claude/runs/\n' >.gitignore
  printf 'verify:\n  test ! -e red\n' >justfile
  echo base >file
  ms="$(beans create m -t milestone --json | jq -r '.bean.id')"
  git add -A
  git commit --quiet -m init
}
mk() { # mk <title> <type> <parent> [beans create flags]: print the new bean's id
  local t="$1" ty="$2" p="$3"
  shift 3
  beans create "$t" -t "$ty" --parent "$p" "$@" --json | jq -r '.bean.id'
}
commit_beans() {
  git add -A .beans
  git commit --quiet -m "beans"
}
# work <id> <file> <content> [base]: worktree on task/<id> from base with one commit
work() {
  local wt=".claude/worktrees/$1"
  git worktree add --quiet "$wt" -b "task/$1" "${4:-main}"
  echo "$3" >"$wt/$2"
  git -C "$wt" add -A
  git -C "$wt" commit --quiet -m "wip $1"
}
review() { # review <id> <status>
  printf '## Review\n\nstatus: %s\nverify: ok\n' "$2" | beans update "$1" --body-append - >/dev/null
}

## claude-bean

new_repo bean
e1="$(mk e1 epic "$ms")"
e2="$(mk e2 epic "$ms" --blocked-by "$e1")"
a="$(mk a task "$e1" -s todo)"
b="$(mk b task "$e1" -s todo --blocked-by "$a")"
c="$(mk c task "$e2" -s todo)"
orphan="$(beans create o -t task -s todo --json | jq -r '.bean.id')"
commit_beans

expect "$repo/.claude/runs/$ms.md" "$("$bean" runlog "$a")" "runlog under a milestone"
expect "$repo/.claude/runs/no-milestone.md" "$("$bean" runlog "$orphan")" "runlog without a milestone"
expect "$a" "$("$bean" ready "$ms")" "ready skips a blocked task and a blocked epic's task"

work "$a" new a
expect "" "$("$bean" ready "$ms")" "ready skips a task with a worktree"
wt_a="$repo/.claude/worktrees/$a"
expect "$wt_a" "$("$bean" check "$a")" "check prints a clean worktree with commits"
expect "main" "$("$bean" base "$a")" "base defaults to main"

work "$b" other b "task/$a"
expect "task/$a" "$("$bean" base "$b")" "base infers the stacked task branch"
expect "task/$a" "$(git config "branch.task/$b.stackParent")" "base records the inferred stack parent"

echo dirty >"$wt_a/file"
rc=0
"$bean" check "$a" >/dev/null 2>&1 || rc=$?
expect 1 "$rc" "check refuses a dirty worktree"
git -C "$wt_a" checkout --quiet -- file

touch "$wt_a/red"
rc=0
"$bean" gates "$wt_a" >/dev/null 2>&1 || rc=$?
expect 1 "$rc" "gates fail on a red verify"
rm "$wt_a/red"
"$bean" gates "$wt_a" >/dev/null 2>&1 || fail "gates pass on a green verify"
printf 'build:\n  true\n' >"$wt_a/justfile"
rc=0
"$bean" gates "$wt_a" >/dev/null 2>&1 || rc=$?
expect 2 "$rc" "gates exit 2 without a verify recipe"

## claude-land

new_repo land
e="$(mk e epic "$ms")"
a="$(mk a task "$e" -s in-progress)"
b="$(mk b task "$e" -s in-progress)"
x="$(mk x task "$ms" -s in-progress)"
r="$(mk r task "$ms" -s in-progress)"
u="$(mk u task "$ms" -s in-progress)"
commit_beans
log="$repo/.claude/runs/$ms.md"

work "$u" u u
rc=0
"$land" "$u" "feat: u" >/dev/null 2>&1 || rc=$?
expect 1 "$rc" "land refuses an unreviewed bean"
grep -q "^land failed $u: .*review" "$log" || fail "no review failure line for $u"

work "$a" a a
review "$a" ready
work "$b" b b "task/$a"
git config "branch.task/$b.stackParent" "task/$a"
review "$b" ready

rc=0
"$land" "$b" "feat: b" >/dev/null 2>&1 || rc=$?
expect 1 "$rc" "land refuses a stacked bean before its base"

printf 'Test changed: t: regen\n' >"$tmp/body"
"$land" "$a" "feat: a" "$tmp/body" >/dev/null 2>&1 || fail "land a failed"
expect "feat: a" "$(git log -1 --format=%s)" "landed subject"
git log -1 --format=%b | grep -qxF "Test changed: t: regen" || fail "landed body misses the body file"
git log -1 --format=%b | grep -qxF "Refs: $a" || fail "landed commit misses Refs: $a"
expect "completed" "$(beans show "$a" --json | jq -r .status)" "landed bean status"
expect "landed $a $(git rev-parse --short HEAD)" "$(tail -1 "$log")" "landed log line"
[ ! -e "$repo/.claude/worktrees/$a" ] || fail "worktree of $a left behind"
if git rev-parse --verify --quiet "task/$a" >/dev/null; then fail "branch task/$a left behind"; fi
expect "" "$(git config "branch.task/$b.stackParent" || true)" "child's stack parent unset"
expect 1 "$(git rev-list --count main..task/"$b")" "child restacked onto main with only its own commit"

"$land" "$b" "feat: b" >/dev/null 2>&1 || fail "land b after its base failed"
expect "completed" "$(beans show "$e" --json | jq -r .status)" "epic closes with its last child"
git log -1 --format=%b | grep -qxF "Refs: $e" || fail "closing commit misses Refs: $e"
expect "" "$(git status --porcelain -- .beans)" "landing commits the bean files it touched"

work "$x" file theirs
review "$x" ready
echo ours >file
git commit --quiet -am "move main"
head="$(git rev-parse HEAD)"
rc=0
"$land" "$x" "feat: x" >/dev/null 2>&1 || rc=$?
expect 1 "$rc" "land fails on a conflict"
expect "$head" "$(git rev-parse HEAD)" "conflict leaves main unchanged"
grep -q "^land failed $x: rebase" "$log" || fail "no conflict failure line for $x"

work "$r" red ''
review "$r" ready
rc=0
"$land" "$r" "feat: r" >/dev/null 2>&1 || rc=$?
expect 3 "$rc" "land exits 3 on red gates"
grep -q "^land failed $r: gates" "$log" || fail "no gates failure line for $r"

if [ "$fails" -ne 0 ]; then
  echo "bean-land-test: $fails failed" >&2
  exit 1
fi
echo "bean-land-test: ok"
