#!/usr/bin/env bash
# Commits infra-update's flake.lock in its worktree, switches this Mac to it, then fast-forwards
# ~/.config/infra's main to that commit and pushes it. Runs in a terminal for sudo.
set -euo pipefail
state=${XDG_CACHE_HOME:-$HOME/.cache}/infra-update
infra=$HOME/.config/infra
cd "$state/infra-updater"
[[ $(<"$state/status") == ok ]] || {
  echo "No finished check: run Check now first." >&2
  exit 1
}
# The menu shows "updating" until the re-check at the end replaces it.
mark() { echo "$1" >"$state/status" && open -g "swiftbar://refreshplugin?name=infra" || true; }
mark updating
trap '[[ $(<"$state/status") == updating ]] && mark "error: update failed, see its terminal"' EXIT

main=$(git -C "$infra" rev-parse main)
git -C "$infra" merge-base --is-ancestor "$main" "$(<"$state/base")" || {
  echo "main moved since the check: run Check now, then Update." >&2
  exit 1
}
git diff --quiet || git commit --quiet -am "chore(flake): update flake.lock"
target=$(git rev-parse HEAD)
sudo darwin-rebuild switch --flake ".#$(scutil --get LocalHostName)"

# Only a lock that switched reaches main and origin.
if [[ $(git -C "$infra" branch --show-current) == main ]]; then
  git -C "$infra" merge --ff-only --quiet "$target" || {
    echo "Switched, but $infra has local changes in the way of main's fast-forward to $target: merge it by hand, then push." >&2
    exit 1
  }
else
  git -C "$infra" update-ref refs/heads/main "$target" "$main"
fi
git -C "$infra" push --quiet origin main || {
  echo "Switched and main updated, but origin moved: pull, then push main by hand." >&2
  exit 1
}
# The switch installs missing casks but upgrades none
/opt/homebrew/bin/brew upgrade --cask

mark checking
launchctl kickstart "gui/$(id -u)/org.nix-community.home.infra-update"
