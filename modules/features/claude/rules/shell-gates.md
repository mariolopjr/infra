---
paths:
  - "justfile"
  - "scripts/**"
  - ".github/**"
---

# Shell gates

A gate must fail when its tool fails, not only when the tool finds a problem.

- Capture the tool's output and exit code first, then match: `out="$(tool)"` under `set -euo pipefail`.
- No `grep -q` at the end of a pipe, no producing tool inside `if`, no `<(...)` process substitution: each hides the tool's exit code. Matching the captured output inside `if` is fine.
- grep: only exit 1 means "no match"; exit 2 fails the gate.
