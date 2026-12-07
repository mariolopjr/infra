#!/usr/bin/env bash
# Builds what an update of ~/.config/infra would switch to: main caught up with origin/main, plus
# fresh flake inputs, in a detached worktree of that repo. Diffs it against the running system.
# infra-apply commits that lock, switches to it and pushes.
state=${XDG_CACHE_HOME:-$HOME/.cache}/infra-update
infra=$HOME/.config/infra
wt=$state/infra-updater
host=$(scutil --get LocalHostName)
mkdir -p "$state"
# The menu polls every minute; the URL redraws it at once.
status() { echo "$1" >"$state/status" && open -g "swiftbar://refreshplugin?name=infra" || true; }
status checking
trap 'status "error: see $state/log"' ERR
set -eE

git -C "$infra" fetch --quiet origin
base=$(pick-base "$infra")
# Commits the update brings in from origin (↓) or pushes from local main (↑)
{
  git -C "$infra" log --format='↓ %h %s' "main..$base"
  git -C "$infra" log --format='↑ %h %s' "origin/main..$base"
} >"$state/commits.tmp"

git -C "$wt" rev-parse 2>/dev/null || {
  git -C "$infra" worktree prune
  git -C "$infra" worktree add --quiet --detach "$wt" "$base"
}
cd "$wt"
git checkout --quiet --force --detach "$base"
git clean --quiet -fdx

nix run .#write-flake
nix flake update
scripts/update-rex-app.sh

nix build --out-link "$state/system" ".#darwinConfigurations.$host.system"
git show "$base:flake.lock" >"$state/base.lock"
lock-diff "$state/base.lock" flake.lock >"$state/inputs.tmp"
# Rex.app is pinned by app.json, not a flake input
rex=modules/features/rex/app.json
old=$(git show "$base:$rex" | jq -r .version)
new=$(jq -r .version "$rex")
[[ $old == "$new" ]] || echo "rex.app $old $new -" >>"$state/inputs.tmp"
# Every input at its new version, for the menu when nothing changed: against an empty lock each one is new
lock-diff <(echo '{"root": "root", "nodes": {"root": {"inputs": {}}}}') flake.lock >"$state/all-inputs.tmp"
echo "rex.app - $new -" >>"$state/all-inputs.tmp"
nvd diff /run/current-system "$state/system" >"$state/diff.tmp"
grep -c '^\[' "$state/diff.tmp" >"$state/count.tmp" || true
# Against the running system's taps: a tap bumped by this lock shows after the switch, and apply upgrades it anyway.
brew outdated --cask --json=v2 | jq -r '.casks[] | "\(.name) \(.installed_versions[0]) \(.current_version)"' >"$state/casks.tmp"
for f in commits inputs all-inputs diff count casks; do mv "$state/$f.tmp" "$state/$f"; done
echo "$base" >"$state/base"
status ok
