# DoraX Agent Harness Audit & Hardening (2026-12-04)

> **Status: Remediated on `claude/harness-audit-hardening`** (cut from `general-chat-agent` @ `a304f9d8`).
> Reviewed via zero-context Goldfish EGM review; two deferred follow-ups (`M2`, `L2`) remain below.

End-to-end audit and hardening pass of the agent turn loop, tool core, side-effect table, approval & unattended gates, read-only enforcement, privacy boundaries, turn budgets, replay tests, and post-spec `Antigravity` (`agy` CLI) / `PrivateContextPolicy` additions.

- **Specs audited against:**
  - [docs/superpowers/specs/2026-11-09-agent-harness-model.md](../superpowers/specs/2026-11-09-agent-harness-model.md)
  - [docs/superpowers/specs/2026-12-01-agent-harness-hardening.md](../superpowers/specs/2026-12-01-agent-harness-hardening.md) (`#504`–`#509`)
  - Post-spec additions on `general-chat-agent`: Antigravity Subscription `agy` CLI (`PR #521`), `PrivateContextPolicy` local-only gates (`#513`–`#517`), and `#504`/`#506`/`#507`/`#509` (`PRs #523, #525, #526, #527`).

---

## 1. Critical Findings — All Resolved

| ID | Defect on `a304f9d8` | Fix & Files | Verification |
|---|---|---|---|
| **C1** | `DoraXMCPServer.callToolUnbudgeted` dropped `suppliedTurnID`, breaking compilation & stale-turn fail-closed check | Restored `suppliedTurnID: String? = nil` parameter and forwarded it from `callTool` and recursive `read_data` ([Context-Dock/Services/DoraXMCPServer.swift](../../Context-Dock/Services/DoraXMCPServer.swift)) | `HarnessAuditHardeningTests` |
| **C2** | `spawn_worker` and `send_keys` executed shell / PTY commands with zero approval card, classifier, or unattended guard | Routed `spawn_worker` through `TerminalAIBridge.shared.authorizeBackgroundCommand` and `send_keys` through `TerminalAIBridge.shared.authorizeSendKeys` ([Context-Dock/AI/AgentToolRegistry.swift](../../Context-Dock/AI/AgentToolRegistry.swift), [Context-Dock/Services/TerminalAIBridge.swift](../../Context-Dock/Services/TerminalAIBridge.swift)) | `HarnessAuditHardeningTests` |
| **C3** | `TerminalAIBridge`, `GeneralAIActionApprovalCenter`, and `AppAdapterManager.ensureMenuConsent` ignored `UnattendedRun`; destructive menu consent granted standing `allowAlways` and had no timeout | Added `AICapabilityApprovalCenter.refusesEveryApprovalUnattended` guards to all three approval centers; removed destructive menu `allowAlways` and added a 60s expiry timer in `ensureMenuConsent` ([Context-Dock/Services/TerminalAIBridge.swift](../../Context-Dock/Services/TerminalAIBridge.swift), [Context-Dock/AI/GeneralAIActionExecutor.swift](../../Context-Dock/AI/GeneralAIActionExecutor.swift), [Context-Dock/Services/AppAdapterManager.swift](../../Context-Dock/Services/AppAdapterManager.swift)) | `HarnessAuditHardeningTests`, `IrreversibleMenuConsentTests` |
| **C4** | `DoraXMCPServer` direct reads (`dorax_selection`, `dorax_screenshot`, `dorax_browser_tabs`, `dorax_find_files`, `look`/`dorax_look`, `dorax_frontmost_app`) skipped `PrivateContextPolicy`, and `dispatch` skipped `effectiveState?.provider` fallback | Enforced `PrivateContextPolicy.mayShare` on direct MCP private reads and fell back to `effectiveState?.provider` in `AgentToolRegistry.dispatch` ([Context-Dock/Services/DoraXMCPServer.swift](../../Context-Dock/Services/DoraXMCPServer.swift), [Context-Dock/AI/AgentToolRegistry.swift](../../Context-Dock/AI/AgentToolRegistry.swift)) | `HarnessAuditHardeningTests` |
| **C5** | Shared `ClaudeCodeChat.turn` skipped `TaskRunStore.shared.registerTurn`, breaking MCP tool budgeting and approval clock-pauses | Registered & unregistered `ClaudeCodeChat.turn` with `TaskRunStore.shared` in `ClaudeCodeCLIService.runOnce` ([Context-Dock/AI/ClaudeCodeCLIService.swift](../../Context-Dock/AI/ClaudeCodeCLIService.swift)) | `TaskRunBudgetTests` |

---

## 2. High Findings — All Resolved

| ID | Defect | Fix & Files |
|---|---|---|
| **H1** | `GeneralChatCapabilityHub.execute` bypassed read-only gate and `DockCore+AIChat` 4-pass fallback loop didn't bind `TurnEffect.$current` | Added `readOnlyRefusal` at entry of `GeneralChatCapabilityHub.execute` ([Context-Dock/AI/GeneralChatCapabilityHub.swift](../../Context-Dock/AI/GeneralChatCapabilityHub.swift)); wrapped fallback loop in `TurnEffect.$current.withValue(TurnEffect.decide(query))` ([Context-Dock/Search/DockCore+AIChat.swift](../../Context-Dock/Search/DockCore+AIChat.swift)) |
| **H2** | `AntigravityCLIService` (`agy`) dropped `refusesChanges` and didn't pass `--mode plan` or track unpaused `TaskRunStore.remainingWallClock` | Threaded `refusesChanges` through `SubscriptionCLIProvider`, bound `TurnEffect`/`--mode plan` when read-only, forwarded `"0s"` timeout, and enforced unpaused `TaskRunStore.remainingWallClock` in `CLIProcess` ([Context-Dock/AI/AntigravityCLIService.swift](../../Context-Dock/AI/AntigravityCLIService.swift), [Context-Dock/AI/SubscriptionCLIProvider.swift](../../Context-Dock/AI/SubscriptionCLIProvider.swift), [Context-Dock/Services/CLIProcess.swift](../../Context-Dock/Services/CLIProcess.swift)) |
| **H3** | `AppScopedChatService` pre-model fast paths (`WorkbenchIntent` + route filtering) ignored `surfaceReadsOnly` on nested `dorax_ask` | Switched both to `Self.queryBlocksWrites(query)` ([Context-Dock/AI/AppScopedChatService.swift](../../Context-Dock/AI/AppScopedChatService.swift)) |
| **H4** | External unattended MCP calls ran outside `UnattendedRun`, and `script`/`dorax_script` skipped `OutboundGate` | Wrapped `!attended` `DoraXMCPServer.callTool` in `withUnattendedRun`, refused unattended `dorax_remember`, and enforced `OutboundGate` on `script`/`dorax_script` ([Context-Dock/Services/DoraXMCPServer.swift](../../Context-Dock/Services/DoraXMCPServer.swift)) |
| **H5** | Streamed OpenAI-family responses skipped `stream_options.include_usage` and left `usage == nil` | Added `stream_options: ["include_usage": true]` and `parseOpenAIUsage` decoding trailing SSE usage chunks ([Context-Dock/AI/Providers/AIProviderStreaming.swift](../../Context-Dock/AI/Providers/AIProviderStreaming.swift)) |
| **H6** | `AppAdapterManager.execute` kept budget clock paused throughout `runChain` execution | Narrowed `pauseClock`/`resumeClock` strictly to the approval wait in `execute` ([Context-Dock/Services/AppAdapterManager.swift](../../Context-Dock/Services/AppAdapterManager.swift)) |
| **H7** | `CodexCLIService` worker path lacked `--ignore-user-config` / `mcp_servers={}` lockdown, `TaskRunStore.track`, and unpaused watchdog | Applied `--ignore-user-config`, `-c mcp_servers={}`, `TaskRunStore.track`, `wall_clock` trace, and unpaused `CLIProcess` watchdog ([Context-Dock/AI/CodexCLIService.swift](../../Context-Dock/AI/CodexCLIService.swift), [Context-Dock/Services/CLIProcess.swift](../../Context-Dock/Services/CLIProcess.swift)) |
| **H8** | `ClaudeCodeCLIService` skipped `ChatHistoryBudget.fit`, lacked process-group kill on Task cancellation, and `AIWorkerRunner` inherited `.write` | Applied `ChatHistoryBudget.fit`, added `withTaskCancellationHandler` process-group `SIGTERM`/`SIGKILL` escalation, and forced `refusesChanges: true` in `AIWorkerRunner` ([Context-Dock/AI/SubscriptionCLIProvider.swift](../../Context-Dock/AI/SubscriptionCLIProvider.swift), [Context-Dock/AI/ClaudeCodeCLIService.swift](../../Context-Dock/AI/ClaudeCodeCLIService.swift), [Context-Dock/AI/Workers/AIWorkerRunner.swift](../../Context-Dock/AI/Workers/AIWorkerRunner.swift)) |
| **H9** | Mutating `open`, `networksetup -set*`, arg-taking `git branch`/`git tag` matched `safePatterns` as `.none` | Restricted `safePatterns` to strictly read-only invocations ([Context-Dock/Services/TerminalCommandClassifier.swift](../../Context-Dock/Services/TerminalCommandClassifier.swift)) |
| **H10** | `MCPToolSafety` missed acronym-to-PascalCase boundaries (`getURLDelete`) and decoded/ignored server `annotations` | Split acronym-to-PascalCase boundaries (`URLDelete` -> `url`, `delete`), decoded `MCPTool.annotations`, and enforced strict `readOnlyHint`/`destructiveHint` checks ([Context-Dock/Services/MCPRuntime.swift](../../Context-Dock/Services/MCPRuntime.swift), [Context-Dock/Services/MCPClient.swift](../../Context-Dock/Services/MCPClient.swift), [Context-Dock/AI/ToolEffect.swift](../../Context-Dock/AI/ToolEffect.swift)) |
| **H11** | Remaining substring `contains()`/`hasPrefix()` misfires (`"academy notes"`, `"what is curl?"`, `"alarmist"`, `"table"`, `"blink chase"`, terminal `"list?"` nouns) | Migrated classifiers to `DataLane.wordSet` / `DataLane.containsPhrase` with `"list"` noun-preceder guard ([Context-Dock/AI/ReadOnlyDataRouter.swift](../../Context-Dock/AI/ReadOnlyDataRouter.swift), [Context-Dock/AI/FrontmostAppTaskPlan.swift](../../Context-Dock/AI/FrontmostAppTaskPlan.swift), [Context-Dock/Search/DockCore+AIChat.swift](../../Context-Dock/Search/DockCore+AIChat.swift), [Context-Dock/Search/UnifiedIntentClassifier.swift](../../Context-Dock/Search/UnifiedIntentClassifier.swift)) |
| **H12** | (1) `ApprovalCenter` command receipt ID collision & missing `approveAlways` journal cleanup; (2) on-device `EventKit`/menu/adapter write gates; (3) `MarkdownMemoryStore.deleteFact` line-shift bug & unstable un-timestamped Pet IDs | (1) Per-request `command.id.uuidString` & `isNew`/journal cleanup ([Context-Dock/AI/ApprovalCenter.swift](../../Context-Dock/AI/ApprovalCenter.swift)); (2) read-only filtering & capability/menu approval gates on on-device tools ([Context-Dock/Services/OnDeviceToolBridge.swift](../../Context-Dock/Services/OnDeviceToolBridge.swift), [Context-Dock/Services/EventKitTools.swift](../../Context-Dock/Services/EventKitTools.swift)); (3) exact-text `deleteFact` + search fallback and timestamp-free fallback ID ([Context-Dock/Services/MarkdownMemoryStore.swift](../../Context-Dock/Services/MarkdownMemoryStore.swift), [Context-Dock/AI/AppPetMemory.swift](../../Context-Dock/AI/AppPetMemory.swift)) |

---

## 3. Medium, Low & Zero-Context Goldfish Findings

- **Resolved Medium & Low items:**
  - **M1:** Stale/ended `AgentTurnToken` fails closed across `DoraXMCPServer.callToolUnbudgeted` and `AgentToolRegistry.dispatch`.
  - **M3:** `AIPrivacyApprovalCenter.request` pauses/resumes active run clock ([Context-Dock/AI/AISafetyPolicy.swift](../../Context-Dock/AI/AISafetyPolicy.swift)).
  - **M4:** `TaskRunStore.runWithBudgetDeadline` checks pre-attach cancellation cleanly ([Context-Dock/AI/TaskRunStore.swift](../../Context-Dock/AI/TaskRunStore.swift)).
  - **M5:** Skips `ScopedTurnRunner`/`DockCore+AIChat` follow-up verifiers after budget stops (`TurnRecorder.isBudgetStop`), reserves tool budget in `dispatchCustomTool`, recurses MCP `read_data` via `callToolUnbudgeted`, and terminates Claude Code process groups with `SIGKILL` escalation.
  - **M6:** Non-built-in `SelectionScopeExtensionPolicy` custom scripts default to requiring approval unless statically verified local read-only ([Context-Dock/Services/SelectionScopeExtensionPolicy.swift](../../Context-Dock/Services/SelectionScopeExtensionPolicy.swift)).
  - **M7:** `AIProviderRouter.sendPrepared` applies `PrivateContextPolicy.redact` at entry ([Context-Dock/AI/AIProviderRouter.swift](../../Context-Dock/AI/AIProviderRouter.swift)).
  - **M8:** Exposed `DoraXMCPServer.acceptedToolNames` for `ToolEffectTests` coverage check and logged `noteRouteSource(.rule)` in `AppScopedChatService`.
  - **M9:** Excluded `purpose` in `callSignature` for `run_command`/`spawn_worker`/`send_keys`; raised and enforced `TurnDriverReplayTests` CI/local floor (`19`) in [scripts/test.sh](../../scripts/test.sh) and [.github/workflows/build.yml](../../.github/workflows/build.yml).
  - **M10:** `AppPetMemoryController.promptContextBlock` respects `rootOverride` (`MarkdownMemoryStore(rootOverride:)`).
  - **L1:** `ToolEffectTable` treats `run_command(requires_approval: true)` as at least `.reversible`, and `AIProviderToolLoops` omits `customTools` on read-only turns.
- **Goldfish Zero-Context Review Blockers Resolved (`99a7be6a`):**
  1. Added `"app_chat_history"` to `ToolEffectTable.readTools` (and wired `mcpAnnotations` into `routeEffect` `case "mcpTool"`) so `app.chatHistory.read` is allowed on question turns & read-only surfaces ([Context-Dock/AI/ToolEffect.swift](../../Context-Dock/AI/ToolEffect.swift)).
  2. Added `gate?.writeRefusal`, `TerminalAIBridge.shared.authorizeBackgroundCommand` / `authorizeSendKeys`, `AICapabilityApprovalCenter.refusesEveryApprovalUnattended`, `surfaceReadsOnly`/`query` forwarding, and `CLIAdapterTool` `writeRefusal` across on-device tools (`ShellCommandTool`, `SpawnWorkerTool`, `SendKeysTool`, `ComposeMessageTool`, `CLIAdapterTool` in [Context-Dock/Services/OnDeviceToolBridge.swift](../../Context-Dock/Services/OnDeviceToolBridge.swift)).
  3. Switched the fallback loop in `DockCore+AIChat` to `TurnEffect.decide(query)` and corrected the stale destructive-consent comment in `AppAdapterManager`.

---

## 4. Verification Summary

- `./scripts/check.sh --full` (`claude/harness-audit-hardening` after final code commit `99a7be6a`):
  - Debug build succeeded (`check: build OK`).
  - **4,055 passed**, **2 failed**, 0 skipped across 4,057 executed cases; `./scripts/require-suite.sh TurnDriverReplayTests 19` passed (**19 passed, 0 failed**).
  - The only 2 failures under parallel suite load were pre-existing `< 10s` process-timeout checks (`PluginScriptRunnerTests/aScriptThatHangsIsKilledAtItsTimeout()` at `11.01s` and `ShellProcessTests/timeoutKillsProcess()` at `34.63s`); running those two suites in isolation passed (**9 passed, 0 failed**).
- Targeted regression suites:
  - [Context-DockTests/HarnessAuditHardeningTests.swift](../../Context-DockTests/HarnessAuditHardeningTests.swift) (`14` `@Test` cases), [Context-DockTests/ToolEffectTests.swift](../../Context-DockTests/ToolEffectTests.swift), and [Context-DockTests/TurnDriverReplayTests.swift](../../Context-DockTests/TurnDriverReplayTests.swift) (`19` `@Test` cases): **45 passed, 0 failed**.
  - [Context-DockTests/DoraXMCPServerTests.swift](../../Context-DockTests/DoraXMCPServerTests.swift) + [HarnessAuditHardeningTests.swift](../../Context-DockTests/HarnessAuditHardeningTests.swift): **16 passed, 0 failed** after isolating `startIfEnabled(defaults:)` from `UserDefaults.standard` so running tests no longer clears `doraxMCPServerEnabled` (and fixed locale comma formatting `8,213` → `8213` in [AIProviderDiagnosticsView.swift](../../Context-Dock/UI/Settings/AIProviderDiagnosticsView.swift)).
- Live hand-check against running Debug app (`127.0.0.1:8213/mcp` + Corner):
  - Verified Bearer auth (`401` unauthenticated), `tools/list` (`18` tools), read-only `dorax_frontmost_app`, unattended refusals (`dorax_remember`, `dorax_write_output_file`, tainted `script`), fail-closed stale `X-DoraX-Turn-ID`, and `corner.sh general`/`hide`.

---

## 5. Deferred Follow-Ups

- **M2 — Remaining process-wide singletons:** `AgentToolRegistry.offeredRoutes`, `lastNoRouteOptions`, and `DoraXMCPServer.capabilityTurn` remain shared across turns; move route state into `TurnState` and key `capabilityTurn` by `turn.id`.
- **L2 — Drive `runToolLoop` directly in `TurnDriver`:** Refactor `Context-DockTests/TurnDriver.swift` to exercise `AIProviderService.runToolLoop` end-to-end with a mock transport instead of stepping `schemas`/`RoundFocusTracker`/`dispatch` manually.
