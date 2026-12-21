---
description: Run a planned milestone end to end with no owner input - each ready task through /implement, /review-gauntlet and /land one at a time, then /gate for the owner
argument-hint: <milestone-id>
disable-model-invocation: true
---

Milestone: `$ARGUMENTS`

You are the coordinator. You run in the main checkout on `main` and never
write product code. `/implement`, `/review-gauntlet` and `/land` do the work
and their agents run in the background; you schedule and report.

## Start

- `beans show --json <id>`. No tasks under it: stop and point to `/plan <id>`.
- Open `decision` beans the owner has ruled on since the last gate: turn each
  ruling into a task (`/plan`'s task shape) under an epic named `Gate
  rulings`, then run them like any other task.
- `git tag <id>-start` if it does not exist; `/gate` diffs against it.
- Set the milestone `in-progress`. Commit bean-only changes on main as
  `chore(beans): ...`.
- Run log: `~/.claude/scripts/claude-bean runlog <id>`, one line per event (launched, reviewed,
  failed, prevention filed, landed). `/review-gauntlet` and `/land` append
  their own lines. It survives summarization; read it to resume.

## Schedule

One task at a time: when the last one lands, start the next ready one.
Parallel builds starve each other, and one task at a time is easier to
review.

- Ready: `~/.claude/scripts/claude-bean ready <milestone>`, oldest first:
  tasks under it, `todo`, unblocked up the parent chain, no worktree. Take
  the first.
- Per task: `/implement <task>`, then `/review-gauntlet <task>`, then `/land
  <task>`. Each is done when it reports; the next starts only on a pass.
- A step that fails or stops: retry it once with the reason. A second
  failure: tag the bean `needs-owner`, add a `## Blocked` note, leave the
  worktree, and continue with other work. Dependents wait.

Agents never wait on the owner. Product or taste forks become `decision`
beans (`-s draft --tag decision --parent <milestone>`, options and a
recommendation) and work continues on the recommendation; reversible calls
are made and recorded in the bean's `## Decisions`.

## End

When nothing is in flight and nothing is ready, run `/gate <id>`. The owner
rules on its report. A follow-up `/milestone <id>` turns the rulings into
tasks and runs them; a gate with no open decisions is the owner's close.

## Close

After the owner's close, clean the milestone's beans so agents never read
stale plans:

- Find every reference to the milestone's descendant beans in the remaining
  beans (`blocked_by` edges and body text). Replace each with the
  information it carried (a code path, a rule stated inline). A bean in a
  live worktree is fixed there by its agent, not on main.
- `beans delete -f <id>...` every epic, task, bug and decision bean under the
  milestone.
- Rewrite the milestone bean to a closing line plus a short `## Built` list
  that points at code areas. No rulings: they live in code, tests, the docs
  or open beans.
- Commit as `chore(beans): delete the <milestone> task beans` with `Refs:
  <milestone>`.
