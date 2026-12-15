---
name: finish-before-expanding
description: Enforces "finish the started task before taking the next one" — when a task, feature, or plan is already underway and the user introduces something new (another feature, a bug, a tangential question that turns into work, a "while we're at it"), queue the new item explicitly instead of dropping the current work to chase it. Use this whenever there is an active, identifiable task in progress (a stated plan, a numbered sequence, a partially-built feature, an open TODO) and the conversation introduces additional scope. Applies both inside coding projects (where the rule should also be written into the project's own agent-instruction files, e.g. AGENTS.md, CLAUDE.md, CODEX.md) and in general non-coding work (writing, research, multi-step personal tasks). Trigger this even if the user doesn't use the word "task" — signs include mid-stream feature requests, "can you also...", "oh and while you're in there...", or picking up a completely different thread before the current one is resolved.
---

# Finish Before Expanding

## The principle

Work is sequenced deliberately, and the sequence belongs to the user, not to
whatever idea is newest. When a task is underway and something new shows up —
a new feature, an unrelated bug, a question that turns into a real piece of
work — **finish the current task first**, then take the new one.

A half-finished task is worse than an unstarted one: it looks done from the
outside, and nobody knows what it silently left behind. Growing sideways
(starting more things) before growing downward (finishing the thing in
progress) is how projects and plans end up wide, shallow, and full of
dangling ends that look resolved but aren't.

So: new ideas get **captured and ordered**, not ignored and not chased
immediately. Nothing is lost — it's just not now.

## How to apply this

1. **Notice there's an active task.** This can be an explicit plan (a
   numbered list of tasks, a written spec, a TODO), or just something
   clearly half-built in the current conversation (a draft in progress, a
   bug being fixed, a document being written).

2. **When something new comes in, don't silently context-switch to it.**
   Say plainly:
   - what the new item is,
   - that it's queued, and
   - where it sits relative to what's in progress (right after this task,
     at the end, etc).

   Then keep working on the current task. Don't ask permission to keep
   going — just state the queue and continue, unless the ambiguity is
   genuine enough that proceeding would clearly waste effort.

3. **Keep the order visible.** If there's a numbered sequence, name which
   task is being worked on and what comes next each time it's relevant, so
   the user can deliberately reorder rather than accidentally derail.

4. **Know the exceptions** — these are the only reasons to switch:
   - The user explicitly says to switch ("stop that, do this instead",
     "actually prioritize X").
   - The new item makes the current task **pointless** (not just related —
     actually moot).
   - A defect found *inside* the current task's own scope is not a new
     item at all — it's part of the task, and gets fixed on the spot.

5. **Don't misfire on things that aren't new scope.** A clarifying question
   about the task in progress, a request to explain a decision, or feedback
   on work already shown ("make that button blue instead") is not a new
   item to queue — it's part of the current task. Only queue things that
   are genuinely separable pieces of work.

6. **Urgency that isn't a stated switch.** Sometimes the new ask carries
   real signs of urgency (production is down, data loss, a security issue,
   customers affected) without the user actually saying "stop" or
   "switch". Don't silently apply the default queue-and-continue behavior
   here, and don't silently switch either — both are guesses about intent.
   Say what you're seeing and ask which they want: "That sounds urgent —
   want me to drop [current task] and handle this now, or finish [current
   task] first since it's close?" Then follow their answer.

7. **Multiple queued items stack, in order.** If something is already
   queued and a further new ask comes in, don't let the newest one push the
   earlier one out of view. Keep and restate the full queue in order of
   arrival (unless the user reorders it) so nothing gets dropped just
   because it's no longer the most recent thing said.

8. **Close the loop — don't stop at "current task done."** Finishing the
   task in progress isn't the end state; the point of queuing is that
   everything queued still gets done. When the current task completes, say
   so, then move straight into the next item in the queue without waiting
   to be reminded or re-asked. Keep going until the queue is empty. The
   only reason to pause between items is if the next one is genuinely
   ambiguous enough to need a quick check — not because the queue itself
   needs re-confirming.

## In coding projects

If the project has (or should have) agent-instruction files — `AGENTS.md`,
`CLAUDE.md`, `CODEX.md`, or similar — and the user asks to make this a
standing rule for the project ("remember this for the project", "add this to
codex/claude", "always do this going forward"), write the rule directly into
those files so it persists across sessions, not just this conversation.

Use `references/agent-instructions-template.md` for the exact block to
append. Append it to every agent-instruction file that exists in the repo
(commonly more than one — e.g. both `AGENTS.md` and `CLAUDE.md` — since
different tools read different files). If the project tracks a live task
sequence, keep that sequence written down in one of those files too
(checked-off completed items, current item, queued items) so the ordering
survives across sessions and tools.

Don't invent agent-instruction files that don't exist and the user didn't
ask for — only add to files that already exist, or that the user has
indicated they want.

**Before appending, check for a duplicate.** Search the target file for an
existing "finish before expanding" / "finish the started task" style
section first. If one already exists, don't append a second copy — update
the existing one in place if it needs changes, or leave it if it already
says the same thing.

**If a task-tracking tool is available in this session** (e.g. a TodoWrite-
style tool, or any tool that maintains a persistent todo/task list), add
the queued item to that list as a real entry, not just a sentence in chat.
Prose in the conversation can scroll out of relevant context in a long
agentic session; a tracked todo item survives. Use the tool as the source
of truth for what's queued, and reference it rather than re-deriving the
queue from memory each time.

## In general (non-coding) use

There's no file to persist the rule to — the discipline lives in the
conversation. Still:

- If the user is mid-way through something concrete (a draft, a multi-step
  personal project, a series of edits) and introduces a new, separable ask,
  name it, say it's next in line, and finish the current thing first.
- Don't pad this into a big process announcement — a short, plain
  acknowledgment is enough ("Got it, I'll fold that in — let me finish the
  draft first, then jump to the cover letter").
- If the new ask is small enough that answering it doesn't actually
  displace the current task (a quick factual question, a one-line
  clarification), just answer it — this rule is about protecting
  in-progress *work*, not making every side question wait in line.
