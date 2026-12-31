#!/usr/bin/env bash
# Check the model Splash serves: speed and memory, 50 tool calls through pi, then the coding tasks in
# code-tasks/ (3 tries each, RUNS to change). Appends to results.jsonl and coding-runs.jsonl in
# modules/features/local-llm to compare models, quants and Macs. Takes about 4 hours on an M1 Pro.
# Usage: local-model-check.sh [extra pi args]
set -euo pipefail
cd "$(dirname "$0")/.."

speed=$(scripts/model-bench.py | tee /dev/stderr)
tools=$(scripts/pi-tool-check.sh "$@" | tee /dev/stderr | tail -1) || true
jq -nc --arg date "$(date +%F)" --arg mac "$(sysctl -n machdep.cpu.brand_string), $(($(sysctl -n hw.memsize) >> 30)) GB" \
  --arg speed "$speed" --arg tools "$tools" '{$date, $mac, speed: ($speed | split("\n")), $tools}' |
  tee -a modules/features/local-llm/results.jsonl
scripts/pi-code-check.py --runs "${RUNS:-3}" "$@"
