#!/usr/bin/env bash
# Opens the board in a Rex server of its own, with made-up repos, and reads what it draws
# shellcheck disable=SC1010 # `done` and `do` are also commands of tasks and rex
set -euo pipefail
cd "$(dirname "$0")/.."
t=$(mktemp -d /tmp/rb.XXXXXX) # a socket path may have about 100 bytes
trap 'kill "$(cat "$t/pid")" 2>/dev/null || true; rm -rf "$t"' EXIT
export REX_SERVER="unix://$t/s" HOME="$t/home"
unset REX_BLOCK REX_SESSION
mkdir -p "$t/cfg/board" "$HOME/Code"/{land,done,broken/.tasks,plain}
sed "s|@tasks@|$(readlink -f "$(command -v tasks)")|" board/block.lua >"$t/cfg/board/block.lua"
cp init.lua "$t/cfg/init.lua"

new() { (cd "$HOME/Code/$1" && shift && tasks create "$@"); }
for repo in land done broken; do git init -q "$HOME/Code/$repo"; done
milestone=$(new land "A living land" -t milestone)
epic=$(new land "The land" -t epic --parent "$milestone")
rivers=$(new land "Rivers" --parent "$epic" -d "Water flows down")
new land "Boats" --parent "$epic" --blocked-by "$rivers" >/dev/null
finished=$(new land "Hills" --parent "$epic")
running=$(new land "Roads" --parent "$epic")
new land "Loose bug" -t bug >/dev/null
(cd "$HOME/Code/land" && tasks done "$finished" && tasks start "$running") >/dev/null
over=$(new done "Nothing left" -t milestone)
part=$(new done "Its task" --parent "$over")
(cd "$HOME/Code/done" && tasks done "$part") >/dev/null
echo broken >"$HOME/Code/broken/.tasks/x--y.md"

rex server run --listen "$REX_SERVER" --state-dir "$t/state" --restore=false --config "$t/cfg/init.lua" >"$t/log" 2>&1 &
echo $! >"$t/pid"
r() { rex --autostart=false "$@"; }
for _ in $(seq 50); do if r ls >/dev/null 2>&1; then break; fi; sleep 0.1; done
session=$(r new test --json | jq -r .session_id)
r do tasks -s "$session" >/dev/null
block=$(r block ls -s "$session" --json | jq -r '.. | objects | select((.flavor? // "") == "local.board.pane") | .block_id // .id' | head -1)

shows() { # waits until the board shows the text
  for _ in $(seq 80); do r capture -b "$block" | grep -qF -- "$1" && { echo "ok   $1"; return; }; sleep 0.1; done
  echo "FAIL $1"; r capture -b "$block"; grep -i callback "$t/log" | tail -3; exit 1
}
shows_not() { if r capture -b "$block" | grep -qF -- "$1"; then echo "FAIL still shows: $1"; r capture -b "$block"; exit 1; else echo "ok   not: $1"; fi; }
key() { r send-key -b "$block" "$1"; }

key k # nothing draws a block that nobody looks at
shows "land  A living land"
shows "1/4 +1"
shows "▶ Roads"
shows "○ Rivers"
shows "land  other tasks"
shows_not "Boats"
shows_not "Nothing left"
key j; key j; key enter
shows "Water flows down"
key esc
(cd "$HOME/Code/land" && tasks done "$running" "$rivers") >/dev/null
shows "3/4"
shows "○ Boats"
shows_not "Roads"
