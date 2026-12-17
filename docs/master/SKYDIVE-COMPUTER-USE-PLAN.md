<!--
Synced from llmbrain document `skydive-computer-use-implementation-plan`.
llmbrain remains the planning source of truth; update both records when the accepted plan changes.
-->

# Skydive-style Computer Use — Implementation Plan

Status: accepted by the owner on 2026-12-15. This document is the approved architecture proposal. Implementation issues #70, #69, #71, #73, #74 and #72 are created in phase order, and the execution pointer is recorded in `docs/master/00-NOW.md`.

Source reviewed: [OpenAI — Meet Skydive](https://openai.com/index/meet-skydive/), published 2026-12-14.

## 1. What Skydive actually does

Skydive is a macOS desktop interface that turns typed or spoken instructions into real-time computer actions. Its defining properties are:

- continuous live video of the desktop rather than screenshot-after-each-action
- direct click, type and navigation across apps
- text, voice, drawings and annotations in an overlay
- immediate user takeover and Stop/Escape controls
- user input has priority over agent input
- review pauses before actions such as sending or permanently deleting
- media is not retained; a transcript, text screen summary or flagged action record may remain
- speed is a product feature, with cursor-speed settings and streaming audio/video

The product insight to adopt is real-time collaboration with visible control. The implementation should not copy Skydive's entire desktop model into DoraX because DoraX already has stronger app scope, native capabilities, approvals, verification and receipts.

## 2. Product decision

Context-Dock becomes a scope-aware Mac operator:

> Understand structured app state first, see pixels only when necessary, perform one bounded action at a time, yield instantly to the user, and never claim success without evidence.

Keep one Corner/Dock shell. Computer Use is a temporary operating state inside that shell, not a second window, second transcript or second agent.

The user should not choose whether the route is API, script, Accessibility or cursor. Dora chooses the safest route and explains only when permission, ambiguity or risk requires it.

## 3. Existing foundation to reuse

Do not create a second agent loop or second approval system. Reuse:

- `SurfaceFocus`, frontmost-app resolution and `FrontmostAppTaskPlan`
- `AXContextReader`, `AXMenuReader`, `ComputerUseAXTools` and `AXUIFocusHelper`
- `ComputerUseFallback`, `ScopedCommandExecutor`, `GeneralAIActionExecutor`
- `ComputerUseVision` and `ScreenCaptureService`
- `ComputerUseSession`, `ComputerUseConsentStore`, `AppAccessPolicy`, `ApprovalCenter`
- existing `VerificationStatus`, verifiers, `TaskRunStore`, receipts and trace UI
- existing app skills, App Pet profiles and learned-skill recording
- existing Corner/Notch/expanded-panel surfaces

The first engineering task is consolidation and contract repair, not adding another provider-specific computer-use implementation.

## 4. User-facing flow

### 4.1 Global Context

Global Context is the home and control plane.

It may show:

- current frontmost app
- available App Pets
- current app context
- computer-use availability
- Accessibility and Screen Recording status
- active operating session and Stop control

It must not silently start clicking in an app. A user explicitly chooses an app or asks for an action before an operating session begins.

### 4.2 General Chat

General Chat remains Mac-wide.

If the user says, “In Safari, save this page as PDF,” General Chat may borrow Safari's ability for that turn. It remains General Chat, does not load Safari Pet memory and does not permanently change scope.

A simple read should use the cheapest read route. An explicit UI action may start a bounded Computer Use session and show the target app clearly.

### 4.3 App Pet

App Pet is the preferred surface for repeated or multi-step UI work.

It may use app-scoped skills, memory and access policy. It can start a Computer Use session pinned to one app, process and window. Successful runs may be offered as app-scoped learned skills after private data and transient targets are removed.

### 4.4 Combined Chat

Combined Chat may use Computer Use only for an explicitly connected participant. Each participant keeps its own bundle id, permissions, evidence and approval trail. A cross-app task is a sequence of scoped sub-tasks, not one unrestricted desktop agent.

## 5. Canonical runtime

Every request follows one path:

```
request
  -> resolve surface, conversation and target scope
  -> classify answer/read/action/workflow
  -> build FrontmostAppTaskPlan
  -> select safest available route
  -> create bounded ComputerUseSession only if needed
  -> observe target
  -> choose one typed action
  -> authorize and request approval when required
  -> execute
  -> observe after the app settles
  -> verify semantic state change
  -> write receipt/trace
  -> respond with verified, unverified or blocked
```

The active session is pinned to:

- session id
- conversation/scope id
- target bundle id
- target process id
- target window identity
- current step and action budget
- permission/approval state

Unexpected app or window changes pause the run and invalidate stale targets.

## 6. Route selection

Use this order:

1. native API, local data reader, MCP or app adapter
2. AppleScript/JXA or approved synthesized script
3. verified live menu action
4. Accessibility element action
5. keyboard shortcut
6. targeted screenshot/OCR action
7. coordinate/pixel action

The model receives typed targets and actions, not unrestricted coordinates. Pixel targets expire after the next observation. Pixel clicks and low-confidence visual actions require explicit approval.

## 7. Perception design

### Level 0 — structured context

Default for normal requests:

- frontmost app and process
- focused window
- selected text/files
- current URL
- menus
- AX elements
- app skills and allowed capabilities

This is cheap, private and more reliable than pixels.

### Level 1 — targeted visual observation

Use only for the current target window:

- ScreenCaptureKit window capture
- Vision/OCR
- detected text and visual targets
- no raw frame persistence

### Level 2 — active live visual session

Use only when an active task needs continuous visual feedback, primarily canvas/custom UIs.

Requirements:

- active session and explicit target app
- bounded frame rate and duration
- no idle desktop streaming
- no hidden-window or unrelated-monitor capture
- no raw frame retention
- secure-field and sensitive-region handling
- immediate stop on user takeover

Providers without live-vision support receive bounded snapshots or structured AX state. The host still owns safety and execution.

## 8. Action and safety contract

All action routes must converge on:

```
authorize
  -> approve if required
  -> execute one action
  -> observe
  -> verify
  -> record receipt
```

A click, keystroke or script exit code is not proof of success.

Risk policy:

- automatic: reading, navigation, focusing, harmless selection
- approval: sending, deleting, purchasing, publishing, uploading, overwriting, moving files, unknown scripts and low-confidence pixel actions
- deny or require explicit setup: actions outside the pinned app/scope, credential entry, hidden background interaction and untrusted outbound destinations

User controls:

- visible “Dora is operating <App>” state
- Stop button
- Escape kill switch
- user mouse/keyboard input pauses Dora immediately
- pending approvals expire after target/app/window changes
- stopping cancels the next action and invalidates all target ids

## 9. Verification contract

Each action returns one typed outcome:

- `verified`: semantic evidence proves the requested state
- `unverified`: input was attempted but evidence is insufficient
- `contradicted`: observed state proves the request did not succeed

Examples:

- PDF export: file exists at the requested destination
- message send: sent-message record exists and matches recipient/content
- menu action: expected window/control/state change occurred
- canvas click: the intended visual object/state changed
- file move: source and destination filesystem state agree

The assistant must never convert `unverified` into “Done.”

## 10. Implementation phases

### Phase 0 — contract audit

Inventory every route that can act on another app. Identify duplicate executors, approval bypasses, success claims without verification and routes that are not session-pinned.

Deliverable: one route matrix and one canonical execution boundary.

### Phase 1 — canonical Computer Use session

Strengthen the existing session model:

- explicit lifecycle: idle, observing, awaiting approval, acting, settling, verifying, paused, stopped, completed, failed
- bundle/process/window pinning
- action and time budgets
- stale target invalidation
- user-takeover interruption
- shared trace and receipt updates

Deliverable: one bounded session used by App Pet, General Chat and Combined Chat.

### Phase 2 — observe-act-verify

Extend the existing AX loop:

- snapshot before action
- execute exactly one action
- wait for a bounded settle condition
- snapshot after action
- compare state
- stop on success, contradiction, budget exhaustion or repeated state

Deliverable: deterministic tests for state changes and stalls.

### Phase 3 — live visual collaboration

Add targeted active-session visual streaming only for canvas/custom apps:

- window-scoped ScreenCaptureKit source
- Vision target extraction
- frame throttling
- target highlighting
- no raw-frame storage
- provider capability negotiation
- local fallback to snapshots when streaming is unavailable

Deliverable: one canvas-app workflow with visible targeting and verified completion.

[Freeform App Pet follow-up](FREEFORM-SEMANTIC-APP-PET.md) captures the owner decision
to route by semantic intent rather than exact wording. It depends on the #73 visual
gate; do not mark it implemented merely because one generic canvas fixture passes.

### Phase 4 — operating UI

Use the existing Corner shell to show:

- operating app and task
- current action
- target highlight or annotation
- approval request
- Stop/Pause state
- user takeover state
- final evidence

Check both bottom Corner and centred launcher presentations.

### Phase 5 — learned skills

After a verified run:

- offer “Save as skill for this app”
- remove user text, OCR text, coordinates and transient ids
- retain only reusable intent/action structure
- require normal app-skill review and permissions

### Phase 6 — acceptance and rollout

Run the matrix against:

- AX-rich native app
- scriptable app
- menu-only app
- custom/canvas app
- destructive/outbound action
- app switch during action
- user takeover during action
- provider without vision
- provider with live vision

No phase is complete until failure is safe, visible and recoverable.

## 11. Non-goals

Do not:

- create a separate Skydive-like shell
- stream the entire desktop while idle
- replace native/API routes with vision
- let the model send raw coordinates as authority
- create a second approval or receipt system
- allow background autonomous cursor activity
- claim success from a click, keystroke or process exit alone
- persist screenshots, videos, passwords or user-entered text in learned skills

## 12. Owner review decisions

Before implementation, confirm:

1. Computer Use is a temporary state inside the existing Corner, not a new surface.
2. Native/headless routes remain preferred over visual automation.
3. Live visual streaming is active-session-only and window-scoped.
4. General Chat may borrow an explicitly named app for one turn, without becoming that App Pet.
5. Global Context never silently starts computer use.
6. Pixel actions always require approval.
7. Every action must finish as verified, unverified or contradicted.
8. The implementation queue remains unchanged until implementation issues are deliberately created from this accepted plan.

