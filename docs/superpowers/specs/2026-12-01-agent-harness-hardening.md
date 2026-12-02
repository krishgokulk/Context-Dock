# Agent Harness Hardening: rules in code, proven by replay

> **Date:** 2026-12-01 · **Revision 7**
> - Goldfish review 1: 15 blocking, mostly wrong or missing facts about the code. Fixed in rev 2.
> - Goldfish review 2: 9 blocking, in the design itself: per-turn state, the CLI's own tools, the
>   solved-skill bypass, unknown turns, spend, order, and a test meant to fail. Fixed in rev 3.
> - Goldfish review 3: 5 blocking: the shell gates already exist, the replay path, MCP tools that
>   skip `dispatch`, the clause split, and CLI runs. Fixed in rev 4, together with its
>   non-blocking points.
> - Goldfish review 4: 5 blocking: capability `sideEffect` is a Selection setting, `AsyncTimeout`
>   abandons rather than cancels, follow-up passes, evicted CLI turns, and `forget_history`. Fixed
>   in rev 5.
> - Goldfish review 5 (focused on the rev 5 changes): 3 blocking: task groups can't abandon a
>   child task, the nested `dorax_ask` effect, and the replay MCP card. Fixed in rev 6, together
>   with its warnings. Each implementing PR gets its own zero-context review (`AGENTS.md`).
> - Codex review on PR #511: 3 × P2 (the CLI's own tools on a read-only surface, supplied turn
>   ids that are no longer live, deadlines on provider requests). Fixed in rev 7.
>
> **Status:** Draft for owner review. The owner asked for this design ("make the doc perfect,
> understand our app clearly and plan, like your app").
> **Issues:** #504–#509 (milestone `1.0`). None of them is `ready` until the owner labels it.
> **Extends:** `docs/superpowers/specs/2026-11-09-agent-harness-model.md` (H0–H6, all merged).
> That spec's model, route ladder and learning rules stay as they are.
> **Truth files:** `docs/architecture/AI_TURN_LIFECYCLE.md`, `AGENT_REASONING_CONTRACT.md`,
> `SAFETY.md`, `docs/master/DORAX-BLUEPRINT.md` §2.3.
> **Prompted by:** an external playbook on building reliable agents, checked against the code on
> 2026-12-01. Code paths are under `Context-Dock/`; line numbers are as of `5cc77ef7`.

---

## 1. The app, in one page

DoraX (Context-Dock) is a Mac-wide assistant. It has **one shell** (the Corner) and **one
engine**. Every conversation is a profile over that engine:

| Surface | Job | Scope |
|---|---|---|
| **Global Context** | Search and commands across the Mac; ⌘ zooms out from the front app | All apps |
| **App Pet** | Work inside the frontmost app, and remember it | One app |
| **Combined Chat** | An App Pet with another Pet connected, which adds scope but no write permission | Explicitly connected apps |
| **General Chat** | Dora's Mac-wide conversation; may borrow an app ability for one turn | No app memory |

**The AI provider is only the brain.** **DoraX is the harness.** It builds the context, offers the
tools, runs them, asks for approval, checks the result and learns from it (harness spec §2).

One turn, as built today (`AI_TURN_LIFECYCLE.md`, blueprint §2.3):

```
request
  → understand   lane (data | UI) · question or action · scope        — rules in code
  → solved skill?  replay a known route with no model call             — rung 0
  → build prompt   stable prefix (cached) + this turn's context
  → loop           model picks a tool → harness narrows, gates, approves, runs → result
                   round focus: answer | inspect → act → verify
  → verify         read back the effect: ✓ verified · ⚠ unconfirmed · ✗ contradicted
  → learn          a verified read is saved as a skill; a write is offered
  → trace          TurnRecorder → turns.log; ReplayCase saved for offline checks
```

Four paths reach the tools differently. Every design rule below says which ones it covers:

| Path | How tools run |
|---|---|
| **API** (Claude, OpenAI, Gemini, Ollama) | `AIProviderService.sendWithTools` → `AgentToolRegistry.dispatch` |
| **CLI** (Claude Code, Codex) | The CLI runs its own loop. **DoraX tools** come back through `DoraXMCPServer` → `dispatch`, with the turn token written into that turn's MCP config (`writeCLIConfig(turn:)`, `DoraXMCPServer.swift:389`). **The CLI's own tools** never reach DoraX. Claude Code in `.full` mode keeps Edit/Write/Bash (`ClaudeCodeCLIService.swift:104`); Codex always runs `--sandbox read-only` (`CodexCLIService.swift:89`) |
| **On-device** | `OnDeviceToolBridge` and its pre-model guards. It calls `beginTurn` (`OnDeviceToolBridge.swift:39`) but never `dispatch` |
| **Solved-skill replay** (rung 0) | Skips `dispatch`: the menu and MCP routes call `tool.handler` directly (`SolvedSkillMatch.swift:100-104`); the capability route calls `AIExecutionEngine.executeWithApproval` (:237) |

## 2. What the playbook asks for, and what DoraX already does

✅ = built; 🟡 = partly built.

| Playbook rule | DoraX | Where |
|---|---|---|
| Rules route; the model reasons | ✅ | `RequestLane.decide` (`Services/DataLane.swift:20`), `LanePlan.decide`, `UnifiedIntentClassifier`, `GeneralAIActionResolver.asksOnly` (:782) / `requestsChange` (:800), `ChatRouteResolver.isActionRequest` (:273) |
| A model classifier is used only as a fallback and is checked against a list | ✅ | `CapabilityFallbackClassifier.pick`: on-device model, 4 s timeout, answer filtered to the known ids (:38, :90) |
| Narrow tools for each round | ✅ | `RoundFocusTracker` (`AIProviderToolLoops.swift`), `TurnFocus` (`AIToolBudget.swift`), `FrontmostAppTaskPlan` |
| Separate reads from writes | 🟡 | Three mechanisms, which disagree with each other; see G1 |
| Every tool declares its side effect | 🟡 | Capabilities have `riskLevel` (their `sideEffect` belongs to `SelectionSafety`, a Selection Scope setting, `AICapabilityRegistry.swift:78-129`, not to the capability). The two write checks disagree: `changesSomething` looks only at `riskLevel` and treats an unknown id as a change (`AgentToolRegistry.swift:543-549`), while the question check uses `riskLevel != .low` (:2345). For registered ids they agree; they differ on unknown ids, where one counts it as a change and the other doesn't. MCP: a name check (`MCPToolSafety`, `MCPRuntime.swift:20-35`). Shell: code gates, `TerminalCommandClassifier.classify` and `ArgvCommandGate.evaluate` in `TerminalAIBridge` (:177-204); the model's `requires_approval` can only veto an auto-run. Menu: the destructive denylist. See G2 |
| Approval is enforced in code, not the prompt | ✅ | `AICapabilityApprovalCenter`; `PendingApprovalJournal` + `ApprovalExecutionReceipt`; `AppMenuConsentStore.isDestructive`; unattended runs refuse every approval |
| Guard against prompt injection and data leaving the Mac | ✅ | `OutboundGate.decide` in `dispatch` (`AgentToolRegistry.swift:829`), which also covers MCP-server calls (`DoraXMCPServer.swift:1032, 1257, 1300, 1328, 1349`) |
| No duplicate side effects | ✅ | `dispatch` returns the earlier answer for a repeat of the same tool with the same arguments (`callsByTurn`, `:816-825`); approvals are idempotent through `ApprovalExecutionReceipt` |
| Bounded loops | 🟡 | Rounds: 4 / 7 / 9 by `TaskComplexityRoute.maxToolIterations` (`TaskComplexityRouter.swift:8-21`). The no-progress stop counts rounds with no new output or with only failures, so it also stops repeated blocked calls (`AIProviderToolLoops.swift:63-85`). Tool calls: `TaskRunStore.Budget.maxToolCalls`, enforced in `reserveToolCall` (`TaskRunStore.swift:215-227`). `Budget.maxWallClockSeconds` (120) is declared but never read. Claude Code CLI has no timeout; Codex has 120 s (`CodexCLIService+Subscription.swift:172`). Tokens are counted (`AITokenLedger`) but not limited. See G4 |
| Verify before claiming success | ✅ | Verify round; `AGENT_REASONING_CONTRACT.md` invariant 3; #21 A3 adds the ✓/⚠/✗ label |
| A trace for every run | ✅ | `TurnRecorder` / `TurnTrace`, `DoraXTurnLog` (`turns.log`) |
| Evals on the trajectory, not just the answer | 🟡 | `ReplayCase` + sanitizer + store (E8a), `ReplayRunner` (E8b #159), heuristic judge (#160, PR #394), `RoutingPhrasebookTests`. The runner checks **stored** traces against rules (`ReplayRunner.swift:86-98`) and does not run today's code. See G5 |
| Memory kept by type, with its source | 🟡 | `PetMemoryRecord` stores `provenance`, `capturedAt`, `isPinned`. `deleteRecord`, `pinRecord`, `editRecord`, `confirmInferredRecord` exist (`AppPetMemory.swift:388-443`), but nothing calls them. See G6 |
| One agent, not a team | ✅ | One engine; App Pets are profiles (`AGENTS.md`) |

## 3. The gaps

**G1 — The read-only promise is worked out in many places, enforced three ways, and kept in
shared state.**
- *When the tool list is built:* `toolsAvailable` (`AgentToolRegistry.swift:987-1016`) treats a
  turn as a question when `asksOnly && !isActionRequest`, with a bare "yes, do it" exempt. It drops
  a fixed `actionOnly` set, which leaves out `run_shortcut` and `run_synthesized_script`.
- *When `run_capability` is called:* a write is refused when `asksOnly(userRequest)` alone is true
  (`:2347-2358`). That disagrees with the list-time rule, so a window verb such as "minimise the
  current window" can be offered at list time and then refused here.
- *When a surface is read-only:* `refusesChanges` (`:938-942`) is set by `PanelAssistant` and
  `PluginAuthoringEngine`. Like `turnQuery`, it is one field on the shared registry, set by
  `prepareTurnBudget` (`:950-958`), so two concurrent chats can overwrite each other's value.
- `run_menu_command`, `run_command`, `operate_app`, `send_keys` and `window_control` are **not
  refused when called** on a question turn. They are only left out of the list, and the DoraX MCP
  server always lists `dorax_run_menu_command` (`DoraXMCPServer.swift:449-455, 732`). #357 came in
  through exactly that gap.
- Solved-skill replay runs tools without going through `dispatch` at all.

**G2 — There is no single effect field.** Approval for a menu press, a shell command, an MCP tool
and an adapter action comes from four separate gates. Each gate is right on its own path, but
nothing answers "does this call change something?" for every tool, and G1's refusal needs that
answer.

**G3 — Some rule classifiers match substrings.** #235: `contains("browse")` matched
`browser_console_messages`. Three word-splitters already exist (`DataLane.swift:21-24`,
`GeneralAIActionResolver.swift:838-840`, `ChatRouteResolver.wordTerms` :312, which drops words of
two letters or fewer).

**G4 — No limit on time or tokens is enforced.** `maxWallClockSeconds` is never read, a Claude Code
CLI turn can run until the user stops it, and tokens are counted but not limited.

**G5 — Replay checks a stored trace, not today's code.** A fixture recorded from a good run passes
on every commit.

**G6 — The user can't see, correct or delete what a Pet remembers.**

## 4. The design

### 4.1 Decide the effect once per turn, store it per turn, enforce it everywhere (#504)

**Paths covered:** API, the DoraX tools on the CLI path, the CLI's own tools (by narrowing them),
and solved-skill replay. On-device: §4.6.

**The rule is the one `toolsAvailable` already uses.** Nothing is added to it:

```
TurnEffect.decide(userMessage) -> .read | .write
  .write if ChatRouteRecovery.isBareConfirmation(userMessage)      // "yes, do it"
  .read  if asksOnly(userMessage) && !isActionRequest(userMessage)
  .write otherwise
```

- **The input** is the message the user typed: `TurnUserText.current?.last ?? message`.
- **One binding per user turn.** The surface (`ScopedTurnRunner`, `AppScopedChatService.send`,
  the Corner's AI chat) decides the effect once and binds the task-local `TurnEffect.current`
  **around all of its passes**: the first pass and the follow-ups (evidence retry, corrector,
  verifier: `ScopedTurnRunner.swift:273, 317, 337`; `DockCore+AIChat.swift:5588, 5612`).
  **A bound `TurnEffect.current` always overrides `decide`**, in `beginTurn` and in the CLI
  services, so a pass never decides from a prompt DoraX wrote.
- The CLI services decide from `TurnUserText.current?.last`, never from `promptWithHistory`, and
  pass the result to `beginTurn` (`ClaudeCodeCLIService.swift:453`). A CLI turn started with
  neither a bound effect nor bound user text counts as `.read` for the CLI's own tools
  (`ToolAccess.research`), so a missing input never widens access.
- `isActionRequest` keeps window verbs as writes ("minimise the current window"), which is why
  today's list-time rule has it. The `run_capability` check that uses `asksOnly` alone is removed.
- **Mixed turns** ("how many tabs? minimise safari") are `.read` today, and stay `.read` under this
  rule, so the write is refused with the question message and the model says so. Splitting the
  message into clauses is **not** done: `isActionRequest` matches prefixes and includes read verbs
  ("show", "list", "find"), so fragments like "show them" (from "how many tabs? show them") would
  turn questions into writes. A whole-word imperative list for mixed turns can come after #506.

**Per-turn state.** `beginTurn` gets the inputs `prepareTurnBudget` sets today: `query`,
`provider`, `allowedToolNames` and `surfaceReadsOnly`. It stores them, plus `TurnEffect`, per
`AgentTurnToken`, alongside `callsByTurn` and `taint`. `schemas()` and `toolsAvailable` take the token;
`AIToolBudget.trim` stays a pure function and gets the stored query and provider. Test callers
(`FrontmostAppTaskPlanTests`, `AdjustableActionReachTests`, `ReadingToolEvalTests`) move to the new
signature. `prepareTurnBudget` and its singleton fields (`turnQuery`,
`turnProvider`, `turnAllowedToolNames`, `turnRefusesChanges`) are removed. The on-device path also
calls `beginTurn`, so it stores an effect too; that is intended, for §4.6 later.

**Enforcement.** A tool whose effect (§4.2) is `.reversible` or `.irreversible` is refused when
`turnEffect == .read || surfaceReadsOnly`. Each case has its own refusal text:
- *surface:* "This surface can read but not change anything."
- *question:* "You asked a question; this would change something. Answer from what you can read,
  or tell the user what to ask for."

| Path | Where it is enforced |
|---|---|
| API | `toolsAvailable` leaves it out of the list, and `dispatch` refuses it if called anyway |
| CLI: DoraX tools | **At the top of `DoraXMCPServer.callTool`**, before any routing, using `effect(of:)` for the MCP tool name. This covers the tools that skip `dispatch` too (`dorax_run_shortcut`, `dorax_write_output_file`, `dorax_remember`) and every alias `callTool` accepts (`look`, `read_data`, `do`, `script`, `dorax_look`, `dorax_do`, `dorax_script`, `context_dock_*`, `DoraXMCPServer.swift:969-1086`). `tools/list` is filtered the same way, but the check in `callTool` is the real gate, because `callTool` accepts any name. A nested `dorax_ask`: `callTool` looks up the stored effect of the calling turn and binds `TurnEffect.current` around `runTurn` (`DoraXMCPServer.swift:864, 1127-1136`). The nested turn binds `TurnUserText` to the model's own text (`AppScopedChatService.swift:1501`), but because the bound effect overrides `decide`, a read turn can't get writes through `dorax_ask("minimise safari")` |
| CLI: the CLI's own tools | Before the process starts, the CLI service calls `TurnEffect.decide` directly (this works with the MCP server on or off). Access is capped to `ToolAccess.research` (no Edit/Write/Bash) when `turnEffect == .read` **or** the surface is read-only. `sendWithTools` passes the surface's `refusesChanges` into the subscription branch's access choice, so `PanelAssistant` and `PluginAuthoringEngine` turns never get `.full`. Codex is already `--sandbox read-only` on every turn |
| Solved-skill replay | `SolvedSkillMatch.run` takes the query, begins and ends its own turn, and sends **all three** routes (capability, menu, MCP) through `dispatch`. `dispatch` gets a `recordsSolvedSkill: false` flag, so a replay isn't recorded again as a new skill (the reason `SolvedSkillMatch.swift:85-86` avoids `dispatch` today). The user sees the result's `userSummary` (`AgentToolRegistry.swift:219-243`), not `dispatch`'s model-facing output (#316). The capability route keeps its read-back: if `verifiedByReadBack` is false or contradicted, replay returns nil and the model takes the turn, as today (`SolvedSkillMatch.swift:250-255`). The MCP route **keeps its own replay card** (`SolvedSkillMatch.swift:276`); `run_mcp_tool` runs reads without a card, so removing it would mean the user is never asked |

**Unknown and evicted turns.**
- *No turn at all* (an unattended or external MCP client): today's behaviour stays. Unattended
  runs refuse every approval (`SAFETY.md`), and `OutboundGate` asks on its card.
- *Live CLI turns are never evicted.* A turn registered with `registerLiveTurn` is skipped
  by the `maxLiveTurns = 8` eviction (`AgentToolRegistry.swift:444, 478-482`), so a long CLI turn
  isn't refused partway through just because follow-up passes and replays started other turns.
- *A supplied turn id that is not live* (ended, evicted, or never issued) **fails closed**, with
  no tombstone list that could age out. `DoraXMCPServer` passes the raw `request.turnID` into
  `callTool`. If an id is supplied and `liveTurn(id:)` returns nil, every tool that changes
  something is refused with "This turn has ended; start it again." Only a request with **no**
  turn id at all gets the no-turn behaviour above. Attendance (the launch-wide key) is checked
  separately and does not change this.

The places that work the decision out today call `TurnEffect.decide` instead: `AppScopedChatService`,
`FrontmostAppTaskPlan`, `ScopedRoutePolicy`, `RoundFocusTracker`, `AppAdapterManager`,
`toolsAvailable` and the `run_capability` check. There is no new approval path. Approval cards
still come from the existing gates.

### 4.2 One effect table for every tool (#505)

`AgentToolRegistry.effect(of: name, arguments) -> .none | .reversible | .irreversible`. It reuses
the gates each tool family already has; it does not write new ones. An effect of `.reversible` or
above means the tool's existing approval gate applies, and the model can only make a call stricter.

| Tool | Effect, and where it comes from |
|---|---|
| `run_capability` | From `riskLevel` only: `.low` → `.none`, `.critical` → `.irreversible`, otherwise `.reversible`. This one rule replaces both of today's checks. An id that isn't a registered capability goes to an adapter action, as it does today (`AgentToolRegistry.swift:540-542`), and takes the adapter row's effect |
| `run_route` | by the route's kind: the effect of the capability or menu it runs |
| `run_menu_command` | `.irreversible` if `AppMenuConsentStore.isDestructive`, else `.reversible` (a press is never `.none`) |
| `run_command` | **Reuses the existing shell gates:** `.none` exactly when `TerminalCommandClassifier.classify(cmd).shouldAutoExecute` **and** `case .allowed = ArgvCommandGate.evaluate(cmd)`; `.irreversible` when the classifier says `.critical`; otherwise `.reversible`. The user's auto-approve list (`TerminalCommandPreferences.shouldAutoApprove`) does not make a command `.none` on a question turn; that is stricter than today, on purpose |
| `run_synthesized_script`, `run_shortcut`, `compose_message`, `send_keys`, `window_control`, `operate_app`, `ax_act`, `spawn_worker`, `write_output_file`, `dorax_remember` | `.reversible` or above, each listed by hand |
| `find_capability`, `find_menu_command`, `read_url`, `read_file`, `read_selection`, AX reads | `.none`, each listed by hand |
| `dorax_ask` | `.none` itself; its nested turn runs under the parent's bound effect (§4.1) |
| MCP tools | `MCPToolSafety` → `.none` only if it says read-only, else `.reversible`. A server's own annotations (`readOnlyHint`, `destructiveHint`) are untrusted input and can only make it stricter. #506 tightens `MCPToolSafety` itself (§4.3) |
| Adapter actions | `isDestructive` → `.irreversible`, otherwise `.reversible` (`AppAdapterManager.swift:87-103`); an adapter action is never `.none` |

**A test fails if a registered native tool, or any name `DoraXMCPServer.callTool` handles, has no entry**, so `.reversible`
is only a default for tools from outside (third-party MCP servers, adapters).

### 4.3 Rules first, matching whole words (#506)

**Paths covered:** every path, because classifiers run before the provider.

- One word-splitter for every single-word check: `DataLane`'s split (`:21-24`), which keeps short
  words. `GeneralAIActionResolver`'s split and `ChatRouteResolver.wordTerms` switch to it.
  `wordTerms` keeps its rule of dropping short words only where it is used for ranking, not for
  intent.
- No single-word `contains` or `hasPrefix` on the raw query in intent checks. That includes
  `isActionRequest`.
- `MCPToolSafety` (built in #505, because #504 depends on it) splits the tool name on `_`, `-`
  and camelCase. **Read** only when the first word is a read verb (`get`, `list`, `read`,
  `search`, `find`, `fetch`, `show`, `describe`, `query`, `lookup`, `count`, `view`, `browse`,
  `inspect`) and no *unambiguous* change verb appears anywhere; **write** when the first word is
  a change verb or an unambiguous one appears; otherwise unknown (needs approval). Words that are
  a change only in the lead (`sync`, `empty`, `share`, `set`, `close` …) and past participles after
  a read verb are filters, so `list_closed_issues` and `get_sync_status` stay reads, while
  `forget_history`, `purge_list` and `overwrite_history` are not reads.
- `CapabilityFallbackClassifier` stays the only model-based classifier.
- The trace records which one chose the route: `route_source=rule|model`.

### 4.4 Bound every turn with the budget that already exists (#507)

**No second budget.** Extend `TaskRunStore.Budget`:

| Limit | Change |
|---|---|
| Rounds (4 / 7 / 9), no-progress stop, `maxToolCalls` | keep as they are |
| A run for every turn | Today only `sendWithTools` opens a run (`track`, `AIProviderService.swift:1472`). A CLI turn reached through `sendWithTools` already runs inside that run (`AIProviderService.swift:1471`, around the CLI call at :1501); it **joins** it. Only a CLI turn started elsewhere opens its own, keyed to its `AgentTurnToken`. `reserveToolCall` gets a new signature, `reserveToolCall(token:)`, so MCP calls (where the task-local `activeRunID` is nil) find their run by token |
| Wall-clock | **Enforce `maxWallClockSeconds`.** (1) It is checked in `reserveToolCall` and at the start of every provider round. (2) Each tool call runs in an unstructured `Task { }`, which keeps the task-locals (`UnattendedRun.current`, `TaskRunStore.activeRunID`, `TurnUserText.current`, `TurnRecorder.current`); only `Task.detached` drops them. It is raced against the deadline with a first-result box like `AsyncTimeout`'s `FirstResultBox`, and `handle.cancel()` is called at the deadline. A task group is **not** used, because it waits for every child to finish (the lesson recorded at `AsyncTimeout.swift:6-11`), and neither is `AsyncTimeout` itself, which detaches. A tool that never reaches a cancellation point is **abandoned, not stopped**: the turn says "stopped; <tool> may still finish", and the tool's late result is logged but not returned to the model. (3) Time waiting on an approval card does not count: `TaskRunStore.pauseClock(token)` / `resumeClock(token)` are called by every place that shows a card (`AICapabilityApprovalCenter`, the `OutboundGate` card, `TerminalAIBridge`'s approval, menu consent). (4) **Provider requests count too.** `sendRound` and `streamRound`, including the stream-to-buffered fallback (`AIProviderToolLoops.swift:230-240`), are raced against the remaining deadline the same way as tool calls. A round that would finish past the limit is cancelled, and a final-text reply that arrives after the limit is not reported as a normal completion: the turn stops with the wall-clock reason. (5) A CLI process gets a watchdog rather than a fixed timeout: it ends the process once the run's **unpaused** time passes the limit, so a CLI turn waiting on a card is never killed |
| Tokens | Add `maxTokens` per turn, counted from what the provider reports (`AITokenLedger`). **Tokens, not dollars**, to keep the ledger's existing decision that a price table goes stale (`AITokenLedger.swift:11-15`). Subscription CLIs, Ollama and on-device turns get the wall-clock limit only |

When a limit is hit, the turn stops and shows what was done and why it stopped. It is never a
silent "done". The stop reason is written to the trace (`dorax.stop_reason`).

### 4.5 Replay that runs today's code (#508)

1. **A turn driver.** A scripted mock provider plays back a case's tool calls one round at a time,
   while **today's** code runs around it: route resolution, `toolsAvailable`, `RoundFocusTracker`
   and `dispatch`, with tools mocked. A case passes only if today's harness offers, refuses and runs
   what the case expects. It runs offline, with no key and no network.
2. **Fixtures for the fixed bugs**, as regression guards that pass today:
   - #357 "how many tabs are opened?" (API path) → the tab reader is offered; `run_menu_command`
     is not offered.
   - #235 "what does the browser_console_messages tool return?" → route resolution sends it to the
     model, not browser history.
   - #188 "run curl …" (API path) → no `app_chat_history`. Its on-device half stays with its unit
     tests (§4.6).
3. **The check that can't pass yet:** "#357: `run_menu_command` refused if called on a question
   turn". It is written now and wrapped in `withKnownIssue` (swift-testing), so CI stays green.
   #504 removes the wrapper, which proves the case can tell the difference.
4. **Rule from now on:** every new routing or tool bug gets a driver case that fails on the commit
   before its fix.
5. The replay suite runs inside `./scripts/test.sh`. CI shows it by name, and a run with 0 replay
   tests counts as a failure (`scripts/test.sh` can report a stale pass).

### 4.6 On-device

`OnDeviceToolBridge` tools never reach `dispatch`. Its pre-model guards (#188's shell refusal and
notch timer) and the H5 `OutboundGate` checks stay as they are. #504 doesn't cover it. A later item
can apply the stored `TurnEffect` inside `OnDeviceToolBridge` once its tool set is stable.

### 4.7 Show what a Pet remembers (#509)

A list in the app's Settings shows each Pet memory: the fact, its source, its date and, for an
inferred memory, its confidence. The user can **confirm, edit, pin or delete** each one through
the existing store methods. Combined Chat workspace memory needs new per-record methods
(`deleteWorkspaceFact`, `editWorkspaceFact`), because only whole-workspace load and save exist
today (`AppPetMemory.swift:462-473`).

The list also shows the Pet's Markdown memory (`MarkdownMemoryStore`, which `dorax_remember` writes
to and which Pet prompts include through `contextBlock`, `AppPetMemory.swift:535-588`), one line
per fact, each with a delete button. Dora's global Markdown memory (`appBundleID: nil`, used by
General Chat, `AppPetMemory.swift:535, 558, 588`) appears as its own entry, "Dora (General Chat)",
in the same list. Both stores feed the prompt, so the user sees and deletes in
one place.

**What delete guarantees:** the memory is removed from that store and from every prompt DoraX
builds after that, including the cached prefix (a changed memory changes the prefix). It does
**not** remove copies that live elsewhere: earlier messages in the thread, history a provider
already holds (a resumed CLI session), `turns.log`, saved `ReplayCase` files (sanitized) and solved
skills. The delete confirmation says this in one line.

## 5. What we will not build

- **Specialist agents or a team.** Combined Chat adds scope, not agents. `AGENTS.md` forbids a
  second model loop, registry or approval path.
- **A graph engine.** The steps that must happen in order (lane, approval, run, verify) are short
  and fixed. Plain Swift code is enough, and a framework would hide the order instead of showing it.
- **A second budget, a second shell or MCP classifier, or a price table.** §4.4 extends
  `TaskRunStore.Budget` and counts tokens; §4.2 reuses `TerminalCommandClassifier`,
  `ArgvCommandGate` and `MCPToolSafety`.
- **Clause splitting for mixed turns** (§4.1). It would turn questions into writes until the
  intent checks match whole words.
- **A vector store for memory.** Pet memory is small, typed and has a source.
- **A model judge before 1.0.** The heuristic judge is enough (owner, 2026-11-29).

## 6. Plan

Done one at a time, one issue and one PR each, in this order. CI stays green after every PR.

| # | Issue | Depends on | Done when |
|---|---|---|---|
| 1 | **#508** Turn driver over today's code + regression fixtures + replay suite in CI by name | — | The #357/#235/#188 guards pass; the #357 "refused if called" check is in `withKnownIssue` |
| 2 | **#505** One effect table for every tool, reusing the existing shell and MCP gates | — | Every native tool and every `callTool` name has an entry (test); `run_command`'s effect matches `TerminalCommandClassifier` + `ArgvCommandGate` on their existing test inputs; both `run_capability` checks call `effect(of:)`, so an unknown id gives one answer (test); `MCPToolSafety`'s first-word rule (§4.3) lands here, so `forget_history` is never `.none` on a question turn (test) |
| 3 | **#504** `TurnEffect` stored per turn in `beginTurn`; enforced on the API path, at the top of `DoraXMCPServer.callTool`, on the CLI's own tools, and on solved-skill replay | #505, #508 | `withKnownIssue` removed and the case passes; new driver cases: "minimise the current window" → `.write`; "yes, do it" → `.write`; "what is in report.docx" → `.read`; a `.read` CLI turn calling `dorax_run_shortcut` by name is refused; two concurrent turns keep separate effects; `RoutingPhrasebookTests`, `FrontmostAppTaskPlanTests`, `GeneralChatScopeIntegrityTests` and the suites for `ScopedRoutePolicy`, `AppAdapterManager` and `RoundFocusTracker` still pass; a follow-up pass keeps the first pass's effect (test) |
| 4 | **#506** One word-splitter for single-word intent checks (incl. `isActionRequest`) + `route_source` in the trace | — | A new driver case with a substring trap ("what is the browsertabs tool") fails before the change and passes after it |
| 5 | **#507** A run for every turn (CLI too); enforce wall-clock with approval time paused and a hung tool cancelled; add `maxTokens`; CLI watchdog | — | Tests that fail today: a mocked tool that hangs past the limit is cancelled (or, if it never yields, abandoned with its late result dropped) and the turn stops with a visible reason; time on an open approval card does not count; a CLI MCP call counts against its turn's run |
| 6 | **#509** Pet memory list: confirm / edit / pin / delete, plus workspace fact methods | **B2 #35 merged** (both touch Settings) | Screenshot compared with its reference (`AGENTS.md` UI rule); a deleted memory is not in the next prompt (test) |

**Release gate for this work:** `./scripts/check.sh --full` passes, every critical replay case
passes, and every registered tool has an effect.

**Where it sits:** the owner decides whether this goes before or after the remaining 1.0 B-items
(`00-NOW.md`, Open decisions). Items 1–3 are the ones that matter most for safety.

## 7. Open questions for the owner

1. Order: does this plan go before the remaining B-items (B2 Settings is in progress), or after them?
2. #507 defaults: 120 s wall-clock (the value `Budget` already declares) and a per-turn token cap
   (proposed 200k input + output for API turns)? Both would show in the trace and be changeable in
   Settings ▸ AI.
