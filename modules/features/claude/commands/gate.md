---
description: Milestone gate on main once its beans have landed - checks, diagrams from the code as built, decisions, risk, complexity and a whole-subsystem deletion pass, published as a report page for the owner
argument-hint: '<milestone-id> [base-ref]'
---

The milestone gate. Run it on main once nothing under the milestone is in
flight or ready. Its output is the only thing the owner reviews.

Raw arguments: `$ARGUMENTS`

`<BASE>`: the given ref, else tag `<milestone>-start`, else the parent of the
oldest main commit whose `Refs:` names a bean under the milestone. `<HEAD>`:
main now. Tag it `<milestone>-gate-<n>`.

1. Checks on main. A check whose tooling does not exist yet is listed as
   missing, not skipped silently.
   - `~/.claude/scripts/claude-bean gates`.
   - Mutation testing does not run here or block the gate; its survivors
     become tasks.
   - Each fuzz target for a few minutes, determinism and round-trip tests,
     the bench against the documented budget, when the repo has them.
2. Diagrams, from the code as built, not from the design doc, so the owner
   can spot drift:
   - Mermaid module dependency graph.
   - Mermaid `stateDiagram-v2` for every state machine added or changed.
   - Flows where ordering matters: each has a pure core state machine with an
     exhaustive state test; report a flow that does not. TLA+ for the
     concurrent ones (the `statechart` skill where the repo has it). Report
     each bug path, and replay it as a test before calling it real.
3. Screens, for a repo with a UI: a PNG of every screen touched, from the
   repo's screenshot recipe, plus any text snapshots.
4. Decisions:
   - Open `decision` beans: question, options, recommendation.
   - Calls agents made (`## Decisions` in completed beans): one line each, so
     the owner can overturn any of them.
   - `needs-owner` beans: what blocked, and what would unblock.
5. Prevention filed this milestone, and `recurring:` classes in `## Review`
   sections that only appeared once.
6. Risk: hunks in `<BASE>..<HEAD>` matching `.claude/risk.md`, one line each.
7. Doc drift: where the code differs from the design or architecture docs,
   with a recommendation to change the code or the doc.
8. Try it: the commands to exercise the milestone's new behavior.
9. Complexity: `just complexity <BASE> <HEAD>` when it exists, else `git
   diff --stat <BASE> <HEAD>` per area. Name each area whose growth outruns
   the features it delivered.
10. Deletion pass. Per-bean reviews see one diff; this sees each whole
    subsystem. One fresh read-only agent per subsystem (as ARCHITECTURE.md
    divides the code, else the top-level source dirs; about six), reading the
    code at `<HEAD>` in full with the lens of `Simplify` in `~/.claude/agents/coder.md`. Each hunts for:
    - traits or interfaces with one impl, generics with one instantiation,
      options never varied;
    - wrappers that add nothing, dead public items;
    - helpers duplicated across beans, parallel shapes of the same data;
    - work done twice.

    Every finding gives `file:line`, what replaces it, lines saved, risk and
    grep evidence. Check the evidence before keeping a finding. Behavior the
    design asks for is not a finding. A finding that rewrites a test,
    reverses a recorded call, or removes something a design or skill names
    is a ruling. The rest are recommended as one cleanup task per subsystem.
11. Executive summary: a second private Artifact page that keeps the owner's
    model of the system current. Concise, every number sourced:
    - headline finding and key figures;
    - where the code went, from step 9;
    - what was built, for a user and for the next agent;
    - architecture added or changed: Mermaid diagrams of new or changed
      modules, data flows, sequences and states, new parts in the accent
      color, plus a table of each part's key types and its bean;
    - the boundaries and what enforces each one;
    - how it was built: a timeline with incidents;
    - how quality was kept: what each check layer caught, and prevention;
    - decisions: the owner's, and the agents' calls worth knowing;
    - what carried forward, and what the page cannot tell.

    Build it from the run logs (`.claude/runs/`), the completed beans and git
    between `<BASE>` and `<HEAD>`.

Both pages draw Mermaid through the artifact site, which sizes labels in the
body font before web fonts load. So:
- keep `body` on a system font stack and put display fonts on the sections;
- zero `p` margins inside diagrams;
- write no `::` in state-diagram labels.

Render both pages headless and read the PNGs before publishing.

Publish the report as a private Artifact page (diagrams rendered, screenshots
inline) first, then the executive summary, which links to it. In the reply,
give both links and every decision with its recommendation, then end with
`needs input:` naming the rulings required. Rulings become beans under the
milestone, run through `/implement` → `/review-gauntlet` → `/land`, then
gate again; a gate with no open decisions is the owner's close.
