#!/usr/bin/env bash
# activate-settings <managed.json> [target]: merge the managed top-level keys into the target
# (default ~/.claude/settings.json), keeping every other key the app wrote.
set -euo pipefail

f=${2:-$HOME/.claude/settings.json}
mkdir -p "$(dirname "$f")"
[ -s "$f" ] || echo '{}' >"$f"
jq --slurpfile m "$1" '. + $m[0]' "$f" >"$f.tmp"
mv "$f.tmp" "$f"
