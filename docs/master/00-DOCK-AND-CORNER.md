# 00 — Dock and Corner: migration history to one App Pets Dock

> **Status (2026-10-14): the Dock is retired (#257).** Its window and screen are deleted; the
> Corner is the only shell. `Search/DockCore*` survives only as the windowless engine
> (`DockEngine`) behind the Corner's App Chat and Global results. The sections below are the
> history of the migration; §5 records how it ended.
>
> **Target update (2026-10-27, #327; refined 2026-11-10):** centre and bottom corner are placements of this one shell.
> A normal launch opens the Unified Dock Launcher (context-biased to the frontmost app). The modal `Command` / `Backspace` switch
> between Global and App Pet is dissolved into a single unified intent board: commands/files execute immediately on `Return`,
> while conversational questions escalate directly to the active App Pet. See the
> [Unified Spotlight-Pet Surface spec](../superpowers/specs/2026-11-10-unified-spotlight-pet-surface.md) and
> [canonical App Pets design](../superpowers/specs/2026-10-27-app-pets-combined-chat-design.md).
>
> **Earlier status: CURRENT — owner-confirmed direction (2026-09-24).** Read with
> [`DORAX-BLUEPRINT.md`](DORAX-BLUEPRINT.md) Part 1–2 and
> [Hotkeys as built](00-COMPLETE-APP-PLAN.md#hotkeys-as-built-code).
> Tags: `[code]` read from source · `[owner]` owner's statement · `[plan]` written in a plan, not verified as built · `[?]` needs checking.

---

## 1. The one-paragraph version

DoraX historically drew its surfaces in **two shells**. The **Dock** was the original, larger UI that opened in
the **centre** of the screen. The **Corner** is the newer, **compact** UI that sits along the
**bottom** of the screen. Both run the **same engine** and are meant to have the **same behaviour
and navigation** `[owner]`. The owner is moving features **from the Dock into the Corner, one at a
time** `[owner]`. That migration is complete: the Corner implementation is the one Dock shell;
centre/corner are its placements, not separate products.

---

## 2. The two historical shells

| | **Dock** (original) | **Corner** (compact, the direction) |
|---|---|---|
| Opens with | **⌥⌥** double-press Option — "show launcher" `[code]` | **⌘⌘** double-press Command — Global Context *in the corner* `[code]`; plus the App Chat / Selection / Clipboard hotkeys the user records `[code]` |
| Where | Centre of the screen | Bottom edge — **Left / Centre / Right** (Settings → Appearance → Corner Position, `cornerDockAnchorRaw`) `[code]`. Centred, it reads as a dock `[code: settings text]` |
| Size | Full sheet with rows and pills | One compact input that grows only as far as the task needs |
| Look | Liquid Glass | Liquid Glass; **Glass Darkness** slider (0% = pure glass) applies to both `[code: glassDarkness]` |
| States | Result sheet, pills, chat | Phases `hidden · mini · dock · prompt · suggesting · chat` (`UI/AppChatPromptModel.swift`, `AppChatPromptPhase`) `[code]` |
| Code home | `Search/DockCore*` (39 extension files) | `UI/Corner*`, `UI/AppChat*`, `UI/SelectionScope*`, `Search/ClipboardPanelWindow`, `UI/DropShelf*` `[code]` |

**What the Corner holds** (all along the bottom, beside each other — Settings text `[code]`):
the chat, the clipboard, the selection card and the shelf. "Corner" is the historical name; with
Centre chosen, it is a bottom-centre dock.

---

## 3. The rule: same behaviour, same keys, compact shape

The Corner is **not a different product** — it is the same surfaces in a smaller shell. So:

1. **Same engine.** Both shells call the same chat engine (`AppScopedChatService` →
   `ScopedTurnRunner`), the same approval inbox, the same verifiers (`docs/master` 03/04/08) `[code]`.
   A shell never gets its own copy of a pipeline.
2. **Same navigation.** A key means the same thing in both shells: ⌘ tap switches Global ↔ app
   scope, → scopes into the highlighted app, ↩ runs, Esc steps back / closes
   (Hotkeys → Dock Key Map) `[code]`. If a key has to behave differently in the Corner, that is a
   design decision written down here — not an accident.
3. **Same names.** General Chat, App Chat, Global Context, Selection, Clipboard — identical labels in
   both shells (blueprint → Names).
4. **One shell per screen, never a second floating box** — the Unified Dock Surface rule in
   CLAUDE.md applies to the Corner too: new states are *phases* of the Corner, not new windows.
5. **Compact first.** In the Corner, a result appears above the input and the input never moves;
   the card grows only as far as the answer needs, then stands back down.

---

## 4. Migration tracker — what has moved, what has not

"Moved" means the Corner does the job itself, not hands it to the Dock.

| Job | Dock | Corner | Status | Source |
|---|:-:|:-:|---|---|
| Global Context search | ✅ | ✅ | **Moved** — ⌘⌘ opens it in the corner | `[code]` Hotkeys page |
| Global Context at rest as a dock strip (running apps + pins) | — | ✅ | **Corner-only**, built through Task 5 | `[plan]` spec 2026-09-15 "as built" note |
| App Chat (ask the frontmost app) | ✅ | ✅ | **Moved** | `[code]` App Chat hotkey |
| General Chat | ✅ | ✅ | **Moved** — parity tasks 1, 2, 3, 6, 8 done | `[code]` CLAUDE.md current sequence |
| Frontmost app's menu commands + actions | ✅ | 🟡 | **In progress** — plan 2026-09-08 Phases 1–2 done (ranking extracted to `FrontmostMenuMatcher`; actions and menus ranked together by `AppChatRowRanker`). Phase 3 (retire the Dock's copy) and Phase 4 (scope pills) not started: the Dock still builds its own `contextMenuPills` | `[code]` checked 2026-09-24 |
| Clipboard | ✅ | ✅ | **Moved** — a scope in the result board over the field, Raycast-style (owner 2026-10-07; replaced the ambient pill + corner card, which a copy no longer raises). The Dock still keeps its own copy of the pasteboard rules (`DockCore+ClipboardScope`), GitHub #62 | `[code]` `ClipboardScopeService`, `ClipboardBoardCard` |
| Selection | ✅ | ✅ | **Moved**, and beyond the Dock — see §4a (#84) | `[code]` `SelectionScopeCard`, `CornerSelectionActionsTests` |
| Drop shelf | ✅ | ✅ | **Moved** — the Shelf is the last icon of every dock row, in both shells, in every scope (#147); click opens it in the shell, a drag over it drops onto it. The floating "Drop to Shelf" card is gone | `[code]` `DropShelfIcon`, `DockTools`; `DropShelfRowTests` |
| Extensions as a scope (e.g. Currency Converter) | ✅ | ✅ | **Moved** — Task 7 (#106): `scopeIntoExtension` opens it in the Corner's board | `[code]` `scopeDocumentKinds`, `CornerGlobalContextParityTests` |
| CLI tools as a scope (+ terminal) | ✅ | ✅ | **Moved** — Task 7 (#106): steps into the CLI tool in the Corner's board | `[code]` `CornerCLIScopeTests` (7 tests) |
| Media Dock | — | — | **Labs in v1** (the old Dock window is retired in #257) | `[code]` `MediaDockSurface` |
| Full-window chat | Chat Window (separate) | — | Stays a separate window by design | `[code]` Chat Window hotkey |
| Live Progress panel (reasoning + steps beside an App Chat) | ✅ | ✅ | **Moved** — one panel for both positions (`CornerLivePanel`, drawn once in `AppChatPromptPill`). P5/#199: the panel renders the turn's whole trace from the step list — reasoning (Understood → Lane → Chose → Shortcut → Gate) above the tool steps that ran, built by `CornerLivePanelLayout.progressRows` from `ProgressTraceRules.reasoning` + the recorded `ActivityStep`s — not model prose, so a turn that reasoned but ran no registered tool no longer reads "No steps recorded". Folds in #185 (one trace, no raw JSON, no temp-screenshot card) | `[code]` `CornerLivePanel`, `CornerBoardLayout`, `ActivityStep`; `ProgressPanelStepsTests` |
| App settings card (Can do / Knows / Sees now / Allowed), from the app chip ⚙ | — | ✅ | **Corner-only** (#105; the Dock window is retired, #257). One card for the field’s app, an app stepped into from Global, and another app’s row. Each action shows its existing shortcut key (#134) | `[code]` `UI/AppScopeCard.swift`, `AppScopeCardTests`, `AppScopeActionKeysTests` |

**Keep this table current.** Each PR that moves a job updates its row. When the last Dock-only row
reads "Moved", the Dock can retire (§5).

**Plan checkboxes are not a status source:** the 09-15 and 09-03 corner plans show 0 of 44 and
0 of 33 boxes ticked even where the work shipped. Status comes from the code or the owner, not the
boxes.

---

## 4a. Selection in the Corner — moved (#84, 2026-09-25); extraction done (#83 / PR #396); the report that started it (2026-09-24)

**Status 2026-11-09: done.** All five acceptance points below are met (PR #84), `SelectionActionSource`
was extracted from `DockCore` into `Context-Dock/Search/SelectionActionSource.swift` in #83 (PR #396,
`SelectionActionSourceTests`), and `UI/SelectionScopeCard.swift` is now ~602 lines supporting
in-card answers, Share inside the card, typed "send to …" with confirmation, Save to Quick Note,
file preview, and the Computer Use consent rule. Details and tests: inventory D10 and "Corner-only
(beyond the Dock)".

**Historical snapshot (2026-09-24 before PR #84):**

| | Dock (before) | Corner card on 2026-09-24 (`UI/SelectionScopeCard.swift`, then 137 lines; now ~602 lines) |
|---|---|---|
| Shows the selection + source app | ✅ | ✅ "1 char · TextEdit" |
| Ask about the selection | ✅ | ✅ field at the bottom |
| **Actions for the selection** — app menu commands, extensions, Shortcuts, AI presets (the Selection Shortcut Sheet's job, doc `05`) | ✅ filtered live as you type | ❌ none (fixed in #84) |
| **Close** | Esc | Esc only (`onKeyPress(.escape)`); **no visible close button** (fixed in #84). Auto-hides after 8 s idle unless pinned (`SelectionScopeModel.idleDwell`) |

Why it felt incomplete before #84: the Corner took over *showing* the selection but not *acting on* it, so the
surface lost its one job ("selection-aware action engine", `docs/architecture/SELECTION_SHORTCUT_SHEET.md`).

**Done when** (acceptance for moving Selection — all complete in #84 and #83):
1. Typing in the card's field filters the same actions the Dock showed — menu commands of the source
   app, selection extensions (`Services/SelectionScopeExtensionPolicy.swift`,
   `Search/SystemExtensionActionSource.swift`), Shortcuts, AI presets — above the field, the way the
   clipboard preview sits above its input.
2. ↑/↓ moves through them, ↩ runs one, the field stays where it is (same keys as the Dock, §3 rule 2).
3. An empty field + ↩ asks the question, as today.
4. A visible ✕ closes the card; Esc still does too.
5. Reuse the Dock's action source — do not write a second ranking (§3 rule 1). Extracted to
   `SelectionActionSource` in #83 (PR #396).

**Related bug found while testing:** the Selection Scope hotkey was recorded as **⇧S**. A Shift-only
global hotkey captures every capital S typed anywhere, so typing "S" in TextEdit opened this card.
Fix: the recorder must require ⌘, ⌥ or ⌃ (`UI/Settings/HotkeysSettingsPage.swift`, `startRecording()`).

## 4b. Swipes — the Corner must match the Dock exactly (owner decision, 2026-09-24; implemented in PR #79)

> **Status: Done (PR #79, hand-tested 2026-09-24).** All rows W1–W10 are implemented in
> `CornerNavigation` and `CornerSwipe` and tested in `CornerScopeWalkTests` (see inventory row F1).
> The table below records the original 2026-09-24 gap analysis.

The owner wants the Corner's trackpad swipes to behave **exactly** like the Dock's, over the input
field only. Below is the Dock's behaviour read from `Search/DockCore+InteractionLifecycle.swift`
(`setupSwipeGestureMonitor`) `[code]`, and what the Corner did on 2026-09-24 before PR #79
(`UI/CornerDockWindow.swift` `handleChatSwipe`, `UI/CornerChatPresentation.swift`) `[code]`.

Corner scope names map to Dock layers: **Global Context = Global Context**, **Frontmost App = Context
Dock**, **General = General Chat**, **Media = Media Dock**.

| # | Rule | Dock (the target) | Corner on 2026-09-24 | Gap (resolved in PR #79) |
|---|---|---|---|---|
| W1 | Where | Over the dock area or the input field | Over the input field only | Owner: **input field only** in the Corner — keep |
| W2 | Detection | Adds finger movement **and** momentum; decides when the fingers lift and again when momentum ends; **one action per swipe** | Adds both; decides only once at the end | Match the Dock (a fast flick must still count) |
| W3 | Sideways threshold | > 70 pt and > 1.8× the vertical movement | Same | ✅ |
| W4 | Sideways action | **Toggle General Chat**: in General Chat → back to the scope you came from; elsewhere, swipe **right** → General Chat (remembering that scope); swipe left outside General Chat → nothing | **Steps** one place along General ↔ Global Context ↔ Frontmost App | ❌ → ✅ changed to the toggle (#79) |
| W5 | Vertical threshold | > 55 pt and > 1.15× the sideways movement | none | ❌ → ✅ added (#79) |
| W6 | Swipe **up** | Global Context → Frontmost App → Media (Media **only if** Settings' Media layer — `enableLayer3` — is on) | none | ❌ → ✅ added (#79) |
| W7 | Swipe **down** | General → back to the previous scope; Media → Frontmost App → Global Context | none | ❌ → ✅ added (#79) |
| W8 | App scope locked (a running-app capsule is open) | Sideways swipe is swallowed, vertical is left for normal scrolling, no scope change | — | ❌ → ✅ added (#79) |
| W9 | Sideways scroll over the row of pills / commands above the field | Moves the highlight one pill per 22 pt, skips separators, runs off the end to "nothing highlighted"; the list itself does not scroll | — | ❌ → ✅ added (#79) |
| W10 | Typed text | Swiping does not require an empty field; the text stays | Swipes only when the field is **empty** | ✅ Keeps text in the field (#79) |

**Keys must agree with swipes.** The Dock's ←/→ also toggles General Chat (Hotkeys → Dock Key Map).
If W4 changes, the Corner's ←/→ must change with it, or the keys and the swipes will disagree about what
sits next to what — the exact reason `CornerChatPresentation.handleHorizontalSwipe` was written as a walk.
Decide keys and swipes together.

**Done when** (all met in PR #79):
1. W2, W4–W9 behave as the Dock column; W1 stays input-only; W10 keeps text in the field.
2. The rules live in one pure function (`CornerSwipe.classify` / `CornerNavigation`) with a
   swift-testing test per row (`CornerScopeWalkTests`).
3. ←/→ keys and swipes give the same result from every scope (test).
4. Checked by hand on a trackpad: slow swipe, fast flick, flick with momentum, swipe with text typed.

## 5. The end state

When every Dock job has a Corner home:

1. **What does ⌥⌥ open?** Options: the Corner centred (one shell for everything), General Chat in
   the Corner, or keep the Dock as a "big view" of the same state. `[owner decision]`
   **Until then (owner 2026-09-25):** ⌥⌥ opens the Dock, ⌘⌘ opens the Corner — fixed, no setting.
   **Decided (owner 2026-10-12):** ⌥⌥ opens the Corner's Global Context **in the middle of the
   display**, like Spotlight — the same shell turned top-down (field on top, boards opening
   below), no folding or idle shrink, closed by Esc, ⌥⌥ or clicking another app. ⌘⌘ and the
   bottom dock are unchanged; the recorded custom launcher hotkey still opens the old Dock.
   **Done (#257, 2026-10-14):** the custom launcher hotkey and the menu bar item open the centred
   Corner too; the old Dock window no longer exists.
2. **Retire `DockCore`'s Dock paths** — **done (#257 E1–E4, 2026-10-14; final closure 2026-11-08).** E1 moved its state
   into `DockCoreState`, E2–E3a ran it windowless under `DockEngine`, E3b deleted the screen
   (~35k lines), E4 the window leftovers, E5 renamed to `DockCore`. Final closure eliminated
   residual `NSApp.windows` window-hunting in `DockCore+DockAppActions`, migrated `@FocusState` to
   `@Published` on `DockCoreModel`, refactored vestigial launcher methods to `resetEngineStateAfterResultExecution`,
   cleaned `MenuWarmCacheService`, and added `DockEngineHeadlessTests`. What remains of `DockCore` is engine only: the L2
   chat pipeline and the Global result builders the Corner calls. Moving those into `Services/`
   and renaming the type is follow-up work.
3. **Product name decided (2026-10-27):** user-facing name is **Dock**. “Corner” remains an
   implementation/history label. Its active app focus is an **App Pet**; cross-app work is
   **Combined Chat**.
4. **One launch model:** normal launch → frontmost App Pet; explicit Global hotkey or Command/empty
   Backspace → Global Context. Selection uses its own hotkey/attach action and does not silently
   replace the normal launch.
5. **Detached Pets:** dragging a running-app icon out creates another presentation of the same app
   scope/store. It must not create a second engine, provider conversation or approval path.

---

## 6. Stale text to fix (for the Mac session)

- `docs/superpowers/plans/2026-09-08-corner-frontmost-app-surface.md` — its table says the Dock
  (⌥⌥) owns Global Context; today ⌘⌘ opens Global Context **in the corner**. Add an "as built" note.
- Older plans describing two live shells or selection auto-takeover are historical. The current
  truth is `UNIFIED_DOCK_SURFACE.md`, `PRODUCT_LAYERS.md` and #327's canonical design.
