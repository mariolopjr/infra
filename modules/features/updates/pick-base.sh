#!/usr/bin/env bash
# Prints the commit an update builds on: local main, or origin/main when main is behind it.
# Fails when they diverged, which needs a merge by hand. Expects a fresh `git fetch`.
set -euo pipefail
local=$(git -C "$1" rev-parse refs/heads/main)
remote=$(git -C "$1" rev-parse refs/remotes/origin/main)
if git -C "$1" merge-base --is-ancestor "$local" "$remote"; then
  echo "$remote"
elif git -C "$1" merge-base --is-ancestor "$remote" "$local"; then
  echo "$local"
else
  echo "main and origin/main diverged: merge them in $1" >&2
  exit 1
fi
