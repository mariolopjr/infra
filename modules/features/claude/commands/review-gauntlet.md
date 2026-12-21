---
description: Cold-review code-complete beans one at a time, a fresh agent per bean in its worktree running code-review and simplify with fixes plus a Definition-of-done and over-engineering check, then hand them to /land
argument-hint: '<bean-id...> | --ready'
---

Review each bean `/implement` finished, so `/land` can take it. Never
implements, never lands.

Raw arguments: `$ARGUMENTS`

## 1. Resolve

- Bean ids given: use them. `--ready`: `beans list -s in-progress -t task`
  with a worktree at `.claude/worktrees/<id>`.
- `<WT>` = `~/.claude/scripts/claude-bean check <id>`: the worktree, on
  `task/<id>`, clean, with commits over its base. Fails: skip the bean with
  its message.
- `<BASE>` = `~/.claude/scripts/claude-bean base <id>`. Exit 3, two diverged
  candidate bases: skip the bean and ask.
- Run log: `~/.claude/scripts/claude-bean runlog <id>`. One line per event
  (launched, reviewed with its `recurring:` classes, failed, prevention
  filed). It survives summarization; read it to resume.

## 2. Review

One bean at a time, bottom-up by `<BASE>`: parallel builds starve each other,
and one review at a time is easier to follow. Per bean, one fresh background
`Agent` (`general-purpose`, effort `high`) with the prompt below. It gets the
bean id and worktree, never the implementer's report.

> Cold review of bean `<id>` in the worktree `<WT>` (branch `task/<id>`,
> base `<BASE>`). You did not write this code. You get no implementer notes,
> on purpose. `cd <WT>` before any command. An empty `git diff
> <BASE>...HEAD` means the wrong directory, not nothing to review: stop and
> say so.
>
> 1. Read the bean (`Done when`, `Tests:`, Definition of done, `## Test
>    changes`), then `git diff <BASE>...HEAD`.
> 2. Run the `code-review` skill at `high` on `task/<id>` with `--fix`, then
>    the `simplify` skill. Then check the diff yourself for:
>    - each Definition-of-done box delivered and proven by a test that fails
>      without the code, not a restatement of it;
>    - each changed or removed existing test has a `## Test changes` row with
>      a reason from `/implement`'s list. One without: `status: blocked`;
>    - the repo's CLAUDE.md or AGENTS.md code rules and `.claude/rules/` for
>      the code touched;
>    - over-engineering: stubs, speculative traits, generics or config, dead
>      code, comment noise. Delete them.
> 3. Keep fixes that change correctness, prove the Definition of done, or
>    remove complexity. Decline style preferences, hypotheticals, new
>    features, and new abstractions. Never weaken an existing test.
> 4. The gates pass: `~/.claude/scripts/claude-bean gates`.
>    Commit as `fix(<scope>): ...` or `refactor(<scope>): ...`. Never amend,
>    rebase or squash. Never run `beans` or edit `.beans/`.
>
> Final message, at most 15 lines:
> - `status: ready` or `status: blocked: <why>`
> - `subject:` a Conventional Commits subject for the squash, naming what the bean delivers
> - `fixed:` one line each
> - `declined:` one line each, with the reason
> - `recurring:` issue classes worth preventing, as `<class>: <lint | test | rule>`
> - `verify:` the result

No result: relaunch once. A second failure, or `blocked`: tag the bean
`needs-owner`, add a `## Blocked` note, leave the worktree, go on.

## 3. Record

Per reviewed bean, in `<repo>`, never in `<WT>`:

1. Re-run the gates yourself: `~/.claude/scripts/claude-bean gates <WT>`.
   Never reuse the agent's numbers.
   Red: the bean is blocked as in §2.
2. Append the reply to the bean as `## Review` (`beans update <id>
   --body-append -`). `/land` reads it.
3. Prevention: a `recurring:` class that shows up a second time in the run
   log, and no open `prevention` bean covers (`beans list --tag prevention`):
   `beans create --json "<guard>" -t task --tag prevention -s todo -d -` with
   a body in `/plan`'s task shape, the guard on the first rung that holds:
   lint, test, `just` check, `.claude/rules/` line. A guard that belongs in
   every repo goes under Needs you with the dotfiles file it belongs in.

## 4. Output

```
| bean | base | fixed | declined | verify |
|------|------|-------|----------|--------|
| <id> | main | 2 | 1 | test 142/142, lint ok |

Next: /land <ready ids>
Prevention: <new bean ids>

Needs you:
- <id>: <blocked reason>
```
