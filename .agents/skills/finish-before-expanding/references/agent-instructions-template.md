# Block to append to AGENTS.md / CLAUDE.md / CODEX.md

When the user asks to make "finish before expanding" a persistent project
rule, append this block (adjust wording minimally if the project already has
a similar convention — don't duplicate an existing rule, extend it instead).

```markdown
## Finish the started task before taking the next one

Work in this repo is sequenced deliberately, and the sequence is the user's.

When a task or feature is underway and the user asks for something else — a new
feature, another bug, a question that turns into work — **finish the current
task first**, then take the new one. Say plainly that the new item is queued and
where it sits in the order; do not silently drop it, and do not abandon what is
half-built to chase it. A half-finished feature is worse than an unstarted one:
it looks done from the outside and nobody knows what it left behind.

The exception is the user saying to switch, or the new item making the current
task pointless. A defect found *inside* the current task is part of it and gets
fixed on the spot.

Keep the agreed order visible. When the plan is a numbered sequence, name the
task being worked on and what comes next, so the user can reorder deliberately
rather than by accident.
```

If the project has a live, numbered plan (e.g. a roadmap doc), also keep an
up-to-date snapshot of the sequence near this rule, e.g.:

```markdown
### The current sequence (<date>)

`<path to the plan doc, if one exists>`

1. ✅ Task 1 — <done>
2. ✅ Task 2 — <done>
3. Task 3 — <in progress>
4. Task 4 — <queued>
```

Update the checkmarks and the "in progress" pointer as work completes —
don't let this snapshot go stale.
