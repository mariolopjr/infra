#!/usr/bin/env bash
# infra-term LABEL COMMAND...: runs COMMAND in a new LABEL tab in Rex.app, or Terminal.app when Rex is unreachable.
set -euo pipefail
label=$1
shift
rex=$HOME/.local/bin/rex
infra=$HOME/.config/infra

rex_tab() {
  [[ -x $rex ]] || return 1
  # Outside a Rex pane the CLI won't guess between sessions, and only the app knows which one it
  # shows (asking it needs Remote Control). ponytail: first listed session, the app's if that matters.
  local session
  session=$("$rex" ls -q --short=false | head -1) || return 1
  if [[ -n $session ]]; then
    "$rex" window new -s "$session" "$label" -c "$infra" --keep-open -- "$@" >/dev/null
  else
    "$rex" new infra -c "$infra" --window "$label" --keep-open -- "$@" >/dev/null
  fi
}

if rex_tab "$@"; then
  open -a Rex
else
  script=$(mktemp --suffix=.command) # Terminal.app runs .command files
  printf '#!/bin/sh\ncd %q\n%s\n' "$infra" "$(printf '%q ' "$@")" >"$script"
  chmod +x "$script"
  open -a Terminal "$script"
fi
