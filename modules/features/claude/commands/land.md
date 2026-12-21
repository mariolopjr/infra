---
description: Squash reviewed beans, rebase on main, run the gates, and fast-forward main locally, one commit per bean
argument-hint: '<bean-id...> | --ready'
---

Land beans `/review-gauntlet` passed. Works from any session: the bean's
`## Review` is the whole input.

Raw arguments: `$ARGUMENTS`. `--ready`: every bean whose last `## Review`
says `status: ready` and has a worktree.

Run from the main checkout on `main`. Never stash the user's work, never push
main.

## Per bean

Bottom-up: a stacked bean after its base.

1. Subject: the `subject:` line of the bean's last `## Review`, else a
   Conventional Commits subject naming what the bean delivers, not its title.
2. Body file (optional, in the scratchpad): one sentence when the change is
   not self-evident, then `Test changed: <test>: <reason>` per `## Test
   changes` row, since the squash drops the commits that carried them.
3. `~/.claude/scripts/claude-land <id> "<subject>" [body-file]`. It checks
   the review and worktree, rebases on main (a `.beans/`-only conflict takes
   main's side), runs `just verify`, squashes, closes the bean and each epic
   it finishes with `Refs:` footers, restacks child branches onto main,
   removes the worktree, branch and `refs/tdd/<id>`, and logs its own
   outcome line. Never write that line yourself.
   - Exit 0: landed. A `restack failed <child>` line: list the child under
     Needs you.
   - Exit 3, red gates: one fresh `general-purpose` agent gets the output to
     fix it in the worktree, committing; then run again. Red twice: tag the
     bean `needs-owner`, skip it.
   - Exit 1: main is untouched unless the message says otherwise; skip the
     bean with its message.

## Output

```
Landed: <id> (<n> commits squashed into <short sha>)
Restacked onto main: <child ids>

Needs you:
- <id>: <skipped and why, conflict, needs-owner>
```
