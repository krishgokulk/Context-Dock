# Skydive Computer Use P0 — route audit

> **Status: current audit — implementation not started.** Last checked: 2026-12-16.
> Scope: Context-Dock computer-use execution, approval, observation, verification,
> receipts, takeover and failure paths on `general-chat-agent`.

## Executive finding

[code] Context-Dock has a useful ranked route system and several strong local safeguards, but it
does not yet have one trustworthy execution contract. Typed tool calls converge at
`ScopedCommandExecutor`; General Chat candidates have a second executor and verification
[code] layer; provider loops and prose recovery add additional entry points. The routes commonly
return executor success (`Bool`, exit code, or a successful `AgentToolResult`) before a
semantic postcondition exists.

[owner] The P0 boundary is therefore consolidation, not live visual streaming. This is the accepted
Skydive-plan requirement from llmbrain docs `skydive-computer-use-implementation-plan` and
`skydive-computer-use-proposal` (retrieved 2026-12-16). Before #69–#71,
every cross-app action must produce one typed outcome and one receipt under a target-bound
session:

```text
resolve scope and target → authorize → approve if required → execute one action
→ observe after settle → verify semantic postcondition → receipt → verified/unverified/
contradicted result, or a separate blocked/cancelled authorization outcome
```

[owner] The canonical verification vocabulary is `verified`, `unverified`, `contradicted` and
`notApplicable` in the current code (`VerificationStatus.swift:23-44`); the accepted observe–act–
verify contract narrows semantic proof to `verified`, `unverified` or `contradicted`. `blocked`,
`cancelled` and `interrupted` are action/authorization dispositions, not verification statuses, and
must not be rendered as proof of a postcondition.

## What was audited

[code] The audit covers the accepted Skydive plan's route order (native/headless, script, menu,
AX, keyboard, targeted visual, pixel), plus provider and surface entry points. Evidence was
read after graphify queries for the execution spine and canonical symbols. Line ranges below
refer to immutable source snapshot `ea1e0aa1` (the parent of the audit-only commit in this PR); they are
intentionally specific enough to re-check during #69.

Claims tagged `[code]` are direct source findings; `[owner]` records an accepted-plan or
acceptance requirement; `[?]` marks an unresolved path that must be traced before its route is
allowed to claim verification.

### Evidence index

- [code] `ScopedCommandExecutor.swift:60-83,90-164,201-294` — typed route dispatch, MCP read-only gate,
  shell hand-off and terminal-panel success claim.
- [code] `GeneralAIActionExecutor.swift:181-287,289-412,680-747` — approval contract, route-local
  verification outcomes, `.notApplicable` coverage and verified-menu/AX fallback execution.
- [code] `ComputerUseSession.swift:16-85` — global Computer Use UI state, Stop cooldown and Escape
  monitor; no canonical target/session contract.
- [code] `ComputerUseAXTools.swift:96-177,280-437,442-500` — bundle-keyed AX handles, AX action/readback,
  consent and bundle resolution.
- [code] `ComputerUseVision.swift:24-116` — bundle-keyed OCR/pixel targets, largest-window selection,
  global screen coordinates and CGEvent delivery.
- [code] `ComputerUseTool.swift:26-180` and `ComputerUseFallback.swift:19-79` — `operate_app`,
  activation/launch and fallback entry points.
- [code] `SynthesizedScriptTool.swift:163-278` — grant/scope/frontmost resolution, approval, timeout
  and exit-code-based script result.
- [code] `MenuExecutionCoordinator.swift:324-337,380-437` — standalone receipt and live menu/AX
  execution behavior.
- [code] `TaskRunStore.swift:111-181,542-659` — run/receipt schema, status mapping and standalone
  completion from executor receipts.
- [code] `ScopedTurnRunner.swift:317-410`, `AgentAnswerVerifier.swift:71-306` — recovery and typed
  verification passes constrained by available verifier tools.
- [code] `AIProviderToolLoops.swift:125-480` and `AppScopedChatService.swift:380-525` — provider
  budgets/verification labeling and user-facing fallback claims.
- [code] `FrontmostAppTaskPlan.swift:71-220`, `ComputerUseConsentStore.swift` and
  `ComputerUseApproval.swift` — scope/allowed tools and approval/consent boundaries.
- [code] `GlobalContextEngine.swift:113-230` and `WindowManagementService.swift:155-180` — direct
  Global Context menu/window executors that bypass the provider tool route.
- [code] `SelectionActionSource.swift:40-60`, `FinderActionService.swift:14-49,89-128` — selection,
  Finder open-with and destructive Bin actions returning local `Bool`/result shapes.
- [code] `DoraxPackV3Runtime.swift:431-510,549-620,789-1000` — native, dynamic, CLI, script and
  item-action pack routes with cache/log output and no shared semantic receipt boundary.
- [code] `AppWindowSnapshotService.swift:20-120,140-180` — bundle-keyed ScreenCaptureKit snapshots
  and window rows with freshness/permission behavior.
- [code] `ScreenCaptureService.swift:22-85,149-170` and `InteractiveCaptureOverlay.swift:9-120` —
  screenshot/text/area capture, permission and temporary-file paths.
- [code] `CaptureCapabilities.swift:21-99`, `AICapabilityRegistry.swift:438-465`,
  `OnDeviceToolBridge.swift:1439-1475` — model-reachable capture capabilities and the on-device
  whole-screen OCR tool.
- [code] `DoraXMCPServer.swift:531-589,734-748,1050-1107,1245-1247,1580-1597` — MCP `look`
  screen mode and `dorax_screenshot`, including private-read gating and temporary whole-screen
  capture.
- [code] `GeneralChatWindowModel.swift:865-925,1224-1332`, `AppScopedChatService.swift:2650-2699` — Combined Chat membership/thread creation,
  participant persistence; receipt propagation still needs an execution-spine trace.
- [code] `AppScopedChatService.swift:415-453` and `VerificationStatus.swift:23-44` — `.notApplicable`
  is rendered as `Done` for trivial action output even though `claimsSuccess` is false.

## Route matrix

| Route / entry point | Authorization and target | Executor and observation | Verification / receipt | P0 finding |
|---|---|---|---|---|
| [code] Native API / local-data capability | Capability authorization and app scope; capability-specific inputs | `AICapabilityRegistry` dispatches native app/data handlers; some handlers perform their own read-back (`AICapabilityRegistry.swift:195-224`, `GeneralAIActionExecutor.swift:854-862`) | `GeneralAIActionExecutor.verifyCapability`; `TaskRunStore` receipts when routed through the turn | Best foundation, but coverage is capability-specific and direct/standalone calls do not share one result type. |
| [code] Adapter action | `ScopedCommandExecutor.runAdapterAction` checks app access and installed adapter | `AppAdapterManager.execute` with scoped AX context | Adapter result is returned as executor `Bool`; General AI verification is `.notApplicable` when no capability verifier matches | Adapter success is not proof of the requested state. |
| [code] MCP | `ScopedCommandExecutor.runMCP` validates invocation and permits clearly read-only MCP tools; General AI and `DoraXMCPServer.callToolUnbudgeted` are separate routes (`ScopedCommandExecutor.swift:205-239`, `DoraXMCPServer.swift:1030-1038`) | `MCPRuntime`, capability authorization, or direct `DoraXMCPServer` dispatch | Provider output is accepted; General AI verification explicitly has no second MCP read-back; direct server calls return tool output/receipts | MCP server output is not a host-owned semantic proof. Write/unknown-risk routing is safer than the read path, but the outcome contract is split. |
| [code] CLI / shell | Scoped CLI executable check in `ScopedCommandExecutor`; terminal approval path; General AI candidate approval | `TerminalCommandExecutor`, thread terminal, or provider loop | `CommandOutcomeVerifier` is wired for some General AI CLI candidates, but not uniformly across scoped/prose recovery; exit 0 remains executor success elsewhere | A process exit is not a domain postcondition. Terminal hand-off currently reports the hand-off as success, not the underlying task. |
| [code] Synthesized AppleScript/JXA | `SynthesizedScriptRunner` resolves app from grants/scope/frontmost app; AGENT.md delete heuristic; high-risk approval card | `PluginScriptRunner`, 30-second timeout | Exit code/stdout/stderr become `AgentToolResult.success`; no general semantic read-back | Approval is present, but script content, target window and postcondition are not represented by a common session outcome. |
| [code] Cached/live menu command | App access policy and route-specific consent; live path resolves an enabled menu item by bundle/PID | `AppAdapterManager.runMenuPath` or `MenuExecutionCoordinator.executeVerifiedMenuAction`; activates app and refreshes live menus | General AI can snapshot windows/tabs before and compare after; deterministic coordinator also writes standalone receipts | Strongest route when using the live verifier, but duplicate paths have different truth claims. Legacy path records success even when `actionSent` is false and AX fallback is only dispatched (`MenuExecutionCoordinator.swift:324-337`). |
| [code] Keyboard shortcut | Candidate approval/access policy; menu route resolves shortcut and PID | `AXMenuReader.executeShortcut` / CGEvent | Menu/tab verifier may apply only when candidate state was captured | Shortcut delivery proves an event was posted, not that the command changed state. |
| [code] AX snapshot | Accessibility permission, app bundle resolution, consent | `AXSnapshotter.take` reads focused/first window and stores handles | Snapshot is observation, not verification; handles are keyed by bundle ID (`ComputerUseAXTools.swift:96-177`) | No process/window identity in the target, so an old handle can outlive the intended window/process. |
| [code] AX action | Accessibility permission, consent, per-step approval for configured modes; destructive labels are denied | `ComputerUseAXRunner.act` performs press/focus/set value | Text input reads back exact AX value; click/focus returns success after dispatch plus descriptive before/after evidence and fresh snapshot (`ComputerUseAXTools.swift:280-437`) | No typed semantic postcondition for click/focus; success can mean the event was accepted, not that the requested state exists. |
| [code] Targeted OCR / pixel | Screen Recording permission; every pixel action asks approval; OCR chooses largest matching on-screen window | `ComputerUseVision.read`, then CGEvent click/type to PID | No semantic verifier; target cache is bundle-keyed and points are global screen coordinates (`ComputerUseVision.swift:24-116`) | Process/window binding and postcondition are missing. A fresh OCR observation is necessary but not sufficient. |
| [code] `operate_app` / ComputerUse fallback | App-scoped tool; can start and activate the app; consent and target resolver | `ComputerUseRunner` reads live menus and calls menu execution; `ComputerUseFallback` offers it when an action turn ran nothing | Returns `AgentToolResult`; fallback appends the result to the model answer, not a canonical typed action receipt | General Chat, App Pet and provider directive paths can reach this through different wrappers. The fallback is user-visible, but not one session boundary. |
| [code] App launch / open / activate | General AI resolves a bundle ID and launches or activates the selected app; direct open routes resolve a target app or URL | `GeneralAIActionExecutor.executeAppLaunch`/`launchAndActivate` (`GeneralAIActionExecutor.swift:537-547,957-983`) and `CrossAppNLHandler.openInApp` (`CrossAppNLHandler.swift:402-420`) | Launch returns `GeneralAIActionResult.success` after activation confirmation; open-in-app returns a success string after `NSWorkspace.open`, with no semantic destination read-back or shared receipt | Launch/open is a separate cross-app side-effect family and must enter the canonical session with exact bundle/window target, approval disposition and post-open verification. |
| [code] Saved-skill replay | `SolvedSkillMatch.run` binds a skill to an app or selection scope and dispatches each replayed call through the registry context | `SolvedSkillMatch.replayRoute`/`run`/`replay` (`SolvedSkillMatch.swift:53-77,142-207,259-300`) | Every successful call is appended as `DoraXActionReceipt(success: true)` from executor output; replay does not attach a semantic verification status | Saved skills can replay capability, menu and MCP writes/reads; they need the same fresh approval, target binding, verifier and receipt distinction as a model turn. |
| [code] Global Context menu/window actions | Cached descriptor carries bundle/app/path; execution activates or launches the target and may call window control | `GlobalContextEngine.verifyAndExecuteCachedMenu` and `WindowManagementService.executeIfSupported` (`GlobalContextEngine.swift:113-200`, `WindowManagementService.swift:155-180`) | Returns `GlobalMenuExecutionResult`/`Bool`; no shared semantic receipt is created here | Direct Global Context execution is a separate cross-app boundary and must migrate into the canonical session. |
| [code] Selection/Finder actions | Selection snapshot carries bundle ID; Finder direct actions resolve current selection | `SelectionActionSource.runSelectionRow`/`replaceSelection` and `FinderActionService.executeDirectActionIfNeeded` (`SelectionActionSource.swift:40-60`, `FinderActionService.swift:14-49`) | Local `Bool` or `FinderDirectActionResult`; no common verification/receipt contract | Move-to-Bin, Empty-Bin, Open With and pasteback are side effects outside the typed tool result path. |
| [code] Cross-app NL/share routes | `share.send` is high-risk and always approved through the capability registry; the legacy typed parser resolves a contact/app and presents a confirmation message, but its direct execution boundary is separate (`ShareCapabilities.swift:23-64`, `CrossAppNLHandler.swift:144-180`) | `CrossAppNLHandler` dispatches AppleScript Messages, `mailto`, `NSWorkspace` and sharing-picker actions (`CrossAppNLHandler.swift:187-207,278-420`); `ShareIntentRouter` also performs `NSSharingService`/automation actions (`ShareIntentRouter.swift:106-145,195-357`) | Direct paths return user-facing strings such as `✅ Sent`/`✅ Opened` after dispatch; no typed postcondition or participant-attributed receipt is carried by the router (`CrossAppNLHandler.swift:338-343,366-374`, `ShareIntentRouter.swift:200-205,237-268,294-301`) | The model capability has an approval boundary, but legacy/pill/selection callers and the shared router still need canonical target, verification and receipt mapping. |
| [code] Plugin/pack and dynamic actions | Pack config/context and dynamic action store provide inputs; permission gating is route-specific | `DoraxPackV3Runtime.runCommand` / `runItemActionDetailed` (`DoraxPackV3Runtime.swift:431-510,549-620,789-1000`) | Cache/log entries and `DoraxCommandOutput`; success can be native output, CLI/script result or side effect | Pack actions are another direct executor family and need route, approval, target and semantic receipt mapping. |
| [code] Window snapshots and interactive capture | Screen Recording preflight; snapshots and captures are keyed by bundle or temporary URL, not a ComputerUseSession target token | `AppWindowSnapshotService`, `ScreenCaptureService`, `InteractiveCaptureOverlay` (`AppWindowSnapshotService.swift:20-120`, `ScreenCaptureService.swift:22-85`, `InteractiveCaptureOverlay.swift:9-120`) | Image/text/clipboard/toast evidence; no action postcondition or retention/sensitive-region receipt | These are observation/capture paths required by the accepted plan, but they are not yet connected to bounded target expiry or verification. |
| [code] Model-reachable capture capabilities | `CaptureCapabilities` registers medium-risk `capture.text`/`capture.area`; `system.captureScreenshot` validates mode/destination and uses inline approval (`CaptureCapabilities.swift:21-99`, `AICapabilityRegistry.swift:438-465`) | `ScreenCaptureService.capture` and `ChatAttachmentCapture.captureScreenshot`; provider can also invoke `system.captureScreenshot` through `AgentToolRegistry` (`ChatAttachmentCapture.swift:15-95`, `AgentToolRegistry.swift:1331-1343`) | Clipboard change/new file existence is treated as completion; attachment path checks file bytes; no common target/retention/sensitive-region receipt | The accepted observation path is wider than ComputerUseVision: capture capabilities and chat attachments need the same target expiry, privacy and receipt policy. |
| [code] On-device / MCP screen capture | On-device `ScreenCaptureTool` and MCP `look(mode: screen)`/`dorax_screenshot` are private-read paths; MCP applies outbound/private-context gates, but screen capture defaults to the active display | `OnDeviceToolBridge.ScreenCaptureTool.call`, `DoraXMCPServer` look/screenshot dispatch (`OnDeviceToolBridge.swift:1439-1475`, `DoraXMCPServer.swift:1050-1107,1245-1247,1580-1597`) | OCR text or a temporary screenshot path is returned; no target-window binding, sensitive-region filtering, retention receipt or semantic verification | Whole-screen capture does not yet satisfy the plan's targeted-window/privacy boundary in this audit unless explicitly approved and represented as unverified evidence. |
| [code] Provider-native tool loop | Host builds executor and owns budgets/approval; provider receives tool schemas | `AIProviderToolLoops` executes calls, records `ExecutedCommand`, stops on cancellation/budget/no-progress | `isVerification` is inferred for `verify_outcome`; tool output is otherwise executor evidence | Loop-level receipts do not guarantee every route performed post-action verification. |
| [code] Provider prose/directive recovery | `ScopedTurnRunner` sends detected terminal/capability directives through the turn executor and read/write gates | `ScopedCommandExecutor` for shell; `ChatCapabilityCallRecovery` for capability calls | `AgentAnswerVerifier` may prompt for verification or repair; only available typed verifier tools can prove the result | A provider without native tools reaches the same executor for some calls, but route coverage and verification remain narrower than native tool calls. |
| [code] Data/UI lane routing | `RequestLane.decide` selects data versus UI; `LaneCoordinator.prepare` turns it into hidden start/no-focus or visible bring-forward/restore behavior | `RequestLane`/`LanePlan`/`LaneCoordinator` (`DataLane.swift:12-49`, `LanePlan.swift:47-90,117-145`) | `LanePlanTests` assert routing decisions; lane steps are trace text, not semantic action receipts | Reads must stay data-lane and menu/window actions must use UI-lane behavior; the lane decision still needs to be carried into the canonical session and receipt. |
| [code] Data/UI lane routing | `RequestLane.decide` selects data versus UI; `LaneCoordinator.prepare` turns it into hidden start/no-focus or visible bring-forward/restore behavior | `RequestLane`/`LanePlan`/`LaneCoordinator` (`DataLane.swift:12-49`, `LanePlan.swift:47-90,117-145`) | `LanePlanTests` assert routing decisions; lane steps are trace text, not semantic action receipts | Reads must stay data-lane and menu/window actions must use UI-lane behavior; the lane decision still needs to be carried into the canonical session and receipt. |

## Approval and scope boundaries

### General Chat

[code] `FrontmostAppTaskPlan` constrains intent, evidence sources and allowed tools. General Chat can
borrow an explicitly named app for one turn without becoming that App Pet. `GeneralAIActionExecutor`
also requires an explicit `ExecutionApproval` value and records approval provenance. This is a
good caller contract, but it is separate from `ComputerUseConsentStore` and the Computer Use
approval helpers.

### App Pet

[code] The scoped executor is built by `ScopedTurnRunner` with bundle ID, app name, CLI boundary and
approval origin. App Pet gets app-scoped memory and policy, but the same underlying route can
still return a route-local success result. App scope is not semantic verification.

### Combined Chat

[owner] The accepted plan requires explicitly connected participants, each with its own bundle,
permissions, evidence and approval trail. The audited executor interfaces do not expose a
participant/session target object that is carried through every route. This makes Combined
Chat the highest-risk consumer of implicit bundle defaults and receipt merging. The concrete
entry point creates a membership-keyed thread and persists participants in
`GeneralChatWindowModel.openCombination` (`GeneralChatWindowModel.swift:887-925`). [code] On
send, the combined thread is flattened to `extraAppNames` (`GeneralChatWindowModel.swift:1265-1269`),
resolved into a name/bundle `grantedApps` map (`AppScopedChatService.swift:2650-2669`), and passed
to the shared `ScopedTurnRunner` with `approvalOrigin: .window` but without `ParticipantSet`
(`AppScopedChatService.swift:2677-2699`). [code] Receipts are then attached to the turn/result
path (`GeneralChatWindowModel.swift:1307-1332`), not keyed by participant in the audited call.
[code][owner] This is the concrete boundary required by #70: participant identity is persisted at the surface,
but execution authorization and receipt merge currently carry only names/bundles. [owner] #69
must replace that flattening with a participant/session target object. [code] The shared App Pet
route does apply `AppAccessPolicy` and records blocked receipts before execution
(`AppScopedChatService.swift:309-330`), snapshots menu state for menu actions and records route
receipts (`AppScopedChatService.swift:333-367`), then wraps the turn in `TaskRunStore.track`
(`AppScopedChatService.swift:283-297`). But those calls receive the flattened `grantedApps` map,
not a participant-scoped approval object; `TaskRunStore.mergeReceipts` merges receipts at the run
level (`TaskRunStore.swift:641-659`). [?] The audit cannot claim per-participant approval,
evidence or receipt attribution until each route's explicit bundle override and approval record is
traced or rejected by #69.

### Computer Use consent

[code] `ComputerUseConsentStore` is per bundle ID and has off, ask-each-step and one-shot grants.
`ComputerUseAXRunner.ensureConsent` consumes one-shot grants before execution and asks for
first-use/per-step consent. This protects authorization, but consent is not a target lock and
does not expire automatically on process/window change.

## Verification gaps and unsafe claims

1. **[code] No canonical session target.** `ComputerUseSession` is a global UI pill with an app name,
   bundle ID and 30-second Stop cooldown (`ComputerUseSession.swift:16-85`). It has no session
   ID, PID, window identity, lifecycle, action budget, deadline or cancellation token.
2. **[code] Stop is not universal cancellation.** Stop prevents later Computer Use AX steps through
   `stopRefusal` (`ComputerUseSession.swift:16-85`, `ComputerUseAXTools.swift:280-437`), but does
   not provide a shared cancellation boundary for menu, adapter, MCP, script, shell, provider loop
   or already-posted CGEvents. There is an Escape monitor, but no user mouse/keyboard takeover
   monitor (`ComputerUseAXTools.swift:442-500`).
3. **[code] Bundle-only stale-target protection.** AX handles and OCR targets are keyed by bundle ID,
   while the accepted plan requires bundle/process/window pinning. A process restart or window
   switch can leave an identifier looking valid.
4. **[code] AX click/focus and pixels lack postconditions.** AX text input has a value read-back;
   click/focus and pixel input return success after dispatch and a descriptive observation.
   “Before/After” text is evidence to the model, not a typed verifier.
5. **[code] Menu duplicate truth paths.** `executeVerifiedMenuAction` returns false when a click does
   not register, but the deterministic coordinator creates a successful standalone receipt in
   both the action-sent and fallback-dispatched cases. This is the concrete form of the #43
   family of spurious menu outcomes (`MenuExecutionCoordinator.swift:324-337,380-437`).
6. **[code] Script success is process success.** Synthesized scripts have approval and timeout, but
   exit code zero/stdout is accepted as success without a requested-state verifier
   (`SynthesizedScriptTool.swift:163-278`).
7. **[code] Verification coverage is asymmetric.** General AI has typed read-backs for selected
   capabilities, menu/tab/window changes and some CLI effects. It explicitly returns
   `.notApplicable` for adapter/API/MCP/automation and AX fallback when no capability verifier
   applies (`GeneralAIActionExecutor.swift:335-412`). In App Pet output, trivial action output
   still takes the `status == .notApplicable` branch and says `Done` (`AppScopedChatService.swift:415-453`),
   even though `VerificationStatus.claimsSuccess` is only true for `.verified`
   (`VerificationStatus.swift:23-44`). This is a concrete false-success gap, not merely missing
   evidence.
8. **[code] Receipts mix executor and verifier evidence.** `TaskRunStore` correctly distinguishes
   `isVerification`, but standalone routes can create completed runs from successful executor
   receipts alone (`TaskRunStore.swift:542-659`). A green executor chip must not be rendered as
   verified evidence.
9. **[code] Provider recovery can overstate completion.** `ScopedTurnRunner` has unperformed-work,
   unverified-work and explicit-verification repair passes, but those passes can only invoke
   the verifier tools exposed to that route. They cannot invent semantic coverage for a route
   that has no verifier (`ScopedTurnRunner.swift:317-410`, `AgentAnswerVerifier.swift:71-306`).
10. **[code] Failure states are not shared.** Budget exhaustion, stale AX IDs, consent refusal,
    route unavailable, contradictory read-back, user stop, app switch and provider cancellation
    are represented by different strings/result shapes across `AgentToolResult`,
    `GlobalMenuExecutionResult`, `FinderDirectActionResult` and `DoraxCommandOutput`
    (`AgentToolResult.swift:1-80`, `GlobalContextEngine.swift:113-230`,
    `FinderActionService.swift:14-49`, `DoraxPackV3Runtime.swift:431-510`). A caller can lose
    the distinction between blocked, attempted-but-unverified and contradicted.

## Minimal consolidation sequence

### P0 — this audit

- [owner] Freeze live visual streaming work until this audit is reviewed.
- [owner] Define one host-owned canonical boundary (`ComputerUseSession` plus the typed action
  outcome/receipt contract) and treat `ScopedCommandExecutor` and `GeneralAIActionExecutor` only
  as migration entry points until every direct route in the matrix is adapted to it. This audit
  intentionally records the current split; it does not bless two permanent execution systems.
- [owner] Inventory and route the direct Global Context, Selection/Finder/share, Window Management and
  Plugin/Pack executors through the same boundary; do not assume provider-tool coverage means
  cross-app coverage.
- [owner] Define a route inventory and verifier coverage table as acceptance evidence.

### P1 — canonical bounded session (#69)

[owner] Introduce one host-owned `ComputerUseSession`/action contract containing session ID,
conversation/surface/participant scope, request intent and `RequestLane`/`LanePlan`, bundle ID, PID, window identity, step and wall-clock
budgets, approval state, cancellation/takeover state and current target token. Every route gets
one authorization → execute → observe → verify → receipt boundary, with intent and lane copied into
the receipt. Invalidate the session on
unexpected app/window/process changes and on Stop/user input.

### P2 — observe–act–verify (#71)

[owner] Require a snapshot before every side effect, exactly one action, bounded settle, fresh snapshot,
typed comparison and one of `verified`, `unverified` or `contradicted`; map current `.notApplicable`
executor results to final `unverified` for actions, and keep
`blocked`, `cancelled` and `interrupted` as separate action dispositions. Move menu,
adapter, script, MCP, CLI, AX and pixel results onto this contract. Keep native/headless routes
first; use pixels only when structured state is insufficient.

### Follow-on phases

- [owner] #73: window-scoped targeted visual collaboration only for active canvas/custom sessions.
- [owner] #74: show the canonical operating state, pause/takeover and evidence in the existing Corner.
- [owner] #72: save learned skills only from verified runs, stripping text, coordinates and transient IDs.

## Tests and acceptance matrix

| Scenario | Required assertion |
|---|---|
| [owner] AX-rich native app | AX target is session/window-bound; click changes a declared semantic value; no change is `unverified` or `contradicted`, never success. |
| [owner] Scriptable app | Approval names the exact app/script; exit 0 without read-back is `unverified`; a matching read-back is `verified`. |
| [owner] Menu-only app | Live menu item is enabled and bound to the target PID; after-state proves the expected window/menu/tab change. |
| [owner] Adapter/capability | Adapter output alone cannot create a verified receipt; capability verifier or explicit `unverified` outcome is required. |
| [owner] MCP read/write | Read-only MCP stays read-only; write/unknown risk cannot bypass host approval; receipt records server/tool and verification status. |
| [owner] CLI/shell | Exit code is executor evidence only; typed filesystem/app-state verifier decides the final outcome. |
| [owner] Custom/canvas app | OCR target expires after observation; pixel click requires approval, active window/PID binding and post-action visual/state evidence. |
| [owner] Capture Text / Capture Area | `capture.text` and `capture.area` require medium-risk approval; cancellation, missing permission and empty OCR/file output are blocked or failed; temporary files/clipboard evidence have explicit retention and source-app fields. |
| [owner] Screenshot capability / attachment capture | `system.captureScreenshot`, `ChatAttachmentCapture`, and window-first overlay bind to an approved target window or explicitly record whole-screen scope; permission denial, cancellation, sensitive-region handling and temporary-file cleanup are observable receipts. |
| [owner] On-device / MCP screenshot | `capture_screen_text`, `look(mode: screen)` and `dorax_screenshot` cannot silently capture the whole display for an unpinned participant; private-read gating, target scope, retention and unverified evidence are recorded. |
| [owner] Global Context / selection / packs | Direct menu/window, Finder/selection/share and plugin/pack actions produce the same approval, target, verification and receipt fields as provider tool calls. |
| [owner] Global Context launch invariant | A Global Context request never silently starts or activates an app outside an explicit target/approval; a rejected or unavailable target is observable as blocked/unverified. |
| [owner] General Chat borrowed-app boundary | A one-turn borrowed-app action keeps General Chat identity and memory, records the borrowed app and approval, and never silently opens or loads that app's App Pet conversation. |
| [owner] Destructive/outbound action | Exact target/payload approval is required; denial produces blocked/cancelled, and no alternate route retries the same write. |
| [owner] App switch during action | Session pauses, invalidates targets and pending approval; no event is sent to the new frontmost app. |
| [owner] Combined Chat participants | Only explicitly connected participants may be targeted; each route records the participant bundle, explicit bundle override, approval origin, evidence and participant-attributed receipt; a multi-app request runs bounded sub-tasks without silently borrowing an unconnected app. |
| [owner] Window/process restart | Old AX/OCR target is rejected; fresh observation is required. |
| [owner] User Stop/Escape | All route executors observe cancellation; no queued next action runs; receipt says stopped/interrupted. |
| [owner] User mouse/keyboard takeover | Agent pauses immediately and requires explicit resume; no background cursor activity continues. |
| [owner] Network/MCP disconnect or route timeout | In-flight work becomes interrupted/unverified, queued work is cancelled, and the receipt identifies disconnect/timeout rather than success; no retry bypasses approval. |
| [owner] App quit/relaunch or permission revocation | Session invalidates target and pending approval immediately; queued/in-flight work stops, requires fresh permission/observation, and records the reason. |
| [owner] Host crash/relaunch or receipt-write failure | If an external side effect may have happened before the host or receipt store fails, recovery must reconcile from fresh observation and report `unverified`; retry is not automatic or approval-free. |
| [owner] Provider without native vision/tools | Prose recovery uses the same typed executor and cannot claim success without the same verifier. |
| [owner] Provider with live vision | Host owns window capture, target expiry, rate/duration bounds and verification; provider never owns authority. |
| [owner] Receipt replay/older data | Older receipts decode; executor success and verification success remain distinct in history/UI. |

[code] Existing tests to extend or map during implementation include `ComputerUseFallbackTests`,
`ComputerUseGateTests`, `FrontmostAppTaskPlanTests`, `ObservedMenuEvidenceTests`,
`ExecutionApprovalTests`, `TaskRunBudgetTests`, `TaskRunHarnessTests`,
`VerificationStatusTests`, `SharedExecutorRouteTests`, `SynthesizedScriptToolTests`,
`MCPApprovalBridgeTests`, `EvidenceSufficiencyRetryToolsTests` and
`ComputerUseAcceptance3AppTypesTests`.

[owner] Executable acceptance mapping (the named test is the minimum harness/fixture to extend;
the receipt assertion is mandatory, and a missing fixture is a failed acceptance item, not a
reason to mark the route verified):

| Scenario group | Test/fixture to extend | Required receipt fields |
|---|---|---|
| AX, menu, keyboard, OCR/pixel | `ComputerUseFallbackTests`, `ObservedMenuEvidenceTests`, `ComputerUseAcceptance3AppTypesTests` | session/target token, bundle/PID/window, approval, before/after evidence, verification status |
| Script, CLI, adapter, capability | `SynthesizedScriptToolTests`, `SharedExecutorRouteTests`, `EvidenceSufficiencyRetryToolsTests` | route kind, exact command/capability, executor result, verifier result, blocked/unverified distinction |
| MCP and provider loops | `MCPApprovalBridgeTests`, `TaskRunHarnessTests`, `TaskRunBudgetTests` | server/tool, risk/approval, cancellation/budget, verification status, retry lineage |
| Capture and screen observation | `ComputerUseAcceptance3AppTypesTests`, capture capability fixtures | target scope, permission, retention/source, temporary artifact cleanup, unverified evidence |
| Saved-skill replay | New `SolvedSkillReplayAcceptanceTests` covering capability, menu and MCP branches; `ReplayCaseTests` remains a model/serialization fixture | fresh approval per side effect, app/selection target, route kind, final verification status, no unconditional success receipt |
| App launch/open | New `LaunchOpenAcceptanceTests` covering existing/new app, activation timeout, missing target, destination read-back and approval | exact bundle/window target, approval disposition, activation result, destination evidence, canonical receipt |
| Live visual collaboration / canvas | New `TargetedVisualCollaborationAcceptanceTests`; `LivePreflightTraceTests` remains trace-only | active window/PID scope, provider negotiation, frame and duration budget, no raw-frame retention, takeover interruption, snapshot fallback, final semantic verification |
| Surface/lane/participants | `FrontmostAppTaskPlanTests`, `LanePlanTests`, plus new `LaneCoordinatorAcceptanceTests` and Combined Chat fixtures | surface/lane, hidden data-lane launch or UI activation/focus restoration, borrowed or participant bundle, approval origin, memory boundary, lane propagation and participant receipt attribution |
| Stop/takeover/lifecycle/failure | `ComputerUseGateTests`, `ComputerUseConsentTests`, `ComputerUseOnceGrantTests`, plus new `ComputerUseFailureRecoveryAcceptanceTests` | separate disconnect/timeout/permission-revoked/app-relaunch/host-crash/receipt-write-failed/takeover cases, invalidated target, no queued action, fresh-observation reconciliation, no approval-free retry |

## Exit criteria for #70

- [owner] This matrix is reviewed against the current source and kept with the draft PR.
- [owner] Each route has one canonical execution boundary or an explicit migration target.
- [owner] Every listed approval and verification gap has a file/symbol reference.
- [owner] The owner accepts the smallest consolidation sequence.
- [owner] No live visual streaming implementation begins before #70 and the bounded session/verification
  contracts (#69–#71) are reviewed.
