#!/usr/bin/env bash
# Checks lock-diff.sh lists only the root inputs whose locked revision changed.
set -euo pipefail
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

lock() { # nixpkgs-rev den-rev tarball-hash
  cat <<EOF
{"root": "root", "version": 7, "nodes": {
  "root": {"inputs": {"nixpkgs": "nixpkgs", "den": "den", "determinate": "determinate", "same": "same"}},
  "nixpkgs": {"locked": {"type": "github", "owner": "NixOS", "repo": "nixpkgs", "rev": "$1"}},
  "den": {"locked": {"type": "github", "owner": "denful", "repo": "den", "rev": "$2"}},
  "determinate": {"locked": {"type": "tarball", "url": "https://x/$3.tar.gz", "narHash": "sha256-$3"}},
  "same": {"locked": {"type": "github", "owner": "a", "repo": "b", "rev": "cafe"}},
  "nixpkgs_2": {"locked": {"type": "github", "owner": "NixOS", "repo": "nixpkgs", "rev": "$1"}}
}}
EOF
}
lock aaaaaaaaaa bbbbbbbbbb h1 >"$dir/old"
lock cccccccccc bbbbbbbbbb h2 >"$dir/new"

got=$("$(dirname "$0")/lock-diff.sh" "$dir/old" "$dir/new")
want="determinate h1 h2 -
nixpkgs aaaaaaa ccccccc https://github.com/NixOS/nixpkgs/compare/aaaaaaaaaa...cccccccccc"
[[ $got == "$want" ]] || {
  printf 'want:\n%s\ngot:\n%s\n' "$want" "$got" >&2
  exit 1
}

# A new input has no old revision.
jq '.nodes.root.inputs.extra = "extra" | .nodes.extra = {locked: {type: "github", owner: "o", repo: "r", rev: "1234567890"}}' \
  "$dir/new" >"$dir/new2"
"$(dirname "$0")/lock-diff.sh" "$dir/new" "$dir/new2" | grep -qx 'extra - 1234567 https://github.com/o/r/commit/1234567890'

# Against an empty lock every input is new: check-darwin.sh lists all inputs this way.
echo '{"root": "root", "nodes": {"root": {"inputs": {}}}}' >"$dir/empty"
[[ $("$(dirname "$0")/lock-diff.sh" "$dir/empty" "$dir/new" | wc -l) -eq 4 ]] || {
  echo "empty lock: want all 4 inputs" >&2
  exit 1
}
echo ok
