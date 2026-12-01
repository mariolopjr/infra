#!/usr/bin/env bash
# Commits infra-update's flake.lock to main and switches this Mac to it. Runs in a terminal for sudo.
set -euo pipefail
state=${XDG_CACHE_HOME:-$HOME/.cache}/infra-update
infra=$HOME/.config/infra
cd "$state/repo"
[[ $(<"$state/status") == ok ]] || {
  echo "No finished check: run Check now first." >&2
  exit 1
}
# The menu shows "updating" until the re-check at the end replaces it.
mark() { echo "$1" >"$state/status" && open -g "swiftbar://refreshplugin?name=infra" || true; }
mark updating
trap '[[ $(<"$state/status") == updating ]] && mark "error: update failed, see its terminal"' EXIT

if ! git diff --quiet; then
  git commit --quiet -am "chore(flake): update flake.lock"
  git push "$(git -C "$infra" remote get-url --push origin)" HEAD:main || {
    echo "main moved since the check: run Check now, then Update." >&2
    exit 1
  }
fi
sudo darwin-rebuild switch --flake ".#$(scutil --get LocalHostName)"
# The switch installs missing casks but upgrades none
/opt/homebrew/bin/brew upgrade --cask

git -C "$infra" fetch --quiet origin
if [[ $(git -C "$infra" branch --show-current) == main ]]; then
  git -C "$infra" merge --ff-only --quiet origin/main || echo "$infra: fast-forward failed, pull by hand"
else
  echo "$infra is not on main, left as is"
fi
mark checking
launchctl kickstart "gui/$(id -u)/org.nix-community.home.infra-update"
