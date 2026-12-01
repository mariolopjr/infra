#!/usr/bin/env bash
# Lists the root flake inputs whose lock changed between two flake.lock files:
# `name old new url`, short revisions (narHash when there is no rev), url `-` when unknown.
set -euo pipefail
jq -r --slurpfile old "$1" '
  def nodes($l): $l.nodes[$l.root].inputs | to_entries | sort_by(.key)
    | map(select(.value | type == "string") | {key, value: $l.nodes[.value].locked});
  def short: if . == null then "-" else (.rev // (.narHash | ltrimstr("sha256-")))[:7] end;
  (nodes($old[0]) | from_entries) as $o
  | nodes(.)[]
  | select(.value != null and .value != $o[.key])
  | .value as $n | $o[.key] as $p
  | [.key, ($p | short), ($n | short),
     if $n.type != "github" then "-"
     elif $p.rev then "https://github.com/\($n.owner)/\($n.repo)/compare/\($p.rev)...\($n.rev)"
     else "https://github.com/\($n.owner)/\($n.repo)/commit/\($n.rev)" end]
  | join(" ")
' "$2"
