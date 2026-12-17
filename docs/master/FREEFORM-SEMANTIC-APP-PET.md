# Freeform App Pet: semantic intent and verified drawing

Status: owner-directed design, 2026-12-16. Implementation is queued, not shipped.
Code baseline for observations: integration commit `3f534af4`. No Freeform runtime result is claimed.

## User outcome

With a Freeform board in front, asking DoraX for a simple visual produces a board item, not
instructions masquerading as completed work. The user does not need to know which menu, pack,
provider or wording makes it happen. Default to a previewable simple illustration, not an
architectural floor plan or a realistic rendering; resolve genuine ambiguity with one question.

## Semantic routing is the contract

**No exact-word hits required for natural-language routing.** Don't add a `draw` keyword or a
Freeform-only synonym list and call the intent problem solved. Derive a typed intent from the
meaning of the whole turn, the active App Pet, the current board/selection, and any pending
confirmation. Include the requested outcome, target, read-versus-change effect, output form
and constraints. Use the existing intent/plan layer, not an independent agent or prompt loop.

- Keep explicit named commands, IDs and hotkeys deterministic *after* intent is known. Exact
  menu titles can identify a real control; they must not decide whether a request is a write
  or which unrelated route to execute. Keyword data may help shortlist candidates, never
  authorize a change or veto a valid paraphrase.
- Rank matching, available, authorized capabilities by **outcome**, required arguments, scope,
  invasiveness and independent verification. Prefer a previously verified workflow or a
  native/registered action; consider an enabled adapter/pack/connection, a documented app
  automation route or AX/menu route where it can actually complete the goal. Escalate to
  window-scoped pixels only when structured evidence is insufficient. A menu named “Insert
  Shape” is a primitive, not proof the system can produce a house.
- A planner/provider proposes a bounded, typed action or a small validated drawing description;
  DoraX authorizes, executes and verifies. If confidence is low, present a preview or ask a
  targeted question. Never widen access, force a cloud route, run an arbitrary script, or
  treat a model claim as evidence. Preserve the read-only path for informational questions,
  negatives and quoted instructions.
- Run deterministic assertions for permitted outcomes, not for particular wording. Test
  paraphrases and contrast pairs; examples below are tests, not production triggers.

## First Freeform workflow

1. Bind to the active Freeform board and window, not the largest window for its bundle.
   If multiple destinations remain plausible, ask which board. Pause if the board/window
   changes, the session expires or the user takes over.
2. Generate a small validated shape scene (roof, walls, windows, door) and render it locally
   to a preview and an importable image. Reuse the artifact preview path where appropriate.
   Do not send live board pixels or content off-device by default. If an optional provider
   cannot see or use the needed tools, use a local route where available rather than
   skipping approvals or claiming provider support.
3. Use a supported Freeform insertion path on that board after the existing approval checks.
   Insert once. Verify an independently visible new item that matches the rendered artifact
   on the same board. A successful key event, an unrelated pixel change, or the preview alone
   is not success. Show “Added as one image” only after read-back; otherwise preserve the
   preview, report exactly what could not be verified, and avoid a blind retry/duplicate.
4. If the user asks for independently editable pieces, use a verified path for native shapes.
   If that's unavailable, offer the flat image as an explicitly different option instead of
   claiming editable shapes. No private Freeform database writes.

Apple documents image insertion and native shapes:
[Add images](https://support.apple.com/en-gb/guide/freeform/frfma66848a4/5.0/mac/27) ·
[Add shapes and lines](https://support.apple.com/guide/freeform/add-a-shape-or-line-frfm8479c716/mac).

## Delivery sequence and acceptance

- **#73 P3 (active):** Prove one visual action on one disposable window, with before/after
  evidence and a negative case for stale targets or target loss. Keep captures window-scoped,
  transient and explicit. Do not add a Freeform feature lane while #73 is active.
- **Freeform follow-up (queued):** Implement semantic canvas intent plus preview → insert
  once → verify on a disposable Freeform board. Test “draw a home for me”, “sketch a little
  house here”, and “could you put a simple cottage on this board?” as equivalent outcomes;
  “how do I draw a house?”, “don't add anything yet”, and “make each part editable” must
  resolve to explanation, preview-only/no board mutation, and editable output respectively.
  Also test two boards, board switch within a window, lost permission, unverified insert,
  first-use approval, no duplicate on retry, and manual placement fallback.
- Preserve the landed #71/P2 observation: an unverified action is not Done. Earlier real
  file-move and canvas checks remain unverified; do not promote them based on this design.

Current code anchors: `DockCore+AIChat.swift:2428–2466` (scope and task plan),
`FrontmostAppTaskPlan.swift:154–172,245–255` (intent/tool exposure),
`ChatRouteResolver.swift:270–316,433–565` (current literal heuristics and candidates),
`ComputerUseTool.swift:26–36` (live menu fallback), and
`ComputerUseAXTools.swift:236–288` / `ComputerUseVision.swift:34–81` (AX and OCR fallback).
A Freeform adapter shown as an example in Settings is not a shipped renderer or capability.
