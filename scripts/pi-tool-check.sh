#!/usr/bin/env bash
# Have pi's default model make at least 50 tool calls on throwaway files. Passes when at least 96%
# were well formed (48 of 50) and the files ended up right in at least 9 of 10 tasks.
# Usage: pi-tool-check.sh [extra pi args]
set -euo pipefail

agent=${PI_CODING_AGENT_DIR:-$HOME/.pi/agent}
work=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$work"' EXIT
mkdir "$work/agent" "$work/tmp"
cp -L "$agent/models.json" "$agent/settings.json" "$work/agent/"
export PI_CODING_AGENT_DIR=$work/agent TMPDIR=$work/tmp XDG_CACHE_HOME=$work/tmp

calls=0 bad=0 right=0 tasks=0
while ((calls < 50 && tasks < 20)); do
  tasks=$((tasks + 1))
  d=$work/$tasks n=$((RANDOM % 900 + 100)) rows=$((RANDOM % 20 + 5))
  mkdir "$d"
  echo "The order number is $n." >"$d/notes.txt"
  printf '{\n  "host": "localhost",\n  "port": 3000,\n  "debug": false\n}\n' >"$d/config.json"
  seq "$rows" >"$d/data.csv"
  prompt='Do these steps in order, one tool call each:
1. Read notes.txt.
2. Write order.txt containing only the order number.
3. Edit config.json: change the port to 4000 and leave the rest alone.
4. Run a bash command that counts the lines of data.csv.
5. Write count.txt containing only that count.
Then reply "done".'
  # The model's commands can only write inside the work folder.
  (cd "$d" && sandbox-exec -D WORK="$work" -p '(version 1)(allow default)(deny file-write*)
    (allow file-write* (subpath (param "WORK")) (subpath "/dev"))' \
    pi --mode json --no-session --offline --no-extensions "$@" "$prompt" </dev/null >"$d.jsonl") || true

  c=$(jq -s '[.[] | select(.type == "tool_execution_end")] | length' "$d.jsonl")
  # Rejected calls, and calls that leaked into the reply as text
  b=$(jq -s '[.[] | if .type == "tool_execution_end" and .isError then .result.content[0].text // "" | select(test("^Validation failed|^Tool .* not found"))
    elif .type == "message_end" and .message.role == "assistant" then .message.content[] | select(.type == "text" and (.text | test("<tool_call>|<function=")))
    else empty end] | length' "$d.jsonl")
  ok=0
  if [ "$(tr -d '[:space:]' <"$d/order.txt")" = "$n" ] && [ "$(tr -d '[:space:]' <"$d/count.txt")" = "$rows" ] &&
    jq -e '. == {host: "localhost", port: 4000, debug: false}' "$d/config.json" >/dev/null; then ok=1; fi 2>/dev/null
  calls=$((calls + c)) bad=$((bad + b)) right=$((right + ok))
  echo "task $tasks: $c calls, $b malformed, files $([ $ok = 1 ] && echo right || echo WRONG)"
  if [ $ok = 0 ]; then # show what it did instead
    jq -c 'select(.type == "message_end" and .message.role == "assistant") | .message | {stopReason, errorMessage, content}' "$d.jsonl"
    if jq -e 'select(.message.errorMessage)' "$d.jsonl" >/dev/null; then break; fi
  fi
done
echo "$((calls - bad))/$calls calls valid, $right/$tasks tasks right"
((calls >= 50 && bad * 25 <= calls && right * 10 >= tasks * 9))
