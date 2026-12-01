#!/usr/bin/env bash
# Updates main's flake inputs in a private clone, builds this host's system (the "download")
# and diffs it against the running one. infra-apply commits and switches to that build.
state=${XDG_CACHE_HOME:-$HOME/.cache}/infra-update
repo=$state/repo
host=$(scutil --get LocalHostName)
mkdir -p "$state"
# The menu polls every minute; the URL redraws it at once.
status() { echo "$1" >"$state/status" && open -g "swiftbar://refreshplugin?name=infra" || true; }
status checking
trap 'status "error: see $state/log"' ERR
set -eE

[[ -d $repo ]] || git clone --quiet https://github.com/mariolopjr/infra "$repo"
cd "$repo"
git fetch --quiet origin main
git reset --quiet --hard origin/main
git clean --quiet -fdx

nix run .#write-flake
nix flake update
scripts/update-rex-app.sh

nix build --out-link "$state/system" ".#darwinConfigurations.$host.system"
git show HEAD:flake.lock >"$state/main.lock"
lock-diff "$state/main.lock" flake.lock >"$state/inputs.tmp"
# Rex.app is pinned by app.json, not a flake input
rex=modules/features/rex/app.json
old=$(git show "HEAD:$rex" | jq -r .version)
new=$(jq -r .version "$rex")
[[ $old == "$new" ]] || echo "rex.app $old $new -" >>"$state/inputs.tmp"
nvd diff /run/current-system "$state/system" >"$state/diff.tmp"
grep -c '^\[' "$state/diff.tmp" >"$state/count.tmp" || true
# Against the running system's taps: a tap bumped by this lock shows after the switch, and apply upgrades it anyway.
brew outdated --cask --json=v2 | jq -r '.casks[] | "\(.name) \(.installed_versions[0]) \(.current_version)"' >"$state/casks.tmp"
for f in inputs diff count casks; do mv "$state/$f.tmp" "$state/$f"; done
git rev-parse HEAD >"$state/rev"
status ok
