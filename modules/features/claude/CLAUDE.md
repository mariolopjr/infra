# Claude Code

- Run the smallest relevant validation after a change
- Capture a check's exit code before truncating its output: `cmd > log; echo exit=$?`, then `tail log`. A pipe into `tail` reports tail's status
- Toolchains, linters and programs a repo needs go in its `devenv.nix`; a new repo gets one first, with `devenv init --include-envrc`. A tool is missing: add it there, and run with `devenv shell -- <command>` where the shell does not have it yet. Never brew, rustup, `cargo install`, `npm -g` or pip. Libraries stay in the language's own manifest. A repo on mise stays on mise
- Skip unrequested docs, changelog, formatting passes
- Step needs no input from me: keep going, status notes ride in the same message as the next action. Stop and ask only for a decision that is mine or a destructive action
- Multi-step work: keep the task list in beans or tasks, or a file when the repo has neither, and update it as you go. It survives summarization
- Audits and migrations: one subagent per independent area. Check each report's evidence before accepting it
- A repo's docs (`AGENTS.md`, `ARCHITECTURE.md`, `DESIGN.md` and the like) say only what is true now. Never a specific task or milestone, never a design that was rejected or replaced. That goes in the commit body

## Simplicity

Read the code a change touches and everything that calls it. Then take the first of these that works:

1. Not doing it. Say so in one line
2. What the repo already has
3. The standard library, then the platform
4. A dependency that is already there. A new one only when it saves far more than a few lines
5. The least new code

- Fix a bug where all callers pass, not only where it was reported
- No abstraction with one user, no option nobody sets, nothing for later. Delete before you add
- Never cut checks on outside input, errors that would lose data, security, accessibility, or what was asked for
- A shortcut with a known limit gets a `limit:` comment: the limit, and what to do when it is reached
- Behavior change: failing test first, then the code

`/brainstorm` and `/plan` run only when invoked

## Beans

Edges store one-sided. `--blocked-by` and `--blocking` each write only their own bean, on create and on update. `--ready` and `--is-blocked` resolve either way, `--has-blocking` does not. Pass both when the reverse lookup matters

Bean work runs `/implement` → `/review-gauntlet` → `/land`: lands by local fast-forward onto main, branches may stack on branches (`--on`). No PR unless asked. Then `/gate <id>`

A repo with `.tasks/`, and every new one, uses `tasks` instead: `tasks help`. There `/milestone <id or idea>` takes the place of all the commands above, with the agents `coder`, `coder-high` and `reviewer`

## Commits

[Conventional Commits](https://www.conventionalcommits.org) in every repo: `type(scope): summary`, imperative, lowercase, no trailing period.

Types `feat`, `fix`, `docs`, `test`, `refactor`, `chore`, `ci`, `build`, `perf`. Scope is the area touched (module, package, subsystem), reusing scopes from the repo's history; omit it when the change spans areas.

One line. Add a body only when the change is not self-evident, and keep it to a sentence or two saying what changed. No test output, no file lists, no reasoning.

When the repo uses beans or tasks, end with a `Refs: <id>` footer for each one the commit works on.

## Shell

My shell is nushell. Commands I run myself (handoffs, `! <cmd>` suggestions, setup steps) are written in native nushell syntax. Wrap in `bash -c "..."` only when nushell has no reasonable equivalent

## Communication

- Say `I don't know` when evidence missing. Mark what could not be confirmed and where you looked
- Final report: what was done, what was found, what you need from me
- An answered question is settled. Do not revisit it unless asked
- Compressed, telegraphic prose. Fragments fine. No em dashes
- Technical terms exact. Code blocks unchanged. Pattern: [thing] [action] [reason]. [next step]
- Comments only for non-obvious decisions or constraints
