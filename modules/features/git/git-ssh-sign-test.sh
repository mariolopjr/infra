#!/usr/bin/env bash
# Checks git-ssh-sign swaps a stale SSH_AUTH_SOCK for the live agent and keeps a live one.
set -euo pipefail
d=$(mktemp -d); trap 'rm -rf "$d"' EXIT
mkdir "$d/bin"
python3 -c "import socket,sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])" "$d/agent"
printf '#!/bin/sh\necho %s\n' "$d/agent" > "$d/bin/launchctl"
# shellcheck disable=SC2016 # expands inside the stub
printf '#!/bin/sh\necho "$SSH_AUTH_SOCK"\n' > "$d/bin/ssh-keygen"
chmod +x "$d/bin/"*
run() { SSH_AUTH_SOCK=$1 PATH="$d/bin:$PATH" bash "$(dirname "$0")/git-ssh-sign.sh"; }

[ "$(run /nonexistent/agent.123)" = "$d/agent" ] || { echo "stale sock not replaced"; exit 1; }
[ "$(run "")" = "$d/agent" ] || { echo "empty sock not replaced"; exit 1; }
python3 -c "import socket,sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])" "$d/live"
[ "$(run "$d/live")" = "$d/live" ] || { echo "live sock overridden"; exit 1; }
echo ok
