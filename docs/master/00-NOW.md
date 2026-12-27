# 00 — Now: the work order and the owner's decisions

> **Why this file exists:** long chat sessions get compacted and forget. Anything decided or
> queued in a chat is written here the same day, so no session — cloud, Mac, Remote Control, the
> 11:00 daily brief — depends on remembering a conversation.
> **Rules:** one task is *In progress* at a time (finish it before the next — `AGENTS.md`).
> When a task merges, move it to *Done* with its PR number and promote the next one. Decisions are
> append-only: never edit an old one, add a new dated line that replaces it.
> GitHub Issues (milestone `1.0`) remain the long backlog; this file is the next few steps.

## In progress

Coordinator (2026-12-16): Gokul delegated DoraX development leadership to Dot. The lead owns the
work order, one active issue, assignment to a coding session, and evidence-based closeout.
A worker uses an isolated worktree and records issue, branch, scope and acceptance checks before
editing. If another agent already owns overlapping work, reconcile its repo-visible evidence first;
do not duplicate, overwrite or reset its changes. The scheduled watch remains read-only and does
not observe private agent sessions. Owner approval remains required for external actions.

**Queue synced at integration HEAD `210d52b8` (2026-12-27):** PRs **#575** (`210d52b8`, Issue **#572**),
**#571** (`2e4be893`, Issue **#57**), **#568** (`84cf3bc3`, Issue **#49**), and **#570**
(`1aa966ea`, Issue **#56** Half 2), along with earlier merges **#569** (`f2478a42`), **#567**
(`4e938c6e`), and **#565** (`da93c374`), are merged on `general-chat-agent` and recorded under
*Done* below.
Issue **#48** (shipped plugins upgrade path) was already implemented in `0c5024a8` and is being
closed out with a `shipped:` search-alias filter fix and `PluginStateStore` survival test; **#343**
was already merged in PR #366. Next active queue item: **#56 (Half 1)** (`menuSnapshotEvidence`
snapshot age cutoff decision). No other issue is currently `in-progress`.

#70, #69, #71, #73,
#74 and #72 are implemented and hand-checked in the integration checkout. #73 uses a DEBUG-only
disposable local fixture to exercise the real ScreenCaptureKit/Vision path without owner data or
network access; #74's shared Corner operating overlay, target pin, verification, takeover and
Stop/Escape paths were checked against that fixture. #72's learned-skill capture is gated on
verified completion, strips private/transient data, and has the P5 acceptance matrix coverage;
do not reopen the completed P3/P4 work unless a new regression is found.

**Other release verification:** B8 (#41) is implemented in the integration checkout at
`55362bf6`, not an unstarted task. Confirm the live Settings flow is off by default, that the
report preview excludes synthetic private data, and that nothing is sent without the user
choosing to submit. Privacy hand-check completed 2026-12-17; no known B8 privacy blocker remains. #51 Global
Extensions and Global Command search is fixed and hand-checked 2026-12-17; the final early-exit
guard now keeps command/extension-only pools eligible for scoring.
App Packs Stage 1 (#76) is implemented on `general-chat-agent` at `a75a8507` (Rex JSON event lifecycle, approval reconciliation, argv-safe pack fallback, and AppScopeCard transport UI). The gate passed; focused Rex tests passed 32/32, the full suite passed 4135/4135, and the committed Rex App Pet card was hand-checked stale → live from a real `rex run` event → disabled. Expiry/changed-target rejection is covered. #72 P5 is now closed; #51 is already verified complete. #43, #49, #50, #54, #57, #65, #554, #556, and #557 are closed below; the next queued task is #572.

**Session closeout:** Log task, tested SHA, code evidence, tests/hand-checks actually run,
remaining gaps and one next action. Distinguish present in checkout from runtime-verified.
Test the real app entry point with safe local data; if a check fails, fix it in the task worktree
and rerun the failed and adjacent checks. Do not advance while a required check is blocked.
Check current Work/Codex allowance after verified closeout; then start the next task in a fresh
session with the issue, tested SHA, acceptance checks and a few code pointers. A fresh session
reduces carried context; it does not restore quota. Use the smallest relevant tool/skill set
and use a specialist only when it adds coverage or resolves a concrete blocker.
**Owner decision, 2026-12-16:** Natural-language actions must not rely on exact-word hits
or keyword lists. Use typed semantic intent + app/board scope and rank real capabilities
by outcome. Exact command IDs or verified menu paths may identify a concrete action
after intent is already known; they must not decide intent or authorize a write.
See [Freeform App Pet: semantic intent and verified drawing](FREEFORM-SEMANTIC-APP-PET.md).

**Release checkout correction:** #41 B8 crash reporting code is present at `55362bf6`;
its privacy hand-check is complete. #51 Global Extensions verification is complete; do not queue it
again. The previous #539 fix-lane note is historical; this update does
not assert its current CI or PR status.

## Queued (next)

- **Ready in builder queue:**
  1. **#56 (Half 1) `menuSnapshotEvidence` snapshot age cutoff decision** — Half 2 (`turn prepared` log for no-native-tools providers) merged in PR #570 (`1aa966ea`); Half 1 (snapshot age label vs gate) remains open in `[Issue #56](https://github.com/krishgokulk/Context-Dock/issues/56)`.
- ~~**#572 `CapabilityRegistry.capabilities(for:)` / `AppAccessPolicy.level(for:)` scope leak**~~ — merged in PR #575 (`210d52b8`): checked bundle-scoped capabilities in `AppAccessPolicy`.
- ~~**#48 Shipped plugins upgrade path**~~ — originally implemented in `0c5024a8` (`PluginShipped`, `PluginEssentials.seed`, `PluginSeedUpgradeTests`); audited and tightened to strip `shipped:` from `PluginSupersession.userVisibleKeywords(of:)` so `GlobalSearchService` does not index the stamp as a search alias, with explicit `PluginStateStore` survival coverage across upgrade and reset (`fix/48-shipped-plugin-upgrade`).
- ~~**#343 App Pets Stage 6 — Bounded proactive behavior**~~ — already merged in PR #366 (2026-11-02); removed from follow-up queue.
- ~~**#49 Corner folder hover card keyboard focus**~~ — merged in PR #568 (`84cf3bc3`): gated `PreviewFolderBrowser` keyboard browsing on `DockKeyRules.folderPreviewAcceptsKeyboard(pointerEnteredCard:)` inside `CornerPinPreviewCard`.
- ~~**#57 Wire `GeneralChatScopeResolver` into Corner / `DockCore` General Chat paths**~~ — merged in PR #571 (`2e4be893`): wired `GeneralChatScopeResolver` and `CrossAppGeneralChatClarifier.ambiguousScopeQuestion(candidates:)` into `DockCore+GeneralAIActions.swift` / `DockCore+AIChat.swift` with `hasAppAdapterOrCapability(for:)` avoiding the #572 quirk.
- ~~**#56 (Half 2) Clarify turn prepared log for no-native-tools providers**~~ — merged in PR #570 (`1aa966ea`): updated `AgentToolRegistry.swift` log line + added offline `ToolLessTypedInvocationTests`. Half 1 (snapshot age label vs gate) remains open in #56.
- ~~**#50 Plugins P1 leftovers**~~ — merged in PR #565 (`da93c374`): gated `props["action"] = .string("set")` on `legacyAction(...) != nil` (`PluginMigration.swift`), warmed `PluginEssentials.seedIfNeeded()` and `PluginRegistry.shared` at launch (`ILauncherApp.configureProductionEnvironment()`), closed `PluginMigration` parity for native providers and custom-list compare/fallback actions, and passed 58/58 focused plugin migration/schema/props tests + `check.sh`.
  [Issue #50](https://github.com/krishgokulk/Context-Dock/issues/50)
- ~~**#554 Finder context-menu entry for DoraX Selection Scope**~~ — merged in PR #562 (`f24c5ddd`): wired
  `INFOPLIST_FILE = "Context-Dock/Info.plist"` in both Debug/Release configs, replaced the stale
  `searchWithContextDock` `NSServices` entry with `Open in DoraX Selection Scope`
  (`openFinderSelectionInScope`, scoped to `com.apple.finder`, `public.item`, `public.file-url`),
  added `NSUpdateDynamicServices()` on launch, validated/deduplicated Finder URLs with explicit
  missing/permission/unsupported/partial-warning errors, added `NSFilenamesPboardType` and
  `.fileURL` pasteboard-item fallbacks, guarded `showCentredSelection` against empty input, and
  added focused tests (`FinderSelectionServiceTests` 10/10, `SelectionScopeModelTests` 11/11).
  Verified `pbs -dump_pboard` registration and live `NSPerformService` single- and multi-file
  selection cards.
  **2026-12-21 · [PR #564](https://github.com/krishgokulk/Context-Dock/pull/564)**
  (merged `8efda5c2`, 2026-12-22) at `6795633e874b0c487b41da3bf0950f95b5ced4dd` on `fix/554-legacy-filename`.
  [CI attempt 2](https://github.com/krishgokulk/Context-Dock/actions/runs/50874990831/attempts/2)
  passed 4,161 tests with zero failures or skips. Xcode 27 beta on the Mac required
  profiles even with CI signing flags. A disposable test cache outside the checkout with
  signing disabled passed build-for-testing and test-without-building, 78/78 (Finder
  Service 11, Selection Scope 11, Corner Selection 56). The shared test database I/O
  error remains unexplained. Local result: `/private/tmp/pr564.yGhoEI/focus.xcresult`.
  Canonical Debug via `CODE_SIGNING_ALLOWED=NO ./scripts/dev-run.sh` at 19:34 GMT,
  binary SHA-256 `159b6b7691ce010d144a49c2d40dad98ccf401059ff0c696b1973adf9d8bc79d`.
  Finder right-click → Services → Open in DoraX Selection Scope showed `report.txt`
  (11 bytes), its trailing-space sibling (23 bytes), and “2 files · Finder” with
  `report.txt` and `second.txt`. Finder did not identify which pasteboard format it used.
  The legacy decoder test covers significant whitespace separately. Studio Copy Result
  action `Probe564` exited 9 after confirmation on one file. DoraX Selection displayed
  “Extension failed: Probe564” and `PR564-EXIT9`. Clipboard change count stayed 1376.
  Removed the action and files and relaunched the same binary. On the same binary (PID 68340),
  Finder Services opened `DoraProbe564yx.txt` (16 bytes). Confirmed Studio actions in
  standalone Selection Scope showed `PR564-SHOW-yx` under `Show564yx` and copied exactly
  `PR564-COPY-yx` via `Copy564yx`. Global Search → `Fail564yx.txt` in the disposable
  Downloads folder → Down → Right opened the separate file sheet with Back to results
  and the Selection Scope mode picker. Clicking `Copy564yx` there ran its exit-9 branch
  and showed “Extension failed: Copy564yx · 1 words” with `PR564-DIAG-yx`. The clipboard
  still matched `PR564-COPY-yx` and change count stayed 1385. Removed both actions and
  files and relaunched the same canonical binary at 19:43 GMT to clear cached actions.
  **Word-count follow-up (2026-12-21)** on the same branch after `6795633e`.
  The file-sheet heading now uses “word” only for one. A Swift check of the edited
  expression passed for 0, 1 and 2. Focused Xcode tests passed 93/93 with no skips
  (the three suites above plus FileRowStepInto and GlobalInlineAndStudio).
  `scripts/check.sh` passed with the existing file-length warning. The canonical Debug
  rebuild via `scripts/dev-run.sh` with signing disabled produced SHA-256
  `b8120cfd22a55fd0ce40136579126d2cb53f0b0187ea45888beecf24d5ff9d10`.
  Global Search → file row → Right → Selection Scope showed “Extension failed: Words564qp · 1 word”
  for `SINGLE564` and “Extension failed: Words564qp · 2 words” for `DOUBLE564 diagnostic`.
  Both Copy Result runs exited 9. Clipboard change count stayed 1389. Removed both files
  and the Studio action and relaunched the same binary.
  [Issue #554](https://github.com/krishgokulk/Context-Dock/issues/554)
- ~~**#556 Verify user-created Selection Scope extensions end-to-end**~~ — merged in PR #561 (`fa7bd2ad`): added the missing
  `OutputPresentation` (`Show Output` / `Copy Result`) picker in Extension Studio
  (`ExtensionStudioBoardCard`, `ExtensionStudioModel`), updated `FileSheetSubmodeView` to run
  user extensions via `executeResult` with failure fallback (never copies failed output),
  status receipts, and cancellation on `leaveFileSubmode()`, isolated `SelectionScopeModel.userExtensionStore`
  for parallel tests, and added focused `runUserExtension` + Studio round-trip tests (76/76 passing).
  [Issue #556](https://github.com/krishgokulk/Context-Dock/issues/556)
- ~~**#557 Prevent duplicate floating launcher under standalone Selection Scope**~~ — fixed in
  PR #560: added `SelectionScopeModel.isStandaloneVisible`, `CornerDockController.hidesChatForSelection`,
  and `toggleStandaloneSelection(from:)`; gated `hasActiveBoard`, `bottomSlots()` (`list`/`prompt`
  including `.notch`), `chatBoards`, `chatSurface`, and hidden-chat key handlers; preserved
  embedded/sheet modes and prior Dock state on close.
  [Issue #557](https://github.com/krishgokulk/Context-Dock/issues/557)
- **Accepted Skydive-style Computer Use plan** ([full repo plan](SKYDIVE-COMPUTER-USE-PLAN.md); canonical llmbrain doc: `skydive-computer-use-implementation-plan`): **#70 P0**, **#69 P1**, **#71 P2**, **#73 P3**, **#74 P4** and **#72 P5** are complete. Do not reopen the completed phases unless a new regression is found.
- **Agent harness model** (spec `docs/superpowers/specs/2026-11-09-agent-harness-model.md`): ~~#408~~ → ~~#409~~ → ~~#410~~ → ~~#411~~ → ~~#413~~ H6 tool core trim complete (all 9/n merged) → ~~#412~~ H5 merged. Owner agreed 2026-11-29 the tool core is small enough.
- **Agent harness hardening** (spec `docs/superpowers/specs/2026-12-01-agent-harness-hardening.md`, PR #511 merged 2026-12-02): ~~#508~~ (PR #512) → ~~#505~~ (PR #514) → ~~#504~~ (PR #523) → ~~#506~~ (PR #525) → ~~#507~~ (PR #526) → ~~#509~~ (PRs #527, #529). All 6 hardening items complete. Runs before the remaining 1.0 B-items (owner-delegated 2026-12-01).
- **Next for 1.0 (after harness hardening):** see *Next, in order* below — ~~#34 B1~~ (PR #502), ~~#35 B2~~ (PRs #503/#510), ~~#37 B4 Privacy~~ (PRs #513/#515/#516/#517), ~~#40 B7 Accessibility~~ (PRs #537/#538), ~~#38 B5 Receipts & history~~ (PR #540), ~~#39 B6 Feedback~~ (PR #541), and ~~#41 B8 Crash reporting~~ (privacy verification complete); #36 B3 Developer ID is deferred to next month.
- **App Packs extension plan (post-#40 B7 & #38 B5, spec `docs/superpowers/specs/2026-12-07-app-packs-extension-plan.md`):** Stage 1 Rex delta & core safeguards (`rex-mcp.py` typed `send_to_rex_pane`/`run_in_rex_pane` + argv-safe fallback + Swift `rex events` `OSC 7501` stream, pre-read gates, `OutboundGate.TurnTaint` barrier, `ApprovalBinding` 60s expiry + tightened `.restored` + non-idempotent reconciliation, optional `DoraXActionReceipt` evidence fields, `"No independent read-back"` chip copy, calm `App Pet` activation row + `AppScopeCard` Pack/`SolvedSkill` sections) → Stage 2 headless `GitHub.doraxpack` via `AppPetID.cli(command: "gh")` + `@App` Combined Chat promotion → Stage 3 `AgenticAIPackBuilder` v2→v3 + MCP/OAuth introspection.
- Labs (E10–E16 model policy, parallel reads, hybrid retrieval, knowledge graph; **#398** App Intents / Siri AI: expose Dock actions `OpenAppPet`, `SwitchScope`, `SummariseContext` — post-1.0, macOS 27.3+)

## Hand-check queue

- **After #73's core visual gate:** Freeform house-sketch follow-up (not a second active issue):
  test semantic paraphrases, correct board binding, preview/insert/verify, no duplicate and
  honest fallback. [Acceptance criteria](FREEFORM-SEMANTIC-APP-PET.md#delivery-sequence-and-acceptance).

- **PR #541 (`#39 B6 · Feedback`):** Open Settings and search `"feedback"` or `"report a problem"`; verify the live preview shows redacted paths, version info, optional turn-log toggle, and pinned bottom action bar. Update/launch: `cd ~/Developer/Context-Dock && ./scripts/main.sh`.
- **PR #540 (`#38 B5 · Receipts & history`):** Run an action in Corner or General Chat, then open Settings and search `"receipts"` or `"history"` to verify today's actions appear with status, verification state, command, and timestamp. Update/launch: `cd ~/Developer/Context-Dock && ./scripts/main.sh`.
- **PRs #537 & #538 (`#40 B7 · Accessibility`):** Turn on VoiceOver (`⌘F5`), run `./scripts/corner.sh general`, and Tab through the General Chat header icon buttons (panel, expand, clear, minimize, pin) so each announces its label; verify Dynamic Type / larger text across Corner, Global Context, and Settings without clipping. Update/launch: `cd ~/Developer/Context-Dock && ./scripts/main.sh`.
- **Known follow-ups:** brain #66 tracks the quota-stopped Antigravity empty-answer investigation (brain #65 closed in PR #559).
- **Harness/Rex integration:** Advanced ▸ Context-Dock MCP Server retains enabled state and shows port `8213`; per-app Connections shows Installed Packs and Live App Actions; Rex dynamic actions and smart menu availability remain available. Antigravity read-only history validation previously returned an empty answer; the quota-stopped investigation is unresolved and is not claimed fixed.
- **App Packs Stage 1 (#76, `a75a8507`):** Rex App Pet card, real JSON event stream (`stale` → `live`), pack disable (`disabled`), argv-safe fallback, approval expiry, and changed-target reconciliation were verified. No follow-up is waiting for this task (#65 closed in PR #559).

- **PR #530:** Settings shortcut search and Show Launcher; create/edit a disposable Creator item across both hosts (expect one saved record and preserved scope); Advanced storage Clear names its target, Cancel preserves data. Update/launch: `cd ~/Developer/Context-Dock && git pull --ff-only && ./scripts/dev-run.sh`.

## Done (most recent first)

- **PR #570 (`1aa966ea`, 2026-12-26):** Issue #56 (Half 2) — clarified `turn prepared` log for no-native-tools providers in `AgentToolRegistry.swift` and added offline `ToolLessTypedInvocationTests`.
- **PR #568 (`84cf3bc3`, 2026-12-26):** Issue #49 — gated `PreviewFolderBrowser` keyboard focus on pointer entry via `DockKeyRules.folderPreviewAcceptsKeyboard(pointerEnteredCard:)` (`CornerPinPreviewCardTests`). Post-merge live build launched cleanly (`./scripts/dev-run.sh`, `pid 75491`, `bottom`/`general` `onScreen: true`, `shellWidth: 520`); physical pointer hover over a folder pin still requires manual pointer interaction.
- **PR #571 (`2e4be893`, 2026-12-26):** Issue #57 — wired `GeneralChatScopeResolver` into `DockCore+GeneralAIActions.swift` and `CrossAppGeneralChatClarifier.ambiguousScopeQuestion(candidates:)` into `DockCore+AIChat.swift` (`GeneralChatScopeResolverTests`, `CrossAppGeneralChatClarifierTests`). Worked around `CapabilityRegistry.capabilities(for:)` global-capability quirk directly; filed follow-up issue **#572**. Post-merge `corner.sh general` opened cleanly (`shellWidth: 520`, `mode: "general"`); live model ambiguity prompt was not sent because the owner's thread was open on ChatGPT Plan usage-limit error.
- **PR #569 (`f2478a42`, 2026-12-22):** Moved pinned micro-pills to the right end of `UnifiedFrontmostBar` with hover unpin `×` (`CornerAppPinsTests`).
- **PR #567 (`4e938c6e`, 2026-12-22):** Task #50 — dispatched the selected row in migrated custom lists and routed eligible plugin results into Global Search.

**Task #50 (2026-12-22, merged PR #565 `da93c374`):**
- Fixed dangling `props["action"] = .string("set")` on slider/toggle migration in `PluginMigration.swift` when `legacyAction` returns `nil` (avoiding `PluginSchema` rule-4 errors on `aiPrompt`).
- Warmed `PluginEssentials.seedIfNeeded()` and `PluginRegistry.shared` at app launch in `ILauncherApp.configureProductionEnvironment()` so first view render avoids synchronous disk enumeration/validation.
- Closed remaining `PluginMigration` parity items for native providers (`wifi`, `bluetooth`, `windows`, `notepad`, `processes`), custom-list compare-row bindings, and `openRow` fallback actions; focused `PluginMigrationTests` + `PluginSchemaTests` + `PluginNodePropsTests` passed 58/58 and `./scripts/check.sh` passed.

**Tasks #554, #556, #557 (2026-12-20–22, merged PRs #564 `8efda5c2`, #562 `f24c5ddd`, #561 `fa7bd2ad`, #560 `a414274e`):**
- **#554/#556 follow-up (PR #564, `8efda5c2`):** Preserved significant whitespace in legacy Finder Services paths, added explicit failure titles for Selection Extension runs without copying failed output, fixed singular word count in file-sheet output, passed CI (`4,161` tests) + focused `93/93`, and live-verified Finder right-click, `Show Output`, `Copy Result`, and exit-9 failure handling on the rebuilt binary.
- **#554 (PR #562):** Wired `Context-Dock/Info.plist` `NSServices` (`Open in DoraX Selection Scope` / `openFinderSelectionInScope`), `NSUpdateDynamicServices()` on launch, pasteboard URL validation/dedup, and `FinderSelectionServiceTests` (10/10) + `SelectionScopeModelTests` (11/11); verified `pbs` registration and `NSPerformService` single/multi-file cards (physical Finder right-click verified in PR #564).
- **#556 (PR #561):** Added `OutputPresentation` (`Show Output` / `Copy Result`) picker in Extension Studio, wired `FileSheetSubmodeView` `executeResult` with copy-on-failure guard, receipts, and cancellation, and passed 76/76 focused tests (live Extension Studio run verified in PR #564).
- **#557 (PR #560):** Added `SelectionScopeModel.isStandaloneVisible` and `CornerDockController.hidesChatForSelection` / `toggleStandaloneSelection(from:)` so standalone Selection Scope suppresses duplicate floating launcher elements while restoring prior Dock state on close.

**Task #65 (2026-12-19, merged PR #559 `6115be23`, tested commit `e4b54f72`, baseline `98c098df`):**
- Distinguished successful empty Rex catalogs from runner/parse/collector failures (`Packs/Rex.doraxpack/commands/catalog.py` nonzero exit on child/parse/timeout failure + `DoraxDynamicActionStore.swift` post-launch `savePersistedCatalog` persistence + in-memory `lastRefreshAttemptAtByPack` failure throttle), and excluded hidden dynamic actions from shadowing native AX menu paths.
- Focused `RexDynamicActionsAndSmartMenusTests` passed 12/12 + mocked `catalog.py` subprocess contract checks + `./scripts/check.sh`.
- Live verification completed before merge (`#65 checked`, PR #559 `#issuecomment-7876199881`): Settings ▸ Apps & Integrations ▸ Rex ▸ Live App Actions (`Split Pane Right` filter + visibility menu), plus live `com.superlogical.rex` native-menu hide/unhide read-back (`corner.sh scope com.superlogical.rex Rex` → `type "New Window"` ranked dynamic `New Window` `#1` when unhidden, `#5` restoring native `File > New Window` when `rex::rex.client.client.window.new` was hidden in `_overrides.json`, and `#1` after cleanup; `bottom` & `centre` `onScreen: true`, `shellWidth: 520`).

**Task #54 (2026-12-18 verification closeout, merged PRs #551 and #552):**
- Confirmed the merged ordinary Finder App Pet path remains model-routed for `convert this to text
  file`, with no `Shortcut: Trigger Rule`, conversion, or external provider action.
- Owner-provided live evidence confirmed Control-S opens DoraX Selection Scope for the selected
  Finder file and shows the expected one-file action card. The synthetic CUA key retry was excluded
  because it cannot reach the global event monitor; this is a test-driver limitation, not a product
  failure.
- The native Finder context-menu entry remains unclaimed and is tracked in #554. The live Selection
  chip and local Extract Text paths were verified post-merge against the disposable fixture.
- Disposable fixtures were removed after attempts. No source changes were required; finish this
  gate before starting #65.
- PR #552 then fixed the reported Extract Text routing defect: deterministic extraction stays local
  and selectable with Copy/Back, explicit AI rows remain chat actions, and user extensions honor
  their declared output mode. CI run `50204754508` passed. Extension live verification remains
  unclaimed because no user-created extension was available and the supported editor route was not
  opened during the hand-check; see #556.

**Task #43 (2026-12-17, integrated on `general-chat-agent`):**
- Traced the user-visible cancellation to General Chat's unconditional approval card for cached
  menu candidates; the existing turn log showed no menu execution record for the old reproduction,
  while the issue's live evidence and executor path identified the `.ask` → cancel branch.
- Reused `AppMenuConsentStore`'s destructive/outbound menu classifier for General Chat and compound
  actions: benign verified-menu clicks use the existing app menu-control grant; destructive,
  outbound, and non-menu routes still ask.
- Focused #43 tests passed 12/12; `./scripts/check.sh` passed. The already-running Safari workflow
  surfaced `New Tab`, executed it, returned to the Safari prompt with no cancellation, and Safari
  read-back showed 6 open tabs. No neutral app was launched.

**Task #72 (2026-12-17, integrated at `4b9cebde`):**
- Learned-skill capture requires `VerificationStatus.verified`, redacts typed values and secure
  fields, and excludes OCR/pixel targets, rows/cells and transient ids from reusable instructions.
- P5 acceptance coverage passes approval/read-back, denied approval, takeover/target invalidation,
  live-vision/snapshot fallback, and the multi-step safe fixture capture path.
- Focused P5 coverage passed 26/26 on the current checkout; `./scripts/check.sh` passed; the
  canonical DEBUG app was rebuilt and the disposable safe canvas fixture reached “live frame
  verified”. No owner data or network access was used.

**Task #71 post-merge hand-check (2026-12-16, PR #547):**
- Launch-only verification was corrected with functional checks. The menu action and harmless
  script action returned explicit `unverified` results because the selected providers had no
  usable app-action/script capability; no action was falsely reported as Done.
- File-move and canvas/pixel checks remain blocked until a provider with Computer Use tools and a
  safe canvas target are available. This is a provider/P3 capability gap, not a P2 loop failure.

**Task #39 (PR #541): B6 · Feedback (2026-12-13):**
- Added Settings Report a Problem (`FeedbackSettingsPage`, `FeedbackPreviewCard`, `ProblemReportBuilder`, `ProblemReportTests`) with path redaction, live preview of what is sent, optional turn log attachment, VoiceOver/Tab focus polish, 812pt card rail alignment, and pinned bottom action bar (`cb922ed7`).

**Task #38 (PR #540): B5 · Receipts & history (2026-12-13):**
- Added Receipts & History in Settings (`ReceiptsHistorySettingsPage`, `ReceiptsHistorySubviews`, `ReceiptsHistoryPresentation`, `ReceiptsHistoryTests`) backed by deterministic `TaskRunStore` receipts across chat turns, direct Corner menus, adapter actions, MCP receipts, and skill replay while respecting `#37` privacy boundaries (`cdba41a6`).

**Task #40 (PRs #537, #538): B7 · Accessibility (2026-12-11):**
- Added VoiceOver labels, values, hints, traits, keyboard navigation, Dynamic Type readability improvements, and approval announcements across Corner/unified dock surfaces, chat cards, approvals, Settings, and General Chat header icon buttons (`ce6ef226`, `3ea949e2`).
- Also merged: **PR #536** (`e35e4b47`, refresh installed apps on activation), **PR #535** (`20c67747`, App Packs v5 extension plan spec), **PR #534** (`00378a00`, Rex local `stdio` MCP, 1-click OAuth 2.1 + PKCE sign-in & universal JSON paste), and **PR #533** (`045327ad`, repo janitor script & skill parity).

**Preserved unmerged items integration (2026-12-06):**
- **Item 1 (`#35 B2` MCP Servers Settings + HTTP/SSE runtime):** Added `MCPServersSettingsPage` (`Settings ▸ Apps & Integrations ▸ MCP Servers`) and `MCPServerAddEditSheet` (`stdio` + `HTTP + SSE` + Rex Community MCP `"superlogical"` preset + Keychain bearer tokens + `Link to Apps…`), upgraded per-app `Connections` (`AppConnectionsView` + `AddMCPServerSheet`) and `PluginsSettingsPage` empty-state onboarding card, implemented end-to-end Streamable HTTP + SSE JSON-RPC 2.0 transport in `MCPClient` (with `MCPRuntime` enable/disable disconnect and `OutboundGate` remote MCP fetch protection in `AgentToolRegistry`), and added `MCPServerConfigTests`.
- **Item 2 (`docs/architecture/PLUGINS.md`):** Documented the shipped `Packs/Rex.doraxpack` headless architecture (`action_catalogs`, `menu_preconditions`, `ToolEffect` read/write split, 25 first-party v3 packs), the proposed `.sidePane` ("mods" panes) spec for owner approval, and PR #530's shared AI Creator workflow.
- **Item 3 (Daily briefs):** Merged `docs/history/daily/2026-11-30.md` and `docs/history/daily/2026-12-01.md` onto `general-chat-agent` and pruned the 4 completed unmerged worktrees.
- **Item 4 (`_archived/*`):** Verified both reversible safety archives (`feat-agent-hand-check` and `fix-privacy-fda-browser-library`) are already strictly superseded by PRs #522 and #530; left untouched as reversible archives.

**Rex dynamic actions and smart menus (2026-12-05, PR #531):** existing commits `7d4e8f17` and `053cc03d` provide dynamic pack action catalogs, headless Rex pack, menu availability, per-app Installed Packs/Live App Actions and Via CLI badges. Combined with harness commits through `80542724`; current Settings/Creator fixes from #530 are retained.

**Task #35 follow-up (PR #530): Settings interiors, Creator parity and safe hand-check tooling (2026-12-05):**
- Implements the [interiors and Creator plan](../superpowers/specs/2026-12-03-settings-interiors-and-creator-parity.md): shared authoring state/save coordination, stable command/selection identities, failure preservation, busy guards, canonical capability execution and Notch-pin migration on rename.
- Source/action navigation, displayed-key shortcut search, responsive integrations, named Advanced sections, launcher preview and targeted maintenance confirmation/results. All eight Settings pages inspected in light/dark; two-way Creator draft handoff/discard and six centre/bottom General/Global states checked live.
- Full combined CI and 47 affected regressions passed. `./scripts/check.sh --full` passed with 4,056 tests, zero failed/skipped; canonical signed app relaunched. Final docs-only CI/merge status is authoritative on [PR #530](https://github.com/krishgokulk/Context-Dock/pull/530).
- Both original dirty worktrees archived reversibly. Privacy/FDA/browser work already shipped in #522 and was not reapplied; all seven original hand-check files were verified byte-for-byte after archival. Unrelated untracked files were left untouched.
- Owner authorized completion and merge, excluding Antigravity Subscription App Capabilities. Screenshot publication remains pending specific external-upload approval; local evidence is preserved. VoiceOver/minimum-size matrix belongs to #40. Owner hand checks in the queue remain unclaimed.

**Task #509 (PRs #527, #529): Pet memory Settings list + collapsible UX (2026-12-04):**
- Added **Pet & Global Memory** in **Settings ▸ Advanced ▸ Storage & Backups** (`PetMemorySettingsSection.swift`, `DataStorageSettingsPage.swift`, `SettingsSearch.swift`) with collapsed-by-default scopes (`Dora (General Chat)`, per-Pet `PetMemoryRecord`s, and Combined Chat workspaces), live search filtering (`Filter memories…`), 8-row pagination (`Show all N memories…`), confirm/edit/pin/delete, per-group `Clear`, and collapsible **Markdown Memory** files.
- Added `deleteWorkspaceFact`, `editWorkspaceFact`, `clearRecords`, `clearWorkspaceFacts`, `listStoredPetIDs`, and `loadAllWorkspaceMemories` in `AppPetMemory.swift`, `loadGlobalFacts`, `deleteFact`, and `clearGlobalFacts` in `MarkdownMemoryStore.swift`, and prompt-deletion/prefix-invalidation tests in `PetMemorySettingsTests.swift`.
**2026-12-04 Harness Audit & Hardening (`claude/harness-audit-hardening`, through `80542724`, integrated in PR #531):**
- Full remediation of all C1–C5, H1–H12, M1, M3–M10, and L1 findings plus zero-context Goldfish review blockers: restored `suppliedTurnID` on `DoraXMCPServer.callToolUnbudgeted` (unblocking HEAD compilation); gated `spawn_worker`/`send_keys` (including `OnDeviceToolBridge` + `CLIAdapterTool` + `ComposeMessageTool`); enforced `UnattendedRun`, `PrivateContextPolicy`, and `OutboundGate` across external MCP & all approval centers; hardened `GeneralChatCapabilityHub`, `AppScopedChatService`, `ClaudeCodeCLIService`, `CodexCLIService`, `AntigravityCLIService`, and streamed OpenAI `usage` tokens; added `app_chat_history` to `ToolEffectTable.readTools`; tightened shell/MCP acronym+annotation/whole-word classifiers & Pet memory `deleteFact`/ID stability; enforced `TurnDriverReplayTests` (`19` cases) and added `HarnessAuditHardeningTests` (`14` cases). Report: [docs/architecture/HARNESS_AUDIT_2026-12-04.md](../architecture/HARNESS_AUDIT_2026-12-04.md).

**Reconciled merges on `general-chat-agent` (`#504`, `#506`, `#507`, `#509`, `#35` redesign):**
- **Task #507 (PR #526, `a304f9d8`):** Enforce `TaskRunStore.Budget` wall-clock, 200k-token cap, and CLI watchdog.
- **Task #509 (PR #527, `01ac28fb`):** Add Pet memory Settings list and workspace fact methods.
- **Task #35 follow-up (PR #522, `0df131e8`):** Settings redesign and Creator parity.
- **Task #506 (PR #525, `f2650d9c`):** One word-splitter (`DataLane.words`) for single-word intent checks + `route_source` in trace.
- **Task #504 (PR #523, `57f6bf4e`):** One read-only gate enforced by the executor across all paths.

**feat(ai,settings): Antigravity Subscription provider via `agy` CLI (PR #521, 2026-12-02):**
- Added `AIProvider.antigravitySubscription` (`AntigravityCLIService.swift`) running Google Antigravity's `agy` CLI directly on the user's Antigravity subscription (no API key or proxy), using an isolated `0o700` temp directory, stripped API/host env, `--sandbox --disable-slash-commands --output-format stream-json --print=<prompt>`, and live `agy models` discovery.
- Added `AntigravitySubscriptionConfigView.swift` in Settings ▸ Ask & Providers (with real `com.google.antigravity` app icon, live status/path, dynamic model picker, privacy notice, Sign in via Terminal, and live test probe), wired across `SubscriptionCLIProvider`, `AIProviderRouter`, `AISafetyPolicy` (Cloud in Settings ▸ Privacy), `Onboarding/Steps/ProviderStep`, and `SettingsSearch` (`antigravity`/`agy`/`subscription` aliases + deferred async open fixing an `NSUndoReplaceCharacters` crash when opening Settings from Global Context).

**Task #505 (PR #514, `96a3c09f`): Harness — one effect table for every tool (2026-12-02):**
- Added `Context-Dock/AI/ToolEffect.swift` (`ToolEffectTable`) unifying side-effect classification across native tools, capabilities, menus, shell (`TerminalCommandClassifier` + `ArgvCommandGate`), MCP tools (`MCPToolSafety` whole-word classification), routes, and adapter actions, with full tool/alias coverage tests (`ToolEffectTests.swift`).

**Task #508 (PR #512, `bdd7ee7c`): Harness — replay turn driver + regression cases (2026-12-02):**
- Added offline replay turn driver (`Context-DockTests/TurnDriver.swift`) and 10 regression cases (`TurnDriverReplayTests.swift`) covering `#357`, `#235`, and `#188`, plus `scripts/require-suite.sh` enforced in `.github/workflows/build.yml`.

**fix(#519) (PR #520, `ae0c4c75`): Handle Apple Event `-1701` as unsupported action (2026-12-02):**
- Mapped OSStatus `-1701` (`errAEDescNotFound`) in `Context-Dock/Services/AppDictionaryEvents.swift` to `"\(appName) doesn't support this action."`.

**Docs (PR #511, `0a6a5709`): Agent harness hardening spec `#504–#509` (2026-12-02):**
- Landed `docs/superpowers/specs/2026-12-01-agent-harness-hardening.md` (rev 7, 5 Goldfish rounds + Codex review) and owner-delegated `#504–#509` sequence & `#507` limits.

**Task #37 (PRs #513, #515, #516, #517): B4 · Privacy — what leaves the Mac + local-only private context (2026-12-01):**
- Added Settings ▸ Privacy overview (`PrivacyOverviewSection.swift`, `PrivacyReport`) listing Local vs Cloud per provider and other network calls (`#513`), and enforced local-only private context gates across prompts, tool results, and chat history (`#515`, `#516`, `#517`).

**PR #416 (`ad9f30ee`): Automatic update and in-window UI perception guidance in `AppKnowledgeSkill` (2026-11-29):**
- Merged `claude/app-knowledge-update-skills` adding automatic update and in-window UI perception guidance for installed app skills.

**Task #35 (PRs #503, #510): B2 Settings (2026-12-01):**
- #503: every Settings page findable from Global Context (`UI/Settings/SettingsSearch.swift`): "settings hotkeys" → Settings › Hotkeys, ↩ opens it.
- #510: sidebar regrouped (General · Find & Ask · Act · System) with the B2 names (Find, Ask & Providers, Act on this, Apps & Integrations, Privacy, Labs); new Labs page (`LabsSettingsPage.swift`) whose switches gate Media Dock, Drop Shelf, Dynamic Notch, coding-agent workers and proactive Pets. Follow-up: Dashboard and Notepad not yet in Labs.

**Task #34 (PR #502): B1 first-run onboarding (2026-11-30, hand-checked by owner):**
- Four-step first-run window (`Context-Dock/UI/Onboarding/`): Welcome, Accessibility (live 1s trust poll, Continue unblocks on grant), Provider (four featured providers → `selectedAIProvider`), Hotkeys (⌘⌘ / ⌥⌥). Gated by `AppSettings.hasCompletedOnboarding`, launched from `ILauncherApp`.

**Task #134 (PR #500): Settings card shows each action's shortcut key (2026-11-29, `e3dfb8f7`):**
- Added `AppScopeActionKeys.display(for:bundleID:record:)` reading `AppMenuCapabilityCache` for `.menubar` actions in `Context-Dock/UI/AppScopeCard.swift`, displaying existing shortcut keys (e.g. `⌘N`, `⇧⌘R`) on the right without inventing bindings for script/shell/URL actions, plus `AppScopeActionKeysTests` and `docs/master/00-DOCK-AND-CORNER.md` parity update.

**fix(ai,tests): Restore built-in system AI capabilities & update stale test expectations (2026-11-29, PR #501):**
- Added `@MainActor static func effectiveCommands()` in `Context-Dock/AI/GlobalCommandCapabilities.swift` so native General Chat live-state reads and approval-backed system capabilities (`Bluetooth`, `Wi-Fi`, `Volume`, `Appearance`, `Keep Awake`, `Sleep`, `Empty Trash`, `Restart...`, `Shut Down...`) still resolve without mutating `SystemCommandsRegistry.shared.commands` or reintroducing launcher/Settings duplicates.
- Updated `AppChatRow.dock` `"dock:"` ID assertions, `GlobalFallbacks` expectations (`finderKind`, deterministic `defineKind` handling), and self-pin `showsTabBar` expectations across `GlobalQueryTests.swift`, `GlobalFallbacksTests.swift`, and `CornerDockPhaseTests.swift`.

**fix(ui,ai,search): Hide Running Apps on Result Sheet/Chat, Top App Pet Dropdown, Skill-Route & Codex Config Fixes, and `sleep` Top Hit Precedence (2026-11-28):**
- **Result Sheet & App Pet UI (`CornerSplitShell.swift`, `CornerDockStrip.swift`, `AppChatPromptPill.swift`, `AppChatMenuBrowsing.swift`, `AppChatAppPins.swift`, `AppChatPromptModel.swift`, `AppChatListCard.swift`):** Kept the running-apps strip exclusive to compact Global prompt/dock mode (`phase == .prompt` / `.dock`), removing it from expanded Result Sheets (`.suggesting`) and the App Pet chat footer (`splitsChat`); turned the top App Pet header into a running-apps dropdown (`switchAppPet`); filtered self-app pins out of `showsTabBar` / `appPinIcons`; guarded `forceOpenChat()` outside Global Context; shortened the compact Global placeholder to `"Search anything…"` so it never clips.
- **App Pet Skill Routing & Codex Configuration (`ChatRouteResolver.swift`, `AppScopedChatService.swift`, `CodexCLIService+Subscription.swift`):** Excluded `AppKnowledgeSkill` background reference skills (`— what this app is`) from executable `.skill` routes and propagated real provider errors instead of masking them behind `"Couldn't apply <skill>."`; added `SubscriptionFailure.invalidConfiguration` (`configurationError(in:)`) so TOML/config parse errors in `~/.codex/config.toml` surface accurately rather than asking for `codex login`.
- **Top Hit Precedence (`GlobalQuery.swift`, `GlobalPickMemory.swift`, `AppChatMenuBrowsing.swift`):** Excluded `.file`/Web rows from `exactHit`/`exactMenuHit`, scoped `exactFolderHit` to top-level home folders, prioritized `doraxPackV3` prefix commands in step 5 regardless of custom pack section titles, and added `preferredTopHit(...)` so 1-count incidental menu picks (e.g. `Preventing Sleep`) or partial picks (`Messages Chats`) never override `Sleep Mac` or exact App `Messages`.

**feat(ui,plugins): Spotlight/Siri Squircle Icons, `Packs/Screenshots.doraxpack`, Examples Removal, `powersleep` Icon & Studio AI Fallback (2026-11-28, `69ff0643`):**
- **Spotlight/Siri Command & Menu Icons + Top Hit Fix (`AppChatListCard.swift`, `UnifiedGlobalContextSupport.swift`, `GlobalContextRow.swift`, `SFSymbolResolver.swift`, `BoardFoot.swift`, `DockCore+GlobalContextActions.swift`, `GlobalQuery.swift`):** Added unified `SpotlightCommandBadgeIcon` (`32×32` glass squircle with semantic SF Symbols + owning-app mini-badges) across App Chat and Global Results, removed the muddy gray wrapper around app icons, replaced `moon.zzz.fill`/`moon.fill` Sleep icons with `powersleep` across `Packs/SystemUtilities.doraxpack` and `PluginEssentials`, and fixed `GlobalQuery.topHit` so exact/prefix app matches (e.g. `Messages`) and global `.doraxpack` v3 commands (e.g. `Sleep Mac`) rank cleanly above incidental menu rows.
- **`Packs/Screenshots.doraxpack` & Global Command Board Polish (`DoraxPackV3Runtime.swift`, `ScopedListPanel.swift`, `ExtensionScopeCard.swift`, `QuickNoteBoardCard.swift`, `NotificationsBoardCard.swift`, `ConversationsBoardCard.swift`, `CapabilitiesSkillsBoardCard.swift`):** Retired legacy 14,500-subprocess `Screenshots` command into fast `os.scandir()` `Packs/Screenshots.doraxpack` (`Browse Screenshots` 80-item gallery, `Capture Area/Window/Screen/Clipboard`, `Open Screenshots Folder`, native `copy_image` & Vision `ocr` actions), added loading/empty states to `ScopedListPanel`, unified `ExtensionHeaderBarState` + `sharesOneCard` across all remaining native Global Command boards.
- **Examples Removal & Studio AI Synthesis Fix (`PluginsSettingsPage.swift`, `PluginCreatorDoor.swift`, `LegacyPluginCleanup.swift`, `ILauncherApp.swift`, `DoraxAppleIntelligenceRunner.swift`, `DoraxPackV3Authoring.swift`, `ExtensionStudioBoardCard.swift`):** Removed the Settings `Examples` section (`Sonos`, `Build Board`, `Sleep`), stopped seeding legacy `PluginEssentials`, bumped `LegacyPluginCleanup` to `v4`, added `DoraxAppleIntelligenceRunner.generateRaw` automatic on-device fallback in `ExtensionStudioModel.generateWithAI` and `DoraxPackV3AIArchitect.proposeUpgrade` with honest error banners instead of fake `echo "Running: ..."` stubs, fixed truncated Studio placeholder, and added live icon squircle preview.

**chore(build,docs): Single Shared DerivedData & Signed App Bundle Across All Agents (`Claude Desktop`, `Claude Code`, `Codex`, `Antigravity`) (2026-11-28):**
- **Shared Canonical Build (`scripts/build-debug.sh`, `scripts/dev-run.sh`, `scripts/test.sh`):** Every worktree and session now builds incrementally into `<main-repo>/.build/XcodeDerivedData` (and tests into `<main-repo>/.build/XcodeTestDerivedData`), updating `~/Developer/Context-Dock/.build/XcodeDerivedData/Build/Products/Debug/Context-Dock.app` (symlinked at `~/Applications/Context-Dock.app`) in place instead of creating multi-GB per-worktree copies or invalidating macOS Accessibility permissions.
- **Disk Cleanup & Rules (`scripts/clean-worktrees.sh`, `AGENTS.md`, `docs/runbooks/my-workspace.md`):** Added `--prune-builds` (and `Context-Dock-check*` cleanup under `--pr`) to reclaim stale per-worktree `.build/` folders, and updated shared agent instructions (`AGENTS.md`) to use in-place `./scripts/main.sh` / `./scripts/dev-run.sh` launches.

**feat(plugins,ui): Direct 1-Step System Actions, Notch + Compact Dock Aura Toast Feedback, Bidirectional Studio `→`/`←` Switching & Verified Creation Flows (2026-11-27, `5844e053`):**
- **Direct 1-Step System Commands (`Packs/SystemUtilities.doraxpack/commands/quick-system.py`, `pack.json`, `AppChatMenuBrowsing.swift`, `UnifiedGlobalContextSupport.swift`):** Promoted `Lock Screen`, `Sleep Mac`, `Empty Trash`, `Restart Mac`, `Shut Down Mac`, and `Toggle Dark Mode` to top-level `mode: "instant"` `.doraxpack` v3 commands executed directly via `invokeV3Command(_:)` (with destructive `NSAlert` confirmation where required), while retaining `Power, Battery & Trash` as the visual dashboard.
- **Dynamic Notch + Compact Dock Aura Rim Feedback (`DynamicNotchLiveActivityView.swift`, `DoraxPackV3Runtime.swift`, `DoraxPackV3SheetView.swift`, `AppChatPromptPill.swift`):** Added `publishTransientToast(...)` pulsing `DockAuraEngine` alongside transient Dynamic Notch wings, mounted `.doraxAuraRim(cornerRadius: shellRadius)` onto the compact Global capsule (`globalBody`), and replaced the inline green status banner strip under the input bar with Notch + Dock outline glow notifications.
- **Bidirectional `→`/`←` Studio Navigation & Unified Save/Install (`ScopedListPanel.swift`, `CornerDockWindow.swift`, `AppChatPromptPill.swift`, `ExtensionStudioBoardCard.swift`, `DevCornerRemote.swift`):** Replaced `cycleHeaderMode` with `stepHeaderMode(_ delta: Int)` so `→` cycles forward and `←` steps cleanly backward across Studio header dropdown modes before returning straight to Global Results; unified `triggerPrimarySave()` + Notch/Aura confirmation across Global Command, Selection Action, App Plugin (v2 + manual v3 + Upgrade + Raycast Import), and Notch Action (URL/AI/Shell).

**feat(plugins,ui): Unified Studio Header Dropdown (`→` Mode Switch), Pack Command Removal/Uninstall & Clean Global Commands Deduplication (2026-11-27, `42075e3e`):**
- **Pack Command Removal, Pack Uninstall & Sticky-Merge Fix (`DoraxPackV3EditorService`, `DoraxPackMediaHelpers`, `DoraxPackV3SheetView`, `ExtensionStudioPackFlows`):** Added `removeCommand(commandID:from:)` and `uninstallUserPack(packID:)` with Settings/Configure controls (`⌘K → Configure Command & Pack` and `Settings ▸ Apps ▸ Global ▸ Actions`); fixed `ExtensionStudioPackFlows` resetting `raycastMergeTargetPackID` when the source URL changes or after Merge/Install so unrelated Raycast extensions never silently merge into an earlier pack.
- **Unified Studio Header Mode Dropdown & `→` Empty-Field Cycling (`ExtensionStudioBoardCard`, `ScopedListPanel`, `CornerDockWindow`, `AppChatPromptPill`):** Replaced the separate 38pt Studio tab row with `ExtensionHeaderBarState` (`Create Extension` leading chip + right-end `App Plugin` / `Global Command` / `Selection Action` / `Notch Action` dropdown) and `ScopedListKeyBridge.cycleHeaderMode` (`→` on empty input).
- **Global Commands Deduplication & Power Grid Completion (`StorePackInstaller`, `SystemCommands`, `Packs/SystemUtilities.doraxpack`, `GlobalIntegrationDetailView`):** Stopped `StorePackInstaller.installV2` from registering duplicate `bash` `SystemCommand` copies for `.doraxpack` v3 packs (`registerGlobalSystemCommands: !pack.metadata.isV3`), added `Restart Mac` / `Shut Down Mac` to `SystemUtilities/system-power.py`, fixed `SystemCommandsRegistry.migratedCommands` re-append bug for `legacyDefaultNames`, and retired 29 legacy/duplicate commands down to the clean core interactive boards.

**feat(plugins,ui): Full Raycast Extension & AI Parity, Selected-AI Runtime, Required Preferences Onboarding & Import Scope Control (2026-11-27, `978afd26`):**
- **User-Selected AI Execution (`DoraxPackV3.swift`, `DoraxPackV3Runtime.swift`):** Added `dorax.ai` native source, `mode == .ai` execution, and script-emitted `{"ai_prompt", "ai_system"}` routing through `AppSettings.shared.selectedAIProvider` (`PanelAssistant.ask` with `DoraxAppleIntelligenceRunner` fallback) alongside `DORAX_ARG_<KEY>` and stdin `arguments` forwarding.
- **Full Raycast `package.json` & AI Parity (`RaycastImporter.swift`):** Maps Raycast `arguments[]` → `DoraxFormField[]`, `menu-bar` → `.notch`, command + root `preferences[]` (`dropdown` options, `checkbox` `boolean` defaults, `file`/`directory`/`password`), `tools[]` → `@pack` `DoraxPackTool` scripts (`tools/<id>.py`), and `ai.instructions` → `AGENT.md`/`SKILL.md`.
- **Explicit Import Scope Selector & Global Command CTA (`ExtensionStudioBoardCard.swift`, `ExtensionStudioPackFlows.swift`):** Added `RaycastImportScopeMode` (`Global Only`, `Global + Frontmost App`, `Frontmost App Only`, `Website Domain`) with running-app/domain pickers and a quick-switch banner from the `Global Command` tab so importing a Raycast extension or script never forces frontmost-app scoping when the user wants a Global Command.
- **Required Preferences Onboarding (`DoraxPackMediaHelpers.swift`, `DoraxPackV3SheetView.swift`):** Added inline `DoraxRequiredPreferencesView` inside `DoraxPackV3SheetView` whenever required Keychain preferences are missing on launch.

**fix(plugins,ui): Inline Keyboard-Navigable Actions Drawer (`→` / `⌘K`), Autoscroll, Real App Icons & `"run"` Drill-Down Support (2026-11-27):**
- **Resilient Action & Icon Decoding (`DoraxPackV3.swift`):** Decodes `type`/`kind` aliases (`"shell"` → `"script"`, `"url"` → `"open"`, `"run"`), `value`/`path`/`url`/`target`, `confirm_message`/`confirm` (auto-enabling red destructive confirmation), arbitrary JSON `payload`, and `DoraxCommandItem.icon_path` (rendering real app/file icons via `NSWorkspace.shared.icon(forFile:)`).
- **Drill-Down `"run"` Actions (`DoraxPackV3Runtime.swift`):** `runItemActionDetailed` handles `"run"` and `"script"` actions with `ctx["action"]` + `DORAX_ACTION` JSON forwarding; JSON stdout (`items`/`detail`) updates the sheet cache live without triggering an overwriting refresh, and `reveal` expands `~`.
- **Raycast-Style Sheet Keyboard Navigation (`DoraxPackV3SheetView.swift`, `DoraxPackMediaHelpers.swift`, `ScopedListPanel.swift`, `AppChatPromptPill.swift`, `CornerDockWindow.swift`):** Wrapped list/grid views in `ScrollViewReader` so `↑`/`↓` autoscroll smoothly; replaced external `.popover` with inline `DoraxInlineActionsDrawer` supporting `→` / `⌘K` open, `↑`/`↓` selection with autoscroll, live search filtering, `↵` execution, and `Esc`/`←` dismiss.

**feat(plugins): Upgrade `Safari` `.doraxpack` v3 (`loris/safari` parity) & Smart Raycast Extension Importer (2026-11-27, `a24c7201`):**
- **Collision-Safe & App-Aware `RaycastImporter` (`RaycastImporter.swift` & `ExtensionStudioPackFlows.swift`):** Detects matching installed macOS `.app` bundles (`detectInstalledApp`) to attach `global` + `appPet` frontmost scoping automatically, auto-suggests merging when an imported Raycast URL/slug matches an existing pack (`suggestedMergePackID`), namespaces standalone imports as `raycast-<slug>` to prevent shadowing built-in packs, fetches Raycast GitHub `README.md` + `src/*.tsx` snippets to synthesize native Python 3.9 scripts via AI (`PanelAssistant`), and provides an `Install & Open` immediate launch flow.
- **Registry Load Precedence Fix (`DoraxPackV3Runtime.swift`):** Reordered `searchDirs` to `[userV2Directory, firstParty Packs/, userV3Directory]` so legacy v2 bundles in `plugins/v2/` can no longer shadow upgraded first-party packs (`Safari`, `Finder`, `Mail`).
- **Upgraded `Packs/Safari.doraxpack` (`v3.1.0`, 9 commands):** Added real working Python 3.9 commands for `Search Safari Tabs` (`switch`/`close`), `Search Safari Bookmarks` (by folder), `Search Safari Reading List` (`Unread`/`Read`), `Search Safari History` (SQLite temp-copy), `Search Safari All`, `Add to Safari Reading List`, `Copy Safari URL to Clipboard`, and `Copy Safari Title as Link` alongside `Open Browser Tabs` and WebContext hooks, with graceful one-click Full Disk Access Settings fallback on `PermissionError`.

**feat(plugins,ui): `Wallpapers` `.doraxpack` v3 Pack, Native Folder/Picture Pickers & Thumbnail Grid/Banner Support (2026-11-27, `d18e5bbd`):**
- **Root-Cause Fix for Broken `Next Wallpaper`:** Retired leftover legacy `plugins/essentials/plugins/next-wallpaper` plugin via `LegacyPluginCleanup` (`completionKey = "doraxpack_v3_legacy_cleanup_v3"`) so Global Context no longer runs a broken hardcoded `~/Pictures/Wallpapers` script.
- **Reusable `.doraxpack` v3 Media & Picker Primitives (`DoraxPackMediaHelpers.swift`, `DoraxPackV3.swift`, `DoraxPackV3Runtime.swift`, `DoraxPackV3SheetView.swift`):** Added `DoraxPreferenceType.directory` and `.file`, `DoraxCommandItem.thumbnailPath` (`thumbnail_path`), `DoraxItemDetail.imagePath` (`image_path`), async downsampled `CGImageSource` thumbnail cache (`DoraxThumbnailCache` / `DoraxThumbnailImage`), `NSOpenPanel` folder/file/multi-image pickers (`DoraxMediaPickers`), `DoraxPreferenceEditorRow`, and item actions `pick_folder`, `pick_files`, and `refresh`.
- **`Packs/Wallpapers.doraxpack` (`#06B6D4`):** Ships `Next Wallpaper`, `Browse Wallpapers` (4-column thumbnail grid), and `Random Wallpaper` (`from __future__ import annotations` for macOS Python 3.9). Auto-detects the active wallpaper folder (including `com.apple.wallpaper/Store/Index.plist` fallback under macOS shuffle/dynamic modes), merges user-chosen folders with individually added pictures (`~/Library/Application Support/Context-Dock/wallpapers/collection`), and lets users switch folders (`⌘O`), add pictures (`⌘I`), or remove added pictures safely via `⌘K`.

**feat(ui,plugins): Unified Raycast Extension Header, Live Selection Summarize Fix & 3 Global `.doraxpack` v3 Packs (2026-11-26, `6d84ffd5`):**
- **Unified Raycast Extension Header (`ExtensionHeaderBarState`):** Stepping into any extension (`DoraxPackV3SheetView`, `ExtensionScopeCard`, `EmojiSymbolsBoardCard`, `ExtensionStudioBoardCard`, Clipboard) mounts `[<] + icon + title (+ count)` on the left and the single-chevron filter dropdown (`All ▾`) + refresh/spinner on the right inside the single `AppChatPromptPill` bar, hiding the bulky `[← Extension Name]` pill, running apps capsule, pin button, and redundant second sheet header.
- **Live Selection Capture for Apple Intelligence (`DoraxAppleIntelligenceRunner`):** `CornerDockWindow` (`showCentred` / `showBottomGlobalContext`) snapshots live highlighted text via Accessibility + WebKit marker + Safari JS bridge before the launcher panel steals focus, clears stale `dorax.appleIntelligence.*` cached output on fresh zero-form runs, and updates `Summarize` instructions for direct concise summaries without meta-commentary.
- **3 New Global `.doraxpack` v3 Packs (`Packs/SystemUtilities.doraxpack`, `Packs/CurrencyConverter.doraxpack`, `Packs/FocusShortcuts.doraxpack`):** Upgraded Appearance, Wi-Fi, Bluetooth, Volume, Keep Awake, Lock/Sleep/Trash, Currency Converter (live `open.er-api.com` + offline cache), Apple Shortcuts runner, and Focus Modes into native Result View packs, retiring duplicate legacy `Currency Converter`.

**feat(plugins): 13 Curated `.doraxpack` v3 Packs, On-Device Apple Intelligence, Phase 1 AI Upgrader & Phase 2 Raycast Importer (2026-11-26):**
- Added native on-device FoundationModels runner `DoraxAppleIntelligenceRunner` (`dorax.appleIntelligence.*`) supporting Proofread, Rewrite, Friendly, Professional, Concise, Summarize, Key Points, Make List, Make Table, Custom Writing Tools, and Ask (zero external API keys).
- Shipped 13 curated `.doraxpack` v3 packs tailored to installed Mac apps/CLIs across Global, Web-App, Native App, and Notch scopes (`AppleIntelligence`, `YouTube`, `GitHub`, `Homebrew`, `Spotify`, `Obsidian`, `Tailscale`, `WhatsApp`, `Claude`, `ChatGPT`, `Messages`, `Notes`, `GoogleDrive`) and updated `Packs/Antigravity.doraxpack` to `com.google.antigravity`.
- Phase 1 (`DoraxPackV3EditorService` + `DoraxPackV3AIArchitect`): Copy-on-Write overrides in `plugins/v3/`, automatic rollback backups in `plugins/v3/.backups/`, `⌘K → Upgrade Pack with AI…`, and in-sheet `[Create | Upgrade AI | Import Raycast]` Studio workflows (`ExtensionStudioBoardCard` + `ExtensionStudioPackFlows`).
- Phase 2 (`RaycastImporter`): Deterministic `@raycast.*` script command parser and local/Store `package.json` extension converter with standalone install or merge-into-existing-pack support.

**feat(plugins): `.doraxpack` v3 Unified Runtime, File-Search Fix, Legacy Cleanup & Flagship ProcessMonitor Pack (2026-11-26, `2ff0e9ed`):**
- Spec: `docs/superpowers/specs/2026-11-26-doraxpack-v3-master-architecture-plan.md`, `docs/architecture/PLUGINS.md`.
- Excluded `graphify-out`, `.cache`, `.git`, `.build`, `DerivedData`, `node_modules`, and 32+-char hex-hash cache files from Global File Search (`FileSearchService`, `FileIndexManager`).
- Added safe `.zip` backup (`LegacyPluginCleanup`) before deleting legacy `extensions.json`, `Extensions/L1-L3`, `plugins/store-packs`, and `Currency`, and retired legacy `Process Monitor` / `Listening Ports` `SystemCommands`.
- Implemented `.doraxpack` v3 schema, Keychain `preferences[]`, permission-gated `$DORAX_CONTEXT` stdin bridge, zero-script `dorax.*` sources, stale-while-revalidate `DoraxPackV3Runtime`, `680×440` `DoraxPackV3SheetView`, `DockAuraEngine`, Notch Live Activities, Swift-prefiltered `DoraxPackHookDispatcher`, and AI Studio v3 templates (`DoraxPackV3Authoring`).
- Migrated all 5 first-party packs (`Finder`, `Safari`, `Mail`, `IINA`, `Antigravity`) to `schema_version: 3` and shipped flagship `Packs/ProcessMonitor.doraxpack`.

**fix(ai): Messages Pet Assist default mode & direct message intent routing (2026-11-25):**
- Resolved Messages Pet misrouting `to "Contact" "message"` to `Search in Messages`.
- Default Mode: Updated `messagesManifest` from locked `read` mode to `assist` mode (`capabilityFilter: .allowAll`) with support for read, search, draft, and send.
- Intent Parsing: Implemented `MessagesAutomation.parseMessageIntent(from:)` parsing command-line / chat style send syntax (supporting standard and smart curly quotes `“”`).
- Action Recognition: Added `to "`, `to `, `tell `, `text `, `msg `, `dm ` to `ChatRouteResolver.isActionRequest` and `ScopedRecordRead.hasExplicitAction`.
- Direct Route Binding: Route resolver binds direct send syntax specifically to `messages.send` and populates `candidate.inputValues` (`recipient`, `body`) before raising the Outbound Approval Card.
- Tests: Added test suite in `MessagesSendWorkflowTests.swift` covering exact syntax, variations, action classification, and route selection.

**Task #397: Foundation Models native image input (PR #497, merged 2026-11-25 as `7ddb1c2c`):**
- Replaced Vision OCR fallback in `OnDeviceToolBridge.swift` with native Foundation Models multimodal image input (`@available(macOS 26.4, *)`) while preserving Vision OCR fallback on older releases.

**Unified Global Launcher, Bounded Search, Green Dots, Window Management & Pinned Actions (PR #499, merged 2026-11-24 as `d8cd8832`):**
- Spec: `docs/superpowers/specs/2026-11-23-unified-global-launcher-and-file-boundaries.md`
- Unified `⌘⌘` / `⌥⌥` Global Context launcher, 0ms `WindowManagementService` layouts, green running-app indicators, pinned action satellite pills & elevation, strict bounded file search, and Siri-style dual AI fallbacks.

**feat(search): Perfectly Order Results in Global Context — The Blueprint (PR #498, merged 2026-11-22 as `12db1943`):**
- Top Hit elevation for Applications: Direct application exact and prefix matches (`safari` -> Safari, `calc` -> Calculator, `term` -> Terminal) elevate immediately to `Top Hit` (row 0).
- Canonical Raycast / Spotlight section hierarchy: Global Context groups sections in deterministic order (Applications -> Commands -> Open tabs -> Menu commands -> Actions -> Window layouts -> Files & Folders -> Web/Contacts/Notes).
- Intra-section ranking: Rows within each section prioritize named app relevance, exact title match, prefix match, and `UsageTracker` frecency.
- Tests: Added test coverage in `GlobalQueryTests.swift` (`anApplicationMatchingQueryIsTheTopHit`) and `GlobalResultSectionTests.swift` (`canonicalSectionOrderRanksApplicationsAboveMenusAndFiles`, `intraSectionPriorityPutsExactAndPrefixMatchesFirst`).

**fix(ui): compact launcher typing, result sheet arrow navigation, and search pill icon (PR #495, merged 2026-11-22 as `72dff9ee`):**
- Compact resting prompt: Launcher stays compact in `.prompt` while typing until `↓` is pressed; sheet opens on `↓` and closes back to `.prompt` on Esc.
- Show Results Capsule: Gated to `.prompt` phase so it displays cleanly beneath the compact pill and disappears when results are open.
- App Icon Sizing: Enlarged search pill result app icon to 38x38 with balanced margins.
- Arrow navigation contract on empty prompt pill: In frontmost App Pet, `↑` opens that app's conversation history; in Global Context, `↑` keeps the prompt pill resting as-is (no-op). `↓` opens the result sheet in both scopes.
- Tests: Added test coverage in `AppChatPromptTests.swift`, `DockKeyRulesTests.swift`, and `CornerDockPhaseTests.swift`.

**#412: H5 Solved skills on-device — offline replay, gate coverage (PR #496, merged 2026-11-22):**
- Wired `SolvedSkillMatch` into both `sendOnDevice` and `streamOnDeviceResponse` as pre-model rungs, enabling matched skills to replay offline without touching language models.
- Closed OutboundGate coverage gaps: `SendKeysTool`, `ExecuteAppMenuIntentTool`, `AddCalendarEventTool`, `AddReminderTool`, `CreateNoteTool` now check the gate; `SearchMailTool` marks reads as untrusted.
- Fixed streaming callback to deliver `onPartial(answer.text)` before `onComplete(answer.text)`.
- Added `OnDeviceSolvedSkillTests` covering skill matching, gate classification, tainted-turn blocking, and budget compliance.

**General AI Chat Scope Integrity & Native OS Fast-Paths (PR #494, merged 2026-11-21 as `1f605179`):**
- Scope isolation: Removed dead frontmost-app identity/skills injection block in General Chat; `effectiveBundleId` evaluates to `""` for `.general` and `.thread` scopes.
- System primitives: Calendar, Notes, and Reminders capabilities registered unconditionally as system primitives in `AICapabilityRegistry`, ungated from MCP toggles in General Chat.
- 0-LLM Window fast-path: Instant window arrangement (`split left`, `maximize`, `tile windows`, `center it`) via `WindowArrangementFastPath` wired in `sendUntraced()` with question rejection ("how do I...").
- Post-update process verification: `ProcessUpdateVerifier` detects when a target app is running via `NSRunningApplication` and returns a clean restart notice.
- Added 28 unit tests across 4 test suites in `GeneralChatScopeIntegrityTests.swift`.

**Unified Spotlight-Pet Surface: intent classifier, ghost text, conversational fallback (PR #493, merged 2026-11-21 as `454f3c7d`):**
- Deterministic <1ms `UnifiedIntentClassifier` (`.navigational`, `.explicitFile`, `.conversational`, `.webResearch`).
- Unified row ranking in `AppChatRowRanker.applyUnifiedAdjustments`: frontmost-app boost (+500), explicit file boost (+50), conversational file penalty (-100).
- Inline gray ghost text autocomplete on TextField (`GhostTextOverlay`), accepted via Tab or →.
- Siri-style zero-match & conversational fallback: `"— Ask Dora (↵)"` ghost text + `"Show Results (↓)"` floating capsule. Return executes direct dispatch to AI chat.
- Added 20+ unit tests in `UnifiedIntentClassifierTests.swift` and 15 tests in `UnifiedRowRankingTests.swift`.

**feat(ui): General AI compact single-line bar, menu navigation fix, and resultsheet layout (PR #492, merged 2026-11-20 as `fa860004`):**
- Single-line compact General AI bar with attach on right; removed Turbo mode pill.
- Prioritized menu navigation on arrow keys so up arrow does not interrupt with AI chat.
- Styled input container when resultsheet is visible with pin at right end; eliminated empty gap in slash resultsheet.

**Task U8 (U8a–U8d): Last-Mile Blueprint Wiring (PR #491, merged 2026-11-20 as `a89495ff`):**
- **U8a (Pack Builder UI & Notch Approval):** Added reusable `OwnerReviewCardView`, wired `PluginCreatorPane.swift` `[+ Create Pack]` to `AgenticAIPackBuilder.build(...)` + `OwnerReviewCard` + `approveAndInstall()`, and presented the card in `DynamicNotchLiveActivityView.swift` on build.
- **U8b (ExtensionHookRegistry & SafariEscalationPolicy Wiring):** Registered `ExtensionHookRegistry` hooks as callable `AICapability` tools in `CapabilityRegistry` (`safari.extractStructured`), wired Safari turns through `SafariEscalationPolicy.decide(for:)` in `AppScopedChatService` and `SafariCapabilityRouter`.
- **U8c (StorePackInstaller.installV2 Atomic Binding):** Atomically registered pack capabilities in `CapabilityRegistry`, linked CLI tools to `TerminalPackageManager`, registered MCP servers in `MCPServerManager`, and loaded modes into `AppPetManifestRegistry`.
- **U8d (Menu Group Cleanup, On-Device Unification & Card Persistence):** Removed 40-item menu commands group from prompt serialization, unified `.onDevice` branch in `DockCore+AIChat.swift` to `AppScopedChatService.send`, and added `Codable` persistence for rich cards/chips/receipts across thread switches.

**#153: E5b On-device prompt budgeting with proactive token trimming (PR #489, merged 2026-11-20 as `dfd0acdd`):**
- Added `OnDevicePromptBudget` with injectable `OnDeviceTokenCounter` protocol and `CharacterTokenCounter` default (~4 chars/token).
- Proactive history trimming: `fittingHistory()` drops oldest history turns until prompt fits within 3,096 tokens (4,096 − 1,000 reply reserve).
- Both non-streaming and streaming on-device paths proactively trim history before building prompt text. Added 12 unit tests in `OnDevicePromptBudgetTests.swift`.

**#152: E5a On-device: keep history, survive overflow, return typed errors (PR #488, merged 2026-11-20 as `5de45a35`):**
- Multi-turn history: `sendToOnDevice` now injects the last 6 turns as a `## Conversation History` block in the system prompt via `sendToOnDeviceAvailable`, matching streaming mode.
- Context window overflow: On `LanguageModelSession.GenerationError.exceededContextWindowSize`, calls `resetOnDeviceSession()` and retries once with history condensed to 2 turns. A second overflow throws `OnDeviceError.contextWindowOverflow` instead of returning raw error strings.
- Typed errors: Introduced `OnDeviceError` enum (`.notAvailable`, `.contextWindowOverflow`, `.generationFailed`) keyed to `QueryFailureKind`. Both streaming and non-streaming now throw typed errors. Added 8 unit tests in `OnDeviceHistoryTests.swift`.

**feat(ui): standalone pin pill and Raycast-style actions dropdown menu in launcher footer (PR #486, merged 2026-11-20 as `84e1ef76`):**
- Redesigns launcher and result board footer in `AppChatListCard.swift` and `AppChatPromptPill.swift`:
  - Dedicated standalone `pin` / `pin.fill` capsule pill at the bottom-right corner.
  - Raycast-style `Actions ⌘K ▾` dropdown menu (Open, Step in, Quick Look, Show in Finder, Copy Link/Path, Pin to Quick Bar, etc.).
  - 1-click preview sidepanel toggle button (`sidebar.trailing` / `⌘B`).
  - Keypress routing: `⌘K` yields to Actions menu when not in `.chat` mode, `⌘B` toggles preview sidepanel.

**#413 H6 (7/n–9/n): Complete H6 tool core trim — retire Mail & Messages hardcoded AgentTools (PR #484, PR #485, 9/n, 2026-11-20):**
- 7/n (PR #484): Retired `send_mail` into `mail.send` (`.high` approval card).
- 8/n (PR #485): Retired `get_messages_conversations` and `search_messages` into `messages.recent` / `messages.search` (`runsWithoutAdapter: true`).
- 9/n: Retired `compose_message` and `send_message` into `messages.compose` / `messages.send` (`runsWithoutAdapter: true`, `.medium` / `.high` approval cards). All hardcoded app tools are now retired from `AgentToolRegistry` and `FrontmostAppTaskPlan`.

**#413 H6 (6/n): Retire `read_unread_mail` & `search_mail` into `mail.unread` / `mail.search` (PR #483, merged 2026-11-20):**
- Removed `read_unread_mail` and `search_mail` from `AgentToolRegistry`, `FrontmostAppTaskPlan`, `OutboundGate.localTools`, `AgentToolNarration`, and `ScopedToolStep`; added `MailReadToolsRetirementTests`.

**fix(ui): unify liquid glass material and prioritize system commands as top hits (PR #482, merged 2026-11-19 as `fdebe5b3`):**
- Unified Liquid Glass material rendering and boosted system commands in launcher top-hit ranking.

**Tasks U7a–U7d: Dynamic Notch + `.doraxpack` v2 unification, Notch pinning, AI authoring & Apple `container` sandbox (PR #480 & PR #481, merged 2026-11-19):**
- U7a–U7b (PR #480, `28082711`): Replaced duplicate `FrontmostAppActions` in `DynamicNotchLiveActivityView` with `WindowManagementService.shared.execute(.left/.fill/.right)`; added `.notch` (`PluginNotchView`: `wing` + `page`) to `PluginPresentation`, `PluginManifest`, `HostTraits`, and `PluginPreviewHarness`.
- U7c–U7d (PR #481, `c6cfec69`): Added `NotchPinStore` + `NotchQuickActionsView` (`[ + Notch ]` capability picker and live action pills), AI notch authoring trigger, and Apple `container` CLI micro-VM sandboxing (`sandbox` field in `PluginAction` / `PluginScriptRunner`).

**Task U6: Documentation Hygiene — archive pre-November superseded specs (PR #479, merged 2026-11-19 as `63997b89`):**
- Archived 11 August–September 2026 exploratory specs from `docs/superpowers/specs/` into `docs/history/specs/` with `docs/history/specs/README.md` and `docs/README.md`.

**Task U5: Dual-Engine Safari Browser Architecture (PR #478, merged 2026-11-19 as `672ea22d`):**
- Added `SafariEscalationPolicy` (Engine 1 `Context-DockExtension` vs Engine 2 `safaridriver --mcp`), `ExtensionHookRegistry`, `SafariExtensionCommandBridge.executeExtensionHook()` with `withheldPageBlock` sensitive-URL check, `SafariBrowserBridge.warmUpTabCacheIfNeeded()`, and `Packs/Safari.doraxpack/page_scripts/extract-article-and-links.js` (20 tests in `SafariDualEngineTests`).

**Task U4: 4-Stage Agentic AI Pack Builder (PR #477, merged 2026-11-19 as `8a4977f9`):**
- Added `AgenticAIPackBuilder.swift` implementing Stage 1 offline bundle/CLI/sdef/menu/IPC introspection, Stage 2 version-cached online docs research, Stage 3 8-channel priority selection, and Stage 4 `0644` staging + `--help` dry-run + `OwnerReviewCard` (`AgenticAIPackBuilderTests`).

**Task U3: Canonical `.doraxpack` v2 format, atomic installer & 5 first-party packs (PR #476, merged 2026-11-19 as `8ef5331b`):**
- Added `DoraxPackV2.swift`, `FirstPartyPacks.swift`, `StorePackInstaller.installV2()`, startup legacy migration, and 5 first-party packs under `Packs/` (`Finder.doraxpack`, `Safari.doraxpack`, `Mail.doraxpack`, `IINA.doraxpack`, `Antigravity.doraxpack`) (`DoraxPackV2Tests`).

**Task U2: General Chat scope isolation, OS primitives & screenshot routing (PR #475, merged 2026-11-19 as `ecce3e67`):**
- Fixed `effectiveBundleId` frontmost-app bleed in `.general`/`.thread` (`U2a`), bypassed `"Enable <App>?"` gate for OS system primitives (`U2c`), routed `"show me my screenshots"` to `AppSettings.shared.captureSaveDirectory` + Spotlight `kMDItemIsScreenCapture == 1` (`U2d`), added `capability_call` directive recovery in `ScopedTurnRunner` (`U2e`), and replaced `fileTerms` with `CapabilityRegistry.impliedToolNames` (`U2f`).

**Task U1: Route Corner App Chat through `AppScopedChatService` (PR #474, merged 2026-11-19 as `02c0c9f7`):**
- Delegated Corner App Chat's cloud-provider turn in `DockCore+AIChat.swift` to `AppScopedChatService.send`, unifying prompt assembly, skill replay, `TurnRecorder`, `SolvedSkillCapture`, and the tool loop (`CornerTurnEngineRoutingTests`).

**#68: Enforce `.menuOnly` outbound gating for Mail and other apps (PR #472, merged 2026-11-18):**
- Added `AppAccessPolicy.allows(_:at:menuPath:)` and updated `ScopedCommandExecutor.runMenu` to block outbound menu paths (`Send`, `Reply`, `Forward`, `Share`) at `.menuOnly`.

**#470: Provider capability profiles — per-provider action tier and mutation handoff notice (PR #471, merged 2026-11-18):**
- Added `ProviderCapabilityProfile` struct (`.full` / `.readOnly` / `.answerOnly` presets + `Tier` enum for settings display).
- `AIProvider.capabilityProfile` maps each provider; `ProviderActionNotice` gates on `profile.canExecuteActions`; Settings shows tier badge.

**#64: Change vocabulary — derive from registry instead of maintaining by hand (PR #469, merged 2026-11-18):**
- Moved 9 capabilities from `dispatchedWithoutPhrasing` into `phrasing`; added "arrange" to `requestsChange` verbs.
- `./scripts/check.sh --full` passed with 3572 tests (0 failed).

**#65: Test host isolation — `DoraXMCPServer` binds port 8213 and collides with the running dev app (PR #468, merged 2026-11-18):**
- `DoraXMCPServer.start()` guards on `!AppDelegate.isHostingTests` — prevents `NWError error 48 — Address already in use`.
- `startIfEnabled()` delegates to `start()`, so the guard covers both entry points.
- `DoraXMCPServerTests.swift`: two tests verify `isRunning` stays false when `isHostingTests` is true.
- `./scripts/check.sh --full` passed with 3572 tests (0 failed).

**#43: Shell process hygiene — 54 files run a child Process with inherited stdin and/or wait-before-read (PR #467, merged 2026-11-18):**
- Migrated 20 call sites to `ShellProcess.runSync`/`ShellProcess.run`; fixed 3-thread DispatchGroup drain in `ShortcutRunner`; added `ShellProcessTests.swift`.

**#55: Fix: ask agent dispatches only against adapter actions — built-in capability registry unreachable (PR #466, merged 2026-11-17):**
- `ChatRouteResolver` question queries now include all read-only capabilities from `CapabilityRegistry` without term-matching; action queries still require word overlap.
- 6 tests in `AskCapabilityRoutingTests.swift`. Hand check passed: "how many notes do i have?" returns a count, not a blank note.

**#52: Notes count grounding — "how many notes?" returns live count (PR #465, merged 2026-11-17):**
- `AppleNotesExecutionService.noteCount()` uses one Apple Event to the Notes.app process, never the metadata index.
- Fallback to `cachedCount` only on Apple Event failure. `NotesCountRoutingTests.swift` added.

**#354: Mark mail MCP capabilities `runsWithoutAdapter` (PR #464, merged 2026-11-17):**
- Mail MCP capabilities now appear in scoped chat tool blocks.

**#188: on-device shell guard + Mail→Clock scope boundary (PR #463, merged 2026-11-17):**
- `DockCore.looksLikeOnDeviceShellQuery` blocks shell queries on-device. Clock scope boundary routes timer/alarm to Clock.app.
- 18 new tests in `OnDeviceShellGuardTests.swift`.

**#180: Safari explicit URL target selection — never substitute a different link (PR #462, merged 2026-11-17):**
- `SafariPageLinkRules.explicitURL(in:)` detects a typed `http(s)` URL; `rankedSafariPageLinks` prefers exact/prefix match.
- 12 tests in `SafariLinkTargetTests`.

**#233: App chat retracts notes.create on subsequent turn (PR #461, merged 2026-11-16):**
- `DockCore+AIChat.swift` chatHistory builder appends `[Capability writes this turn: …]` marker; `ScopedTurnRunner` suppresses `claimsUnperformedWork` when no tools ran and history carries the marker. 3536 tests pass. Hand check confirmed.

**#235: Safari browser-history classifier token-boundary fix (PR #460, merged 2026-11-16):**
- `isBrowserLibraryReadPhrase` switched from substring to token-boundary matching on data words, so "tools" in a tool query no longer shadows the browser-history fast path.
- Added `BrowserHistoryClassifierTests` (9 cases) covering legitimate history queries and action queries. Squash-merged.

**#56/#447: Messages delivery honesty (PR #459, merged 2026-11-16):**
- `messages.send` now reports "Handed to Messages" with a delivery note, never "Sent" unless `MessagesChatDBReader.checkDelivery` confirms it.
- `DeliveryStatus` enum: `.confirmed` / `.unconfirmed` / `.failed` / `.accessDenied`. Sent-confirmation card: green ✓ (confirmed), orange ? (unconfirmed), red ✗ (failed). 6 new tests in `MessagesDeliveryHonestyTests`. Squash-merged.

**#448: Messages file send + rich approval card + sent-confirmation card (PR #457, merged 2026-11-16):**
- `messages.send` gains optional `filePath` field; `body` becomes optional when a file is provided. `MessagesAutomation.sendFile` sends via AppleScript.
- Rich Siri-style approval card (`MessagesSendApprovalCard`): contact photo, resolved name + handle, file thumbnail with QL fallback, file size, green Send button, irreversible-send warning.
- Sent-confirmation card: green checkmark, contact name/handle, file name, "Open in Messages" button (`imessage://` deep link). Pipeline: `ChatResultRow.Kind.message` → `MessageSentAction` → `messageSentRows` view, wired through all 6 `AIChatMessage` construction sites.
- `resolveRecipient` searches contacts for phone/email display names. 17 tests.

**#413 H6 (5/n): `create_reminder` retired + created-reminder card (PR #455, merged 2026-11-16 as `fdbe0fc8`):**
- `create_reminder` deleted from `AgentToolRegistry`, `FrontmostAppTaskPlan`, `OutboundGate.localTools`, `ScopedToolStep` and `AgentToolNarration`. `reminders.create` now returns a `.created` `ChatResultRow` card under the answer. Zone-less `dueDate` values parsed as local time. Parity row D30. Squash-merged 2026-11-16.

**#204 (final): `crossApp` pre-model shortcut retired; #204 complete (PR #450, merged 2026-11-15 as `a9d3c0c9`):**
- The `CrossAppNLHandler.claimsTurn` block (`DockShortcut.crossApp` → `executeCrossAppIntent`) is gone from `handleL2Query`. Every pre-model shortcut listed in #204 is now retired; GitHub issue #204 is closed. Parity row D28.
- New `finder.openFile` (path + optional app name, low risk) for "open this in Xcode".
- **Owner decision 2026-11-15 ("go on fix it"):** sharing is a scope-free system verb, not another app's capability. An App Pet only sees its own app's capabilities, so "send this to Salman" had no route from the Finder Pet once the shortcut was gone. New `share.send` (`AI/ShareCapabilities.swift`) wraps the existing `ShareIntentRouter`, carries no app, is listed in every app's prompt and always shows the approval card. Connect (Combined Chat) stays for working with another app's data.
- Hand-checked: General Chat "open this in xcode" (no shortcut step); `share.send` to an email address (approval card, owner approved, Mail draft opened). **Not hand-checked before merge:** Finder App Pet send with a selected file, the Messages channel (sends on approve), the centred launcher.
- Not built: an approval card with a recipient picker and channel chips. `share.send` uses the share path behind #447 and #448. `CrossAppNLHandler`, `executeCrossAppIntent` and `handleFinderAIQuery` are kept with no typed caller.

**#204 (part): Finder pre-model shortcut retired (PR #449, merged 2026-11-15 as `79a8aa8d`):**
- The `allowFrontmostFinderRouting` block (`DockShortcut.finder` → `handleFinderAIQuery`) is gone from `handleL2Query`; Finder folder sentences reach the model as data turns (`find_files` / `read_file` / Finder capabilities). Parity row D27. Owner hand check passed 2026-11-15.

**#204 (part): Transform & Share pre-model shortcut retired (PR #445):**
- Deleted the `transformShareIntent` interception and `DockShortcut.transformShare` from `handleL2Query`; "summarise this file and email it to …" reaches the model as a data turn (`read_file` → `mail.createDraft` / `messages.compose` under the existing approval gates). The Transform & Share pill still calls `executeTransformShareIntent`. Added `TransformShareShortcutRetirementTests` and D26 row. Squash-merged 2026-11-15 (`c13a0d8c`). Follow-ups filed: #447, #448.

**Rich cards 1/N — file card with Open in {Default App} (#418, PR #419):**
- File results render as a rich card with Open in {Default App}, Quick Look and Reveal. Squash-merged 2026-11-14 (`ffc39fc7`).

**`corner.sh clear`: delete a hand check's thread (PR #444):**
- Dev Corner remote gained a `clear` command so a hand check removes its own General Chat thread. Squash-merged 2026-11-14 (`b9ee54d9`).

**#413 H6 (5/n): Retire `create_reminder` tool into `reminders.create` capability (PR #455):**
- `create_reminder` deleted from `AgentToolRegistry`, `FrontmostAppTaskPlan` (Reminders bundle gate gone), `OutboundGate.localTools`, `ScopedToolStep` and `AgentToolNarration`. Reminder requests run `reminders.create` behind its approval card. A created reminder shows as a card under the answer, and zone-less `dueDate` values are read as local time instead of being dropped. Added `CreateReminderToolRetirementTests`, `ReminderCreatedCardTests` and D30 row to `00-DOCK-PARITY-INVENTORY.md`. Squash-merged 2026-11-16 (`fdbe0fc8`). Not hand-checked: the created card in General Chat; a provider on the in-app `find_capability` / `run_capability`.

**#413 H6 (4/n): Retire `list_reminders` tool into `reminders.list` capability (PR #452):**
- `list_reminders` deleted from `AgentToolRegistry`, `FrontmostAppTaskPlan`, `OutboundGate.localTools`, `ScopedToolStep` and `AgentToolNarration`. Reminders queries route as data turns to `find_capability` + `run_capability("reminders.list")`. Added `ListRemindersToolRetirementTests` and D29 row to `00-DOCK-PARITY-INVENTORY.md`. Squash-merged 2026-11-15 (`b5fc5efe`).

**#413 H6 (3/n): consolidate `read_attachment` into `read_file` (PR #442):**
- `read_attachment` deleted from `AgentToolRegistry`; `read_file` reads an attachment by path, by filename, or with no path when one file is attached. General Chat names attached files in its own prompt section. Added `ReadAttachmentToolRetirementTests` and D25 row to `00-DOCK-PARITY-INVENTORY.md`. Squash-merged 2026-11-14.

**#413 H6 (2/n): Retire `run_app_script` into `run_synthesized_script` / learned skills (PR #441):**
- Deleted `run_app_script` tool from `AgentToolRegistry`, `AppAgentScriptTool.swift`, and `FrontmostAppTaskPlan.swift`. Scripts declared in app profiles and on-the-fly AppleScript/JXA execute via `run_synthesized_script` and learned skills under existing approval cards. Added `AppScriptToolRetirementTests` and D24 row to `00-DOCK-PARITY-INVENTORY.md`.

**#413 H6 (1/n): Retire `get_today_events` tool (PR #440):**
- Deleted `get_today_events` AgentTool from `AgentToolRegistry` and Calendar task plan injection. Calendar events now route to `find_capability` + `run_capability("calendar.todayEvents")`. Added `CalendarToolRetirementTests` and D23 row to `00-DOCK-PARITY-INVENTORY.md`.

**#204 (final): App Find pre-model shortcut retired (PR #439):**
- Deleted `resolvedFindIntent` / `executeAppFindIntent` / `DockShortcut.appFind` from `handleL2Query`. Find/search queries now reach the model and route through the ladder. Added `AppFindShortcutRetirementTests` and D22 row to `00-DOCK-PARITY-INVENTORY.md`. Squash-merged 2026-11-13 (`47396892`).

**#411 H4: menus as one tool — no snapshot, UI-lane-first routing (PR #438):**
- Removed all 3 live menu snapshot injections from every model prompt. Added `RequestLane.menuRouteInstruction(for:)`: UI lane → prefer `run_menu_command`; data lane → prefer direct capabilities/scripts. Added `MenuLaneRoutingTests.swift`. Squash-merged 2026-11-13.

**#410 H3: selection-type scope — stored field + persistence migration (PR #436):**
- `AI/AdapterSkill.swift`, `AI/SolvedSkill*.swift`: stored selection-type field; migration for existing records. Squash-merged 2026-11-12.

**#409 H2: learned skills — job key, conflict order, staleness (PR #434):**
- `AI/LearnedSkillJob.swift`: job key = sorted non-slot words + slot names; conflict order user/pack › solved › recipe; staleness on app-version change or two consecutive failures; relearn on next success. Ladder rung 0 names the matching skill. Squash-merged 2026-11-12.

**#408 H1c: saved-skill turn UX + "Made by DoraX" in Settings (PR #431):**
- A read turn that saves a skill shows "Saved as a skill: … · Undo"; a write turn offers "Save as a skill?".
- Settings › Extensions › Apps › the app (and the Global tab) lists learned skills under "Made by DoraX" with run count, success rate and delete.
- Hand-checked in the Mail App Chat (Saved row visible); merged 2026-11-12.

**#407 follow-up: H1b replay fixes (PR #429):**
- Fixed the two Codex P2 gaps from PR #428, plus a third found in the hand check.
- `AgentToolRegistry.noteForSolvedSkill` records external `run_mcp_tool` calls before the plumbing guard.
- `SolvedSkillMatch.run` routes by call kind: capability, `run_menu_command` tool, or approval-gated external MCP read.
- The Corner (`DockCore+AIChat`) now replays saved skills before the model stage; it captured them and never tried them.
- Hand-checked in the Corner and the ⌥⌥ launcher: Finder menu skill and Mail `mail.search` skill both answer with "Used saved skill (no model)". External MCP replay is covered by unit tests only.
- Replies polished in PR #430: a replay returns its result rows (cards in the Corner and the chat window) and answers with a short titled list of those records; a Mail listing is laid out as subject / sender · date · unread. Hand-checked in the bottom dock for Finder, Mail and Notes; the ⌥⌥ launcher was not.
- Not done: no Mail result card (belongs to Rich Cards, #418). A conversation reopened after switching apps is restored as text only, without cards or chips, on model turns too.

**#407: Task H1b — Solved skills for menu / connector / MCP calls (PR #428, merged; follow-ups fixed in PR #429):**
- Completed on branch `claude/issue-407-solved-skills-connectors` (PR #428, commit `de96209f`).
- Recorded `run_menu_command` calls (`isReadOnly: true`, AX success as verification) and external `run_mcp_tool` calls (`server.tool` key, read-only classified via `MCPToolSafety.isClearlyReadOnly`).
- Relaxed `!derived.slots.isEmpty` guard in `SolvedSkillCapture.build` for menu-command-only turns (`isMenuCommandOnly`).
- Added `MenuCommandSkillCaptureTests` and `ExternalMCPSkillCaptureTests` in `MenuConnectorSkillCaptureTests.swift`.
- **Follow-up fixes owed (Codex review):** (1) `SolvedSkillMatch.run` dispatches `run_menu_command` to `executeWithApproval`, which throws `unknownCapability("run_menu_command")` at runtime because `run_menu_command` is an agent tool, not in `CapabilityRegistry`; (2) `AgentToolRegistry.noteForSolvedSkill` guards `!plumbing.contains(name)` (which includes `"run_mcp_tool"`) before the external `run_mcp_tool` branch.

**#406: Task H1a — Learned recipes from AI scripts (rung 2) + recorder safety:**
- Completed on branch `claude/learned-recipes-ai-scripts-38e66e` (PR #427, commit `acfd95e1`).
- Implemented §8 rules 1-4 of `docs/superpowers/specs/2026-11-09-agent-harness-model.md`:
  - Added `AIScriptSkillRecorder`: Rule 1 (verify-discard on failure), Rule 2 (untrusted-turn guard discards if web/email content read), Rule 3 (templated naming via H0 slot deriver, leftover entities block save), Rule 4 (reads auto-save, writes queue offer in memory).
  - Updated `ComputerUseSkillRecorder`: added `startTurn(userQuery:)`, `markUntrusted(bundleID:)`, and Rule 3 templated naming.
  - Hooked into `DockCore+AIChat.swift`: checks command outputs and final response for fences, classifies commands via `TerminalCommandClassifier`, and records non-verification shell commands.
  - Added 10 tests across `AIScriptSkillRecorderTests` and `ComputerUseSkillRecorderTests` (3,379 total passing tests).
- Squash-merged into `general-chat-agent`.

**#405: Task H0 — General slot deriver for Agent Harness Model:**
- Completed on branch `claude/issue-405-agent-harness-deriver-961df4` (PR #426, commit `fa28deaf`).
- Implemented §8 rule 3 of `docs/superpowers/specs/2026-11-09-agent-harness-model.md`:
  - Added `SlotDerivationContext` carrying `selectedText`, `selectedFilePaths`, `appName`.
  - Context slots derived first: `{file}` (single-file ref words "this"/"it" + file basename), `{files}` (multi-file "these"/"them"), `{selection}` (text, when no file slot), `{app}` (app name word).
  - Word slots second: `{day}` everywhere; `{sender}` scoped to Mail/Messages only (`com.apple.mail`, `com.apple.MobileSMS`), preventing product names in Finder from being treated as senders ("convert this to Word" ≠ `{sender}`).
  - Leftover-value check: flags path literals, email addresses, and non-leading proper nouns not covered by slots or route words to prevent hardcoding literals.
  - `SolvedSkillMatch.match`: accepts turn context and forwards to `derive`.
- Added 15 unit tests in `SlotDeriverH0Tests` covering all H0 derivation and leftover rules (3,369 total passing tests).
- Squash-merged into `general-chat-agent`.

**#204 (part): Retire the Mailbox Search pre-model shortcut into the ladder — PR #425, merged:**
- Branch `claude/issue-204-retire-mailbox-search-f9190a` (PR #425, commit `99fe36cd`).

**Issue #204: P10: Retire the Messages pre-model shortcut into the ladder — PR #404, merged:**
- Branch `claude/issue-204-retire-messages` (PR #404, commit `d02d94ea`).
- EGM specification: `docs/superpowers/specs/2026-11-09-issue-204-retire-messages-shortcut.md` (Approved, 0 blocking gaps).
- Retired pre-model `messagesScopedSemanticIntent` (`DockShortcut.messages`), `CrossAppNLHandler.parseMessagesScopedIntent`, and `makeMessagesSemanticIntentPill` from `DockCore+AIChat.swift`, `DockCore+ContextualActions.swift`, `CrossAppNLHandler.swift`, and `DockShortcut.swift`.
- Added `DockCore.shouldSkipCrossAppMessagesRouting` so `CrossAppNLHandler` does not hijack in-scope Messages compose/send turns without a cross-app selection payload.
- Extended `AgentSourceAuthority.decide`, `ReadOnlyDataRouter.domain(for:)`, `FrontmostAppTaskPlan`, `ChatRouteResolver.isActionRequest`, `GeneralAIActionResolver`, and `AppAdapterCapabilityCatalog.messagesCandidate` so Messages questions, searches, and gated compose/send requests route through the shared ladder (`ScopedRoutePolicy` + `CapabilityIndex` + `AppleMessagesMCPCapabilities`).
- Added Messages chat phrasebook rows and `MessagesShortcutRetirementTests` in `Context-DockTests/RoutingPhrasebookTests.swift`; updated `DockShortcutTests.swift` and `00-DOCK-PARITY-INVENTORY.md` (row D19).

**#423: Wire bounded proactive Pet behavior into the app (Finder arrival briefing):**
- Completed on branch `claude/app-pets-bounded-proactive-60b69f` (PR #423, commit `1f8d9e6a`).
- Added `AppPetArrivalBriefing`: reads newly added files in `~/Downloads` (last 24 hours) upon Finder arrival.
- Added per-app switch under Settings › Apps › Finder › Agent (off by default).
- Added `Mute for a day` (24h cooldown) and `Dismiss` actions on the prompt strip suggestion row and detached Pet bubble context menu.
- Added daily headless monitoring scan budget (24 scans, 5s limit, backoff after 3 consecutive no-progress scans).
- Added 7 deterministic unit tests in `AppPetArrivalBriefingTests` (3,326 total tests passing).
- Verified live on macOS with visual screenshot in `docs/screenshots/issue-343-bounded-proactive/settings_window.png`.
- Squash-merged into `general-chat-agent`.

**#424: Clean up stale #333 queue entry:**
- Completed on branch `claude/issue-333-ui-ux-queue-61d8f9` (PR #424, commit `4bfb517a`).
- Closed stale queue entry in `00-NOW.md` for Issue #333 (Side Thread), which had landed in PR #376 (`3c29998c`).
- Squash-merged into `general-chat-agent`.

**#422: Provider / context usage chip (meter per turn):**
- Completed on branch `claude/issue-335-context-chip` (PR #422, commit `287bc7a5`).
- Added `ProviderContextUsageStore` tracking per-scope turn context occupancy against `ProviderContextBudget.maxContextTokens`.
- Replaced rather than summed prompt tokens across multi-round tool loops to prevent artificial context inflation. Resets on turn start and scope changes.
- Added compact, shared-shell `ProviderContextChip` displaying provider icon, compact model name, miniature meter track, and context percentage (`—%` when unknown), with a popup menu to switch the active provider.
- Integrated into `AppChatPromptPill`, `CornerGeneralChatView`, `AppChatListCard`, and `CornerLivePanel`.
- Added 7 offline unit tests in `Context-DockTests/ProviderContextUsageChipTests.swift`.
- Visual verification and screenshots saved in `docs/screenshots/issue-335-context-chip/`.
- Squash-merged into `general-chat-agent`.

**#421: Unify General Chat into Siri-style seamless liquid-glass UI:**
- Completed on branch `fix/general-chat-siri-ui` (PR #421).
- Unified board transcript and composer into one continuous liquid-glass container (`cornerRadius: 26`) with a specular gradient rim border.
- Fixed centred results layout bug: expanded transcript to full width (`maxWidth: .infinity`) when live panel is closed.
- Refactored corner composer to Siri 3-piece layout: frosted circular `+` button on left, recessed capsule input in center, and circular action/send button on right.
- De-cluttered message bubbles: hid repeating per-message toolbars (`[Side thread] [Summary | Normal | Verbose]`) behind hover (`.onHover`).
- Removed middle vertical scrollbar via `.scrollIndicators(.never)` and added `.defaultScrollAnchor(.bottom)` with smooth animated scroll transitions.
- Squash-merged into `general-chat-agent`.

**#420: Fix the red test suite on general-chat-agent (33 failures to 3):**
- Completed on branch `claude/fix-red-test-suite` (PR #420, commit `e5704315`).
- Fixed 33 test failures and test host crashes across CornerSafariTabsTests, CornerAppPinsTests, CornerBoardLayoutTests, AppScopeCardTests, CornerDockPhaseTests, CornerGeneralChatTests, DockKeyRulesTests, and DockShellWidthTests.
- Restored intent + lane rule in `FrontmostAppTaskPlan.swift` for read-only questions.
- Squash-merged into `general-chat-agent`.

**#417: Fit header pin icon and composer in compact app pet chat:**
- Completed on branch `fix/app-pet-header-pin-and-composer-fit` (PR #417, commit `cb6ac5db`).
- Fixed composer input field width and trailing padding inside 18pt rounded corner pill.
- Prevented `appChip` title from collapsing to 0 width with `.layoutPriority(1)` and `.fixedSize(horizontal: true, vertical: false)`.
- Synchronized transcript and live panel widths via dynamic `transcriptColumnWidth` and `shellWidth`.
- Pinned header action buttons strip to 23x23 glyphs and 2pt spacing, keeping the Pin icon fully visible.
- Prevented detail mode picker pills ("Summary", "Normal", "Verbose") from wrapping into multiple lines.
- Squash-merged into `general-chat-agent`.

**#204 (part): Retire the Mailbox Search pre-model shortcut into the ladder — draft PR #425, hand check owed:**
- Branch `claude/issue-204-retire-mailbox-search-f9190a` (draft PR #425, base `general-chat-agent`).
- EGM specification: `docs/superpowers/specs/2026-11-10-issue-204-retire-mailbox-search-shortcut.md`.
- Deleted the `shouldExecuteMailMailboxSearch` block (`DockShortcut.mailboxSearch`) from `handleL2Query`, the `MailboxSearchCommand` parser and `mailSearchDisplayLabel`. "search mail from SBI" now reaches the model as a data-lane Mail read (`mail.search` / `search_mail`).
- Two shared rules: `ScopedRecordRead.lookupVerbs` ("look for" / "look up" / "lookup" are record reads in every record-set app) and `CrossAppNLHandler.searchesScopedApp` (a search of the app the chat is scoped to is not cross-app).
- Follow-up after the hand check: a provider without tools answered "a full Mail search wasn't readable". Mail searches are now prefetched into the prompt (`AppleLiveDataContext.mailSearchIntent`), a bare `query` matches sender or subject, a whole sentence in `query` is parsed, and glue words such as "from" no longer match a route (`ChatRouteResolver.glueWords`). Tests: `MailSearchGroundingTests`.
- Still open under #204: App Find claims the first find/search sentence of a not-yet-active chat (next retirement PR). PR #404 (Messages) touches neighbouring lines; whichever merges second rebases.

**#204 (part): Retire the Mail Question pre-model shortcut into the ladder — PR #403, merged:**
- Branch `claude/issue-204-retire-mail-question` (PR #403, merged into `general-chat-agent` as `3595f89`).
- EGM specification: `docs/superpowers/specs/2026-11-08-issue-204-retire-mail-question-shortcut.md` (Approved, 0 blocking gaps).
- Retired pre-model `answerAttachedMailQuestion` (`DockShortcut.mailQuestion`) and orphaned `MailQuestionRouter.needsAttachedMailContext` / `isMailContextAttached` gate from `DockCore+AIChat.swift` (`handleL2Query`), `DockCore+MailFindActions.swift`, `DockCore+FinderAttachment.swift`, and `DockCore.swift`.
- Replaced `MailQuestionRouter.needsAttachedMailContext` with `MailQuestionRouter.isMailboxQuestion`, wired into `AgentSourceAuthority.decide` for `com.apple.mail` scope alongside `"yesterday"` / `"did i"` freshness signals, and added `AppleLiveDataContext.wantsMailContext`.
- Added Mail chat phrasebook rows and `MailQuestionShortcutRetirementTests` in `Context-DockTests/RoutingPhrasebookTests.swift`; updated `MailQuestionRouterTests.swift`, `DockShortcutTests.swift`, and `00-DOCK-PARITY-INVENTORY.md` (row D18).
- Gate `./scripts/check.sh` and targeted test suites (`RoutingPhrasebookTests`, `MailQuestionShortcutRetirementTests`, `MailQuestionRouterTests`, `DockShortcutTests`, `MailboxSearchCommandTests` — 37/37 pass) green. (`MailboxSearchCommandTests` was later removed with the shortcut, PR #425.)

**#204 (part): Retire the Menu Command pre-model shortcut into the ladder — PR #402, merged:**
- Branch `claude/issue-204-retire-menu-command` (PR #402, merged into `general-chat-agent` as `4b98162`).
- EGM specification: `docs/superpowers/specs/2026-11-08-issue-204-retire-menu-command-shortcut.md` (Approved, 0 blocking gaps).
- Retired pre-model `MenuIntentRouter` (`DockShortcut.menuCommand`) block from `DockCore+AIChat.swift` (`handleL2Query`) and removed `skipMenuRouter: Bool` recursion parameter.
- Deleted dead `AIMenuProposal` / `pendingAIMenuProposal` / `pendingAIProposal` pill-sheet state across `DockModels.swift`, `FeatureViewModels.swift`, `DockCore+StateBridges.swift`, and `DockCore+ContextualActions.swift`.
- Removed `MenuIntentRouter` class from `MenuIntentRouter.swift` while preserving `MenuPick` and `MenuPickRule`.
- Added phrasebook rows and `MenuCommandShortcutRetirementTests` in `Context-DockTests/RoutingPhrasebookTests.swift`; updated `DockShortcutTests.swift` and `00-DOCK-PARITY-INVENTORY.md` (row D17).
- Gate `./scripts/check.sh` and targeted test suites (`RoutingPhrasebookTests`, `MenuCommandShortcutRetirementTests`, `DockShortcutTests`, `MenuPickRuleTests` — 39/39 pass) green.

**#77: Corner tests with no synthetic window or dock dependency:**
- Completed on branch `claude/issue-77-test-host-corner-decoupling` (PR #401, Issue #77).
- EGM specification: `docs/superpowers/specs/2026-11-08-issue-77-test-host-corner-decoupling.md` (6 Goldfish audit iterations, approved).
- Partitioned `ILauncherApp.applicationDidFinishLaunching` into test host vs production environment.
- Installed `TestHostMainActorWatchdog`, `AXMessagingTimeout.installProcessDefault()`, and `TestHostAppleEventBlocker` to fast-fail hangs.
- Added headless execution mode to `CornerDockWindow`: separated Combine model subscriptions from NSPanel/HostView allocation; guarded WindowServer refresh and edge watch.
- Injected `FixedRunningAppsSource.defaultTestFixture` (Finder and Safari stubs) to eliminate live AX calls and workspace dependencies under test hosting.
- Quarantined `MenuWarmCacheService` and `AXObserverManager` during test hosting.
- Added `TestHostQuarantineTests` (5/5) and `CornerHeadlessExecutionTests` (5/5).
- 65 tests across Corner suites run fast and deterministic with 0 stalls. Gate `./scripts/check.sh` clean pass. PR #401 merged.

**#257: Convert hidden Dock into headless DockEngine (Final Closure):**
- Completed on branch `claude/issue-257-headless-dock-engine` (PR #399, Issue #257).
- EGM specification: `docs/superpowers/specs/2026-11-08-issue-257-headless-dock-engine.md` (6 Goldfish audit iterations, approved).
- Eliminated residual window-hunting (`NSApp.windows`) in `DockCore+DockAppActions.swift`.
- Migrated `@FocusState var isSearchFieldFocused` to `@Published` on `DockCoreModel` with `nonmutating set` bridge on `DockCore`.
- Refactored vestigial launcher methods to `resetEngineStateAfterResultExecution(force:)`.
- Removed dead launcher-open warming in `MenuWarmCacheService.swift`.
- Added swift-testing unit test suite `Context-DockTests/DockEngineHeadlessTests.swift` (4/4 pass).
- Check gate `./scripts/check.sh` clean pass.

**UI bug: Live sidepanel toggle clipping (PR #400):**
- Fixed message bubbles being clipped/cut when toggling the live sidepanel in App Pet and General Chat.
- Root cause: `transcript.frame(maxWidth: .infinity)` let content expand when the panel exited layout, while the outer `clipShape` was still animating to `compactChatWidth`, clipping the right edge mid-transition.
- Fix: pin transcript to `compactChatWidth` in `AppChatPromptPill.swift` and to `size.width - panelWidth` in `CornerGeneralChatView.swift`.
- PR #400, squash-merged into `general-chat-agent` (2026-11-08).

**#83: Extract SelectionActionSource out of DockCore:**
- Completed on branch `claude/issue-83-selection-action-source` (PR #396, commit `fda8804f`, Issue #83).
- EGM specification: `docs/superpowers/specs/2026-11-08-issue-83-selection-action-source.md` (5 Goldfish audit iterations, approved).
- Extracted standalone `SelectionActionSource` conforming to `SelectionActionProviding`.
- Decoupled host interactions via `SelectionActionHost` and `DefaultSelectionActionHost`.
- Consolidated paste-back into `SelectionPasteback` helper with process termination validation.
- Delegated `DockCore+SelectionActionProviding.swift` and `DockCore+ContextualActions.swift` directly to `SelectionActionSource.shared`.
- Wired `DockEngine` to use `SelectionActionSource.shared`.
- All 50 tests in `Context-DockTests/CornerSelectionActionsTests.swift` pass 100% green. Gate `./scripts/check.sh` clean pass. Squash-merged into `general-chat-agent`.

**#225: Fix two offline tests depending on live Mac state:**
- Completed on branch `claude/issue-225-tests-no-live-state` (PR #395, commit `17f8754f`, Issue #225).
- Injected `AppChatSelectionReading` seam (`FakeAppChatSelectionReader`) and `RunningAppsSourcing` seam (`FixedRunningAppsSource`) into `AppChatPromptModel`.
- Added `showRunningAppsEnabled` test default preventing live developer preferences from overriding test expectations.
- Tests in `Context-DockTests/AppChatPromptTests.swift` and `Context-DockTests/CornerFrontmostAppPillsTests.swift` pass deterministically. Squash-merged into `general-chat-agent`.

**#157: E7b Approvals survive quitting the app:**
- Completed on branch `claude/stoic-khorana-e2d57d` (PR #391, commit `c12e9ad0`, Issue #157).
- Spec: `docs/master/00-AI-ENGINE-PLAN.md` (§4 E7b) and Issue #157.
- Persisted pending approvals across app restarts in `AI/PendingApprovalJournal.swift`:
  - `PendingApprovalRecord` Codable snapshot written to `Application Support/Context-Dock/pending-approvals.json` before approval cards appear.
  - `ApprovalExecutionReceipt`: Idempotency guard written before commands run, keyed by request ID.
  - Restores pending approvals on app restart with `clock.arrow.circlepath` badge; auto-cancels stale records (>10 min).
- Unit tests in `Context-DockTests/PendingApprovalJournalTests.swift` (8 tests passing in isolated test store). Squash-merged into `general-chat-agent`.

**#160: E8c Replay judge for answer quality:**
- Completed on branch `claude/issue-160-replay-judge` (PR #394, Issue #160).
- Offline answer-quality judge: scores a `ReplayCase` final answer using heuristic signals (poor: empty, short, failure prefix, query echo, injection markers; good: no failure, addresses query, complete sentence, appropriate length).
- Added `Services/ReplayCaseJudge.swift` and `Context-DockTests/ReplayCaseJudgeTests.swift` with 20 hand-graded cases (≥90% agreement achieved, 100% on fixture set). Squash-merged into `general-chat-agent`.

**#159: E8b Replay runner: rule checks + retrieval metrics, offline:**
- Completed on branch `claude/issue-159-replay-runner` (PR #393, Issue #159).
- Added `Services/ReplayCaseRule.swift` (9 built-in rules) and `Services/ReplayRunner.swift` (runner, `RunReport`, `RetrievalMetrics` with hit@K and MRR).
- Added `Context-DockTests/ReplayRunnerTests.swift` including 10 prompt-injection benchmark cases. Fixed static member qualifications in `PromptInjectionCaseTests`. Squash-merged into `general-chat-agent`.

**#158: E8a Replay cases: record query, context and tool outputs from real turns:**
- Completed on branch `claude/issue-158-replay-cases` (PR #392, Issue #158).
- Added `Services/ReplayCase.swift` (versioned Codable turn snapshot), `Services/ReplayCaseSanitizer.swift` (stripping personal paths, emails, tokens, keys), `Services/ReplayCaseStore.swift` (disk store under `~/Library/Application Support/Context-Dock/ReplayCases/`).
- Added `Context-DockTests/ReplayCaseTests.swift` (20 offline tests). Squash-merged into `general-chat-agent`.

**#156: E7a Focus: inspect / act / verify / answer each send their own tool set:**
- Completed on branch `claude/issue-156-focus-tool-sets` (PR #390, Issue #156).
- Spec: `docs/master/00-AI-ENGINE-PLAN.md` (§4 E7a) and Issue #156.
- Added `TurnFocus` and `RoundFocusTracker` in `AIToolBudget.swift`: categorized tools into `inspect`, `act`, `verify`, and `answer` sets; dynamically applies tool subsets per round based on previous tool calls.
- Wired focus tracking into generic `runToolLoop` in `AIProviderToolLoops.swift`: dynamic tool subset per round and recorded `dorax.focus`, `dorax.round.focus`, and `dorax.tools.sent` in `TurnRecorder.swift`.
- Added unit tests in `TurnFocusTests.swift` (15/15 pass), verified `ToolLoopAdapterTests` (3/3 pass) and `ToolLoopProgressStopTests` (9/9 pass). Gate `./scripts/check.sh` clean pass. Live hand checked and squash-merged into `general-chat-agent`.

**#155: E6b Tool loop: three loops become one:**
- Completed on branch `claude/issue-155-one-tool-loop` (PR #389, Issue #155).
- Spec: `docs/master/00-AI-ENGINE-PLAN.md` (§4 E6b) and Issue #155.
- Unified three nearly identical async tool loops (`sendOpenAIWithTools`, `sendAnthropicWithTools`, `sendGeminiWithTools`) into a single generic `runToolLoop<A: ToolLoopAdapter>`.
- Added `ToolLoopAdapter.swift` with `ToolLoopAdapter` protocol, normalized types (`NormalizedToolCall`, `ToolRoundUsage`, `ToolRoundOutput`), and three conforming adapters (`OpenAILoopAdapter`, `AnthropicLoopAdapter`, `GeminiLoopAdapter`).
- Preserved all provider-specific behaviors: Anthropic thinking blocks echoed verbatim, prompt cache markers per-round, OpenAI non-stream buffered requests, and Gemini model resolution.
- Public API preserved: existing callers and signatures remain identical thin wrappers.
- Added unit tests in `ToolLoopAdapterTests` (3/3 pass) and verified regressions in `ToolLoopProgressStopTests` (9/9 pass). Gate `./scripts/check.sh` clean pass. Squash-merged into `general-chat-agent`.

**Task: Unified Dynamic Pet Resolution Between Corner and General Chat Window:**
- Completed on branch `fix/general-chat-window-connected-pet-parity` (PR #388).
- Spec: Unified Dock Surface rule (`AGENTS.md`), `docs/architecture/FRONTMOST_AGENT.md`, and Claude Code / Codex sidepanel parity.
- Unified Dynamic Pet Identity on `GeneralChatWindowModel`:
  - Moved `resolvedConnectedPet` onto `GeneralChatWindowModel` to provide a single, shared source of truth for both compact Corner and full window General Chat.
  - Resolves active Pet identity (Finder, connected app, borrowed turn participant, or frontmost App Pet) with icon and bundle ID.
- Parity in `GeneralChatWindowView`:
  - Bound `CornerLivePanel(density: .full)` on the Scope rail to `model.resolvedConnectedPet`, eliminating the empty "Details" fallback and rendering the full 51 tools, skills, and native connectors.
  - Updated `scopePill` to display the connected Pet icon and name (e.g. `[  Finder ]`).
- Verified visually in the running app via AXUIElement scripting and screen capture (`general_chat_scope_verified.png`). Check gate passed. Squash-merged into `general-chat-agent`.

**Task: Sidepanel Connected Pet Identity, Tools & Skills Parity (Claude Code / Codex):**
- Completed on branch `claude/sidepanel-connected-pet-tools-parity` (PR #387).
- Spec: `docs/superpowers/specs/2026-10-27-app-pets-combined-chat-design.md`, `docs/architecture/FRONTMOST_AGENT.md`, and Claude Code / Codex sidepanel parity.
- Dynamic Pet Identity Resolution in Corner General Chat (`CornerGeneralChatView`):
  - Resolved active Pet info (`activePetInfo`: name, bundleID, icon) from conversation participants (`participantSet`), borrowed turn scope (`activeTurnScope`), grounded filesystem context (`FinderContextGrounder.wantsFileGrounding`), or frontmost App Pet (`promptModel`).
  - Passed resolved Pet identity to `CornerLivePanel` so the panel binds to the actual Pet (e.g. Finder, `com.apple.finder`) rather than generic empty "Details".
- Full Tools, Skills & Connectors in `CornerLivePanel`:
  - Included both `canDoGroups` (native tools, capabilities, menu commands) and `knowsGroups` (skills: e.g. "Finder Assistant Basics", "Non-Destructive File Organization").
  - Rendered full tool and skill rows in `.normal` and `.verbose` detail modes matching Claude Code and Codex sidepanel layout.
  - Fixed progress trace row fallback so completed reasoning steps (e.g. `2 steps`) are visible without getting filtered out.
  - Displayed built-in app adapters, environment, and connected MCP servers in Connectors.
- Tests & check gate `./scripts/check.sh` clean pass. Relaunched via `./scripts/dev-run.sh`.

**Task: Inherent Directory Total Size Grounding & General Chat Live Sidepanel Parity:**
- Completed on branch `claude/grounding-folder-size-and-general-sidepanel` (PR #386).
- Spec: `docs/superpowers/specs/2026-10-27-app-pets-combined-chat-design.md`, `docs/architecture/FRONTMOST_AGENT.md`, and user design alignment.
- Directory Total Size Inherent Grounding:
  - In `FinderContextGrounder`: recursively/fast-enumerates target directory to compute `totalSizeBytes` and `formattedTotalSize` (e.g. 2.52 GB across 13,000 files).
  - Injected total size directly into `FinderGroundingOutcome` and `promptBlock` as inherent baseline directory metadata without fragile keyword heuristics.
  - Allows all models (including subscription/tool-free providers) to answer directory size, capacity, and volume inquiries immediately and factually.
- General Chat Live Sidepanel Parity:
  - Added `sidebar.right` toggle button and `trash` clear button to `CornerGeneralChatView` header beside expand/keyboard/pin.
  - Rendered `CornerLivePanel` split view beside `transcript` during active reasoning (`model.isSending`) or when toggled open (`AppChatPromptModel.shared.livePanelOpen`).
  - Streamed live reasoning trace steps (`model.activeProgress` / `model.activeActivity`), files, and connectors to the sidepanel for full parity with App Pet, Claude Code, and Codex.
- Comprehensive unit tests in `FinderContextResolutionTests` (8/8 pass). Gate `./scripts/check.sh` clean pass. Relaunched via `./scripts/dev-run.sh`.

**Task: Autonomous Context Resolution & Windowless Grounding for Finder Pet and General Chat:**
- Completed on branch `claude/finder-autonomous-context-grounding` (PR #384).
- Spec: `docs/superpowers/specs/2026-10-27-app-pets-combined-chat-design.md` (§8), `docs/architecture/FRONTMOST_AGENT.md` (§2a), and approved plan artifact `finder_flow_architecture.md`.
- Cascading 4-tier context resolution for Finder Pet (`selectedFilePaths` -> `namedFolder` -> `openWindow` -> `defaultRoots`).
- Pre-turn passive grounding: Extract query-matching files (e.g. `sharecode` -> `Details to give your employer – GOV.UK.png`) and inject into `ResolvedContext` so tool-free providers (e.g. `chatGPTSubscription`) answer accurately without disclaimers.
- Single-turn scope borrowing in General Chat: Bounded read of target folder/files when queries ask about Mac folders.
- Comprehensive unit tests covering windowless resolution, named folder extraction, and passive grounding (7/7 pass). Gate `./scripts/check.sh` clean pass. Relaunched via `./scripts/dev-run.sh`.

**#154: E6a Tool loop: no-progress stop and backoff (one max_tokens table):**
- Completed on branch `claude/issue-154-loop-progress-stop` (PR #383, Issue #154).
- Spec: `docs/master/00-AI-ENGINE-PLAN.md` (§4 E6a) and Issue #154.
- Stop tool loops that spin: two rounds whose tool results add nothing new (same outputs as earlier rounds, or only failures) stop the loop and answer with what is known.
- Single provider max output tokens table in `ToolLoopBudget`, used by all three tool loops (OpenAI, Anthropic, Gemini).
- Record loop stops in the turn trace with their reason (`dorax.stop_reason`).
- Sidepanel toggle persistence across app launches in `pinStore` (`UserDefaults.cornerLivePanelOpen`).
- Added unit tests in `ToolLoopProgressStopTests` (9/9 pass) and `CornerLivePanelTests` (9/9 pass). Gate `./scripts/check.sh` clean pass. Relaunched via `./scripts/dev-run.sh`.

**#151: E3 Prompt order: stable sections first, a second cache mark, volatile last:**
- Completed on branch `claude/issue-151-prompt-order` (PR #382, Issue #151).
- Spec: `docs/master/00-AI-ENGINE-PLAN.md` (§4 E3) and Issue #151.
- Reordered `ScopedPromptSection` declaration cases in `Context-Dock/AI/ScopedPromptAssembler.swift`: stable sections first (`sourceRule`, `userProfile`, `identity`, `petMode`, `capabilities`, `liveMenu`, `mcp`, `skills`, `reference`, `cli`), followed by volatile sections closest to the user's question (`workspace`, `resolvedContext`, `selection`, `browserPage`, `folder`, `attachments`, `liveAppData`, `memory`).
- Preserved budget drop order unchanged (`dropOrder` and `isEssential`).
- Added dual-block prompt caching in `Context-Dock/AI/AnthropicPromptCache.swift` with `cacheBoundaryMarker` (`<!-- cache:breakpoint -->`): emits stable prefix block (cached across turns) and volatile suffix block, each with ephemeral cache breakpoints, staying within Anthropic's 4-breakpoint limit (at most 2 in system + 1 in history = 3 <= 4).
- Verified that changing user selection leaves the stable prefix 100% byte-identical.
- Added comprehensive unit tests in `Context-DockTests/PromptOrderCacheTests.swift` (5/5 passing) and verified regressions in `ScopedPromptAssemblyEvalTests` (9/9 passing) and `FrontmostAppAgentPhase1Tests` (6/6 passing). Gate `./scripts/check.sh` clean pass. Relaunched via `./scripts/dev-run.sh`.

**Task: Autonomous App Discovery & CLI Linker (Follow-up to #373):**
- Completed on branch `feat/autonomous-app-discovery-cli-linker` (PR #381).
- Spec: `docs/architecture/APP_KNOWLEDGE_SKILLS.md` (§3) and `docs/superpowers/specs/2026-11-05-streamline-settings-and-extensions.md`.
- 1. Multi-Choice `+ Add Capability` Dropdown: Transformed button in `AppIntegrationCapabilitiesView` into a Menu with `🌟 AI Action / Goal`, `💻 Link Installed CLI Tool…` (with support for choosing or entering custom binaries in `AppCLIToolPickerSheet`), and `⚡️ Connect UTCP API…` (opening `IntegrationAPIConnectSheet`).
- 2. PATH Auto-Discovery for Frontmost Apps: Implemented `AutonomousAppDiscoveryEngine` scanning `/opt/homebrew/bin`, `~/.local/bin`, and `/usr/local/bin` to auto-detect matching CLI tools for apps (`agy` for Antigravity, `code` for VS Code, `git` / `gh` for GitHub Desktop, `ghostty`, etc.) and surfaced discovered local tools directly as recommended one-click accelerators (`Link Accelerator`).
- 3. Offline `[ 🌐 Enrich Knowledge ]` Action: Added one-click action to run 2-stage discovery (PATH scanner, `Info.plist` URL deep links, and official docs/README fetched once per app version), updating `<App> — what this app is` in `SkillStore` and `AGENT.md` in `AppAgentProfileStore` while adhering to the Outbound Privacy Gate.
- 4. Verified with unit test suite in `Context-DockTests/AutonomousAppDiscoveryTests.swift` (5/5 passing) and regression tests (`StreamlineSettingsAndExtensionsTests`, `AppKnowledgeSkillTests`). Gate `./scripts/check.sh` passed. Relaunched via `./scripts/dev-run.sh`.

**Task UI/UX 5/5 (#335): Capabilities & Skills Browser:**
- Completed on branch `claude/task-335-skills-browser` (Issue #335).
- Implemented `CapabilitiesSkillsBoardCard` and `CapabilitiesSkillsBrowser` (`Context-Dock/UI/CapabilitiesSkillsBoardCard.swift`) reading directly from `SystemCommandsRegistry`, `CapabilityRegistry`, `AppAdapterManager`, `SkillStore`, and `SolvedSkillStore`.
- Built split two-column board in Corner Dock shell: left column lists capabilities & skills with search query filtering, filter tabs (`All`, `Capabilities`, `Skills`, `Learned`), kind tags, and `Read` / `Write` / `Guidance` safety classifications; right column provides a deep inspection panel with description, trigger keywords, steering instructions, learned tool-call execution sequences, and technical specifications.
- Added direct activation into App Pet or General Chat (`↵ Ask in Pet` / `Use Skill`) and clipboard copy (`doc.on.doc` / `⌘C`).
- Registered built-in `Capabilities & Skills` system command (`provider:skills`), slash commands `/skills` & `/capabilities`, header sparkles button (`sparkles`), and `chat.capabilitiesSkillsBoard` (`⌥K`) in `DockKeyMap` / `KeysOverlay`.
- Verified with unit tests in `Context-DockTests/CapabilitiesSkillsBrowserTests.swift` (5/5 passing) and regression suites (`ConversationsBoardTests`, `KeysOverlayTests`). Clean gate `./scripts/check.sh` passed. Relaunched via `./scripts/dev-run.sh`.

**Task UI/UX 4/5 (#334): Conversations board (browse past conversations):**
- Completed on branch `claude/task-334-conversations-board` (Issue #334).
- Implemented `ConversationsBoardCard` and `ConversationsBoard` (`Context-Dock/UI/ConversationsBoardCard.swift`) reading directly from `GeneralChatSessionStore` without duplicating transcripts or introducing a second store.
- Built split two-column board layout in the Corner Dock shell: left column lists past conversations across scopes (App Pets, CLI, General Chat, Combined Chat) with relative timestamps and message count badges; right column provides a live preview of the real stored messages for the focused thread.
- Added scope filter tabs (`All`, `App Pets`, `General & Combined`) and live search filter within history by title, app name, bundle ID, or message content.
- Wired reopening of conversations into their proper scope views (App Pet, CLI, General Chat, Combined Chat) with full keyboard navigation (arrows, Return to open, ⌘⌫ to clear history, Esc back).
- Registered pre-seeded `Past Conversations` built-in system command (`provider:conversations`), slash commands `/conversations` and `/history`, header history button (`clock.arrow.circlepath`), and `chat.conversationsBoard` (`⌥H`) shortcut in `DockKeyMap` / `KeysOverlay`.
- Verified with unit tests in `Context-DockTests/ConversationsBoardTests.swift` (5 tests passing). Clean gate `./scripts/check.sh` passed. Relaunched via `./scripts/dev-run.sh`.

**Task UI/UX 3/5 (#333): Side Thread (branch a sub-conversation):**
- Completed on branch `claude/task-333-side-thread` (Issue #333).
- Implemented `SideThreadState` and `SideThreadSummarizer` (`Context-Dock/AI/SideThread.swift`) allowing temporary side tangent conversations branched off an active App Pet, Combined Chat, or General Chat turn without polluting the main conversation transcript or Pet memory.
- Implemented `SideThreadChildView` (`Context-Dock/UI/SideThreadChildView.swift`) as a child view within the existing surface shell (Corner Dock, Corner General Chat, and Standalone General Chat window), preserving active scope and grounding.
- Added explicit Fold Back summary action (synthesizing side findings into a single structured summary turn in the main thread) and Discard action (dismissing without modifying main messages).
- Added `Side thread` action button to `AIChatMessageView` assistant turn footers, `/side [query]` slash command support in `AppChatPromptModel` and `GeneralChatWindowModel`, and registered `chat.sideThread` (`⌥S`) in `DockKeyMap` / `KeysOverlay`.
- Verified with unit tests in `Context-DockTests/SideThreadTests.swift` (5 tests passing). Clean gate `./scripts/check.sh` passed. Relaunched via `./scripts/dev-run.sh`.

**Task UI/UX 2/5 (#332): Keys overlay (shortcuts reference):**
- Completed on branch `claude/task-332-keys-overlay` (Issue #332).
- Implemented `DockKeyMap` (`Context-Dock/UI/KeysOverlay.swift`) as the single canonical source of truth for active keyboard shortcuts across 4 surface groups (`Launch & Global`, `Scope & Navigation`, `Global Context & App Pet`, `Chat & Clipboard`), reading live from `AppSettings`, `DockKey`, `DockKeyRules`, `CornerNavigation`, and `ClipboardBoardKey` (plus dynamic `DockKeyMap.register(_:)`).
- Implemented `KeysOverlayCard` over `CornerDockSurface` (`CornerDockWindow.swift`), triggered by `⌘/`, `⌘?` (`⇧⌘/`), bare `?` when the dock is at rest, or the `keyboard` button in board footers (`BoardFooter.pinAndSettings`, `AppChatListCard.footer`) and chat headers (`AppChatPromptPill.header`, `CornerGeneralChatView.header`).
- Dismissing via `⎋` (Esc), `⌘/`, close `✕`, or clicking outside returns to the exact prior surface state without recreating the window or changing dock size/state.
- Updated `HotkeysSettingsPage.swift` so Settings → Hotkeys and the Keys overlay render from the same `DockKeyMap` source of truth.
- Verified with unit tests in `Context-DockTests/KeysOverlayTests.swift` (5 tests). Gate `./scripts/check.sh` clean.

**Task #373: Streamline Settings & Extensions Architecture (Packs, Apps, Store):**
- Completed and merged via PR #374 (`91e18360`).
- Consolidated fragmented sidebar items (`App Packs`, `Integrations`, `Plugins`, `Plugin Creator`) into unified `Extensions` (`Apps` and `Store / Packs`), simplified per-app detail tabs (`Capabilities & Skills`, `Agent (AGENT.md)`, `Access & Permissions`), automatic app binding by `bundleId`, and AI Pack Creator.

**Task UI/UX 1/5 (#331): Live-panel detail modes (Summary / Normal / Verbose):**
- Completed and merged via PR #373 (`909a4937`).
- Implemented per-answer density control in answer views and live panel:
  1. Summary: Headline + core verdict.
  2. Normal: Current standard view.
  3. Verbose: Expanded user-facing steps, receipts, and verified evidence (never leaks raw model/internal tool output, per #316).
- Toggling density updates existing rendered answers dynamically without re-running turns.
- View-level state only; does not change routing, approvals, or engine execution.
- Verified with unit tests in `Context-DockTests/LivePanelDetailModeTests.swift` (12 tests). Gate `./scripts/check.sh` clean. Relaunched via `./scripts/dev-run.sh`.

**Fix: Activate Target App Before Reading and Operating Menus in Computer Use:**
- Completed and merged via PR #372 (`3e6a525`).
- Solved false "greyed out" refusal in App Pet (e.g., TextEdit `export this as pdf`). macOS Cocoa/AppKit validates document menu items (`validateMenuItem:`) lazily on the responder chain only when the target app is frontmost/active. When DoraX was active, TextEdit was in the background with document commands reporting disabled.
- Fix:
  1. In `ComputerUseRunner.run` (`Context-Dock/AI/ComputerUseTool.swift`), activate the target app (`app.activate(options: [.activateIgnoringOtherApps])`) and sleep 120ms before querying menus.
  2. In `AXMenuReader.swift` (`isMenuItemEnabledReliably` and `isMenuItemEnabledViaSystemEvents`), activate the app and set `frontmost to true` in AppleScript before inspecting `enabled of menu item`.
- Verified 17/17 tests passing in `ComputerUseAcceptance3AppTypesTests.swift`. Gate `./scripts/check.sh` clean. Relaunched via `./scripts/dev-run.sh`.

**Task #368 Part 5: Autonomous Computer Use Acceptance Across 3 App Types (Scriptable, Menu-Only, Canvas):**
- Completed and merged via PR #370.
- Spec: `docs/superpowers/specs/2026-11-03-unified-frontmost-app-agent-and-computer-use.md` (§8 Computer Use Perfection Addendum).
- End-to-end verification of observe → act → verify loop across 3 application tiers:
  1. Scriptable App (sdef inspection + synthesized scripting execution with verified read-back and AGENT.md safety rules enforcement).
  2. Menu-Only App (hierarchical menu resolution with `>`, `▸`, `›`, `/`, `|` delimiters, sheet AX snapshotting, loop guard with stall detection and 25-step budget, outbound destructive command forbidden protection).
  3. Canvas App (Vision/OCR fallback target detection with `t`-prefix IDs, global screen point mapping with top-left origin, per-step approval gating).
- Verified `ComputerUseSkillRecorder` multi-step workflow recording into per-app skills (`SkillScope.app(bundleId)`), stripping user-typed text, OCR coordinates, and dynamic data rows.
- Verified Safety HUD lifecycle (`ComputerUseSession.shared.began`), emergency Stop (Esc key monitor), and 30-second stop cooldown.
- 16/16 tests passing in `Context-DockTests/ComputerUseAcceptance3AppTypesTests.swift`. Clean gate build `./scripts/check.sh` passed.

**Task #369 Part 2: Expand 5-Tool Engine to Apple Mail & Reminders/Calendar (Apps #4 & #5) + Native MCP Server Dogfooding:**
- Completed and merged via PR #369 (`2ca630e`).
- Apple Mail: Headless reads (`mail.unread`, `mail.search` with query support), drafted send (`mail.send`, `send_mail`) with `AICapabilityApprovalCenter` outbound confirmation card, automatic contact resolution (`resolveRecipient`), headless AppleScript dispatch, and verified read-back against Sent mailbox history (`verifySentMail`).
- Apple Reminders & Calendar: EventKit headless access (`reminders.list`, `reminders.create` with verified read-back, `calendar.todayEvents`, `calendar.today`).
- Universal 5-Tool Engine: Registered `read_unread_mail`, `search_mail`, `send_mail`, `list_reminders`, `create_reminder`, and `get_today_events` in `AgentToolRegistry`. Classified tools in `OutboundGate` and added step narrations.
- Native MCP Server Bridge: Verified end-to-end execution of `initialize`, `tools/list`, `read_data` (Calendar events, Reminders list, Mail unread, Mail search), and `look` (menu hierarchy) via `http://127.0.0.1:8213/mcp`. Added `context-dock` to Claude CLI configuration (`✔ Connected`).
- Verified with `MailAndCalendarRemindersEngineTests` (7/7 pass), `NotesAndSafariCapabilityTests` (2/2 pass), and `MessagesSendWorkflowTests` (4/4 pass). Clean gate build `./scripts/check.sh` passed.

**Task #205: App agent plan P11 — Curated capabilities / routes for remaining system scopes:**
- Completed and merged via PR #367 (`8f02fa9`).
- Curated tool catalog, parameter schemas, and route discovery for all 11 core macOS system scopes.

**Task #369: Universal 5-Tool Engine & Messages Gold Standard Pipeline (Milestones 1-5):**
- Completed and landed on `general-chat-agent` (`5b86f59`).
- Spec: `docs/superpowers/specs/2026-11-04-one-app-perfect-flow-messages.md`.
- Principle: The AI Model is the Brain, Context-Dock is the Safe Native Body.
- Milestone 1 (Zero-Withholding Tool Surface): Removed keyword-based tool withholding in `FrontmostAppTaskPlan.swift`; App Pets always receive full sensory and execution tools. Fixed Settings › Integrations display for native apps (shows "Messages" and 4 built-in actions).
- Milestone 2 (Messages Send Pipeline): Implemented `send_message` / `messages.send` with automatic Contact resolution (`CNContactStore`), explicit outbound draft card confirmation (`AICapabilityApprovalCenter`), headless AppleScript execution with UI automation fallback (`imessage://` + `AXUIFocusHelper`), and verified read-back against `chat.db` (`MessagesChatDBReader.verifySentMessage`). Verified by `MessagesSendWorkflowTests` (4/4 pass). All 12 unit tests pass.
- Milestone 3 (Action Creator Simplification): Restructured `AdapterActionEditorSheet` from 10 technical items down to 3 clean choices (🌟 AI Goal [Recommended], ⚡️ Shortcut or Link, 💻 Custom Script). AI Goal directly defaults to `aiPrompt` and lets the model act as the brain.
- Milestone 4 (Notes & Safari Capabilities Expansion): Implemented `notes.recent` and verified read-back for `notes.create` / `notes.append`. Built `AppleSafariMCPCapabilities` (`safari.currentTab`, `safari.pageContent`, `safari.listTabs`, `safari.switchTab`) with verified read-back and tab switching. Verified by `NotesAndSafariCapabilityTests`. Clean `./scripts/check.sh` build passed.
- Milestone 5 (Native MCP Server Bridge): Exposed the 5 universal tools (`look`, `do`, `script`, `read_data`, `ask`) over Context-Dock's native MCP server (`context-dock`). External agents and CLIs (e.g. Claude Code) can invoke Mac capabilities natively over standard JSON-RPC HTTP transport (`127.0.0.1:8213/mcp`). Updated registration command and added one-click copy buttons in Settings › AI Providers. Verified by `DoraXMCPCapabilityToolTests`.

**Task #368: Unified Frontmost App Agent & Autonomous Computer Use Escalation (Phases 1-4):**
- Completed and merged via PR #368 into `general-chat-agent`.
- Spec: `docs/superpowers/specs/2026-11-03-unified-frontmost-app-agent-and-computer-use.md`.
- Phase 1 (Context Assembler Unification): Injects frontmost app's AGENT.md, per-app skills (`SkillScope.app`), and live menu commands snapshot into user-selected AI Provider's turn context. Ambient app discovery for General Chat & App Pet turns; non-blocking fallback to `run_menu_command` and `operate_app`. Verified by `FrontmostAppAgentPhase1Tests` (6/6 pass).
- Phase 2 (Autonomous Scripting Tool): Sandboxed `run_synthesized_script` capability allowing Claude/Codex to execute on-the-fly AppleScript/JXA with `AICapabilityApprovalCenter` approval gating and `AGENT.md` safety verification; `read_app_dictionary` tool to inspect sdef classes, properties, and commands. Verified by `SynthesizedScriptToolTests` (8/8 pass).
- Phase 3 (Seamless Computer Use Cascading): Deprecated blocking "Install CLI" cards in favor of autonomous escalation with optional accelerators; enhanced `ComputerUseTargetResolver` with hierarchy/path segment delimiter parsing (`>`, `▸`, `›`, `/`, `|`) and full-path token matching; added `AXUIFocusHelper` for one-shot search field focusing and direct text entry; verified with `ComputerUseEscalationPhase3Tests` (7/7 pass).
- Phase 4 (End-to-End Verification Across 3-Tier Escalation Ladder): Verified Tier 1 Apple Native App headless / data lane planning and context assembly, Tier 2 Scriptable Third-Party App sdef inspection and synthesized scripting execution, Tier 3 Non-Scriptable UI App fallback escalation to live menu commands and Computer Use, and ambient context isolation across app switches. Verified by `FrontmostAppAgentE2ETests` (4/4 pass).
- Gate `./scripts/check.sh` clean build passed. Full test suite (25/25 tests) passed.

**Task #343: App Pets Stage 6 — Bounded proactive behavior (2026-11-02):**
- Completed and merged (#366).
- User-controlled opt-in proactivity per Pet and per behavior (`AppPetProactivitySettings`, disabled by default).
- Verified triggers based on read-only facts, clear provenance (`AppPetProvenance`), and explicit rationale ("why this Pet surfaced", "what changed").
- Interruption budgets (daily suggestion cap, minimum cooldown), quiet periods (active user typing, in-call/DND, quiet hours), and fingerprint-based deduplication.
- Headless monitoring bounded execution (`HeadlessMonitoringBudgetTracker`: max tokens, max duration, max rounds, max consecutive no-progress scans before backoff).
- Consequential action approval gate (`requiresApproval`, explicit `approveAndExecute` authorization; suggestions never act, widen scope, or launch UI silently).
- Unified suggestion state shared across detached Pet action bubbles (`AppPetActionBubbleKind.suggestion`), Dock strip, and App Chat sheets.
- All 9 deterministic tests passed (`AppPetProactivityTests`); full regression suite passed (38 tests).

**Task #342: App Pets Stage 5 — Detached Pet presentation overlay (2026-10-31):**
- Completed and merged (#364).
- 3-tier progressive disclosure lifecycle: floating desktop pet mascot with pinned bubbles, compact launcher, and expanded window.
- Persistent action bubbles retention until explicit dismissal (`✕`).
- Mascot click jumps directly to Tier 3 Expanded Window; chevron `^` converts pet into Tier 2 Launcher/App Chat sheet with smooth expansion; micro-bar `✏️` expands into inline input bar without summoning dock.
- Dragging dormant Pet icons out from running apps row materializes floating desktop companion; reattaching/closing preserves conversation and verified memory.

**Task #363: UTCP Direct Tool Calling Protocol for App Pets & API Connections (2026-10-31):**
- Completed and merged (#365). Universal Tool Calling Protocol (utcp.io) and OpenAPI 3.x schema support for zero-daemon direct HTTP and CLI tool execution. Integrated with `AgentToolRegistry`, `APIConnectionStore`, `AppPetManifest`, Keychain auth, and Settings UI.

**Task #341: App Pets Stage 4 — Customization via /mods (2026-10-30):**
- Completed and merged (#362). Per-Pet `AppPetManifest` schema, canonical manifests, `/mods` command parser, active mode state persistence, capability filtering, and UI integration.

**Task #340: App Pets Stage 3 — Three-tier memory (2026-10-30):**
- Completed and merged (#361). Three-tier memory separation and provider context projection.

**Dynamic Notch / MacBook Pro & Air Dynamic Island Anchor (2026-10-29):**
- Completed and owner-approved ("its prefect. push and merge.").
- Adds `.notch` anchor to `CornerDockAnchor` framing the hardware notch on notched MacBooks and top-center menu bar on external displays.
- Safe area notch clearance: queries `NSScreen.safeAreaInsets.top` dynamically (`ScreenNotchMetrics.currentNotchHeight`), placing all cards (Clipboard, Drop Shelf, App Chat, suggestions) safely below the camera housing.
- Full Liquid Glass fidelity: authentic `GlassBackground` translucency, live wallpaper blur, and specular rim highlights preserved on combined result sheets (`CornerCombinedCard`) and resting pills.
- Clean notch tap and top edge auto-hide: tap gesture on notch triggers smooth downward expansion (`.spring(response: 0.36, dampingFraction: 0.82)`); bottom-edge pointer immunity prevents false reveals.
- Live Activities & Shape: `DynamicIslandNotchShape` and `DynamicNotchLiveActivityView` (referencing NotchNook & Pinterest AI turn tracking).

**Handoff (2026-10-28, cloud session → Mac): four cost/auth follow-ups.** Two PRs merged this
session — **#347** (pin `"model": "sonnet"` in `.claude/settings.json`; cost-discipline section in
`00-MODEL-ROUTING.md`) and **#348** (classify expired-OAuth `claude` CLI failures as
`.notAuthenticated` instead of surfacing the raw "Failed to authenticate: OAuth session expired and
could not be refreshed" text — new `ClaudeCodeCLIService.isAuthFailure`; Mac-verified green, 2904
tests, new test `anExpiredSessionIsClassifiedAsAnAuthFailure` passed). Open follow-ups for a Mac
session, in order:
1. **Close the usage leak (biggest).** #347 defaults sessions to Sonnet, but the ~60% "Subagent"
   burn is the account-level `/builder` / `/loop /builder` skill likely spawning the **Opus
   `reviewer`** every iteration. That skill is NOT in this repo. Audit it: reviewer runs once per PR
   (pre-ready), not per cycle; builder sessions must start on Sonnet. Fix the skill, not the repo —
   see `00-MODEL-ROUTING.md` → Cost discipline rule 2.
2. **Re-auth the real subscription login.** The owner's original "OAuth session expired" was likely
   the Mac being out of disk (token cache can't write to a full disk; ~33 GB freed this session).
   Run `claude login` / `codex login` and confirm the provider answers — #348 only made the *message*
   actionable, it does not refresh a dead token.
3. **Don't recharge a third account.** Verify one full day of Sonnet-default usage first.
4. **Worktree cleanup.** Remove `.claude/worktrees/oauth-348` (merged as #348) and the ~2.3 GB
   `issue-42-overask/.build` if that PR is done (AGENTS.md cleanup rule; never a dirty/unmerged tree
   or one a running app was built from).

**Start here (2026-10-27):** read *State (2026-10-27)* below first — #324 and #328 merged, Codex's
#327 (App Pets docs) is in progress, and the next `ready` task is **#205** (#204 P10 is still held).

**#327 App Pets product architecture (docs only, 2026-10-27):** update the blueprint and impacted
architecture truth for one Dock, Global Context, App Pets, Combined Chat, memory and `/mods`.
No product code starts from this document until the owner verifies the final decision card and an
implementation plan is approved. Canonical spec:
`docs/superpowers/specs/2026-10-27-app-pets-combined-chat-design.md`.

**Fresh planner, start here (2026-10-26):** **#318 MERGED** — PR **#320** (`fab61e8e`) unified Global Context + frontmost Context Dock into one surface (`SurfaceFocus` + pure `SurfaceFocusRules.decide` + tests; lanes/`DockEngine`/`DockCore` untouched; "never merge layers" reworded in AGENTS.md/CLAUDE.md/blueprint). Owner hand-checked "320 passed"; issue #318 closed. Planner review posted a swipe-up-in-General finding then **retracted it as a false positive** (`destination()` early-returns for `.general` before the layer branch; read the diff hunk without the unchanged top block — lesson: review the whole function). Also merged: **#310** (opencode.json, `6f920942`), **#322** (planner handoff docs). **Local worktree `issue-318-unify-dock-surface-561302` not removed** (held the owner's running hand-check app). Cleanup is the owner's, once the app is quit and after checking the tree — `git -C <wt> status` shows one **untracked** `docs/screenshots/318/frontmost-focus.png` (an extra not in the merged PR; the numbered shots 1–3 are committed and in `fab61e8e`). Preserve that file if wanted, then remove (the squash-merge leaves the branch reading "3 commits ahead" though its content is merged): `git worktree remove --force .claude/worktrees/issue-318-unify-dock-surface-561302` then `git branch -D claude/issue-318-unify-dock-surface-561302`. `--force` only after confirming nothing untracked there matters (AGENTS.md cleanup rule). **#208 P13 / PR #312 MERGED** (`42c0b70e`, owner "312 passed" 2026-10-26) — dictionary rung + tool-less-provider live property read; frontier moves to #204. **#204 P10 held** by the owner (re-label `ready` to resume — ~14 shortcuts left). Queue candidate not yet `ready`: **#316** (refusal-text-as-answer). Builder sessions the planner spawns must be set to **Sonnet**; cross-session send can't reach a builder a *previous* planner spawned (memory `fresh-planner-cannot-reach-prior-builder`). Queue fed: `ready` = **#323** (Corner UI size/expand/side-rail — new, verify scope), **#205**. New: **#321** docs-only design proposal (owner's own cloud session) — owner's, not planner queue.

Owner rules: merge only on the owner's "merge N" / "N passed" (docs-only PRs the planner merges once green); **no `ship it` while the Hand-check queue has entries**; the builder runs each PR's hand check itself first (`.claude/commands/builder.md`). Owner 2026-10-11: only #78 and #238 need the owner's hand check; #224, #210, #194, #230, #124 may merge without one (record under *Skipped hand checks*).

**State (2026-10-15):**
- Done: #230 (fixes #228: Claude Code in app chats runs `mail.search` through `dorax_run_capability`, no osascript; owner hand-tested "230 passed" 2026-10-15), #224, #210, #194, #238, #229, #234, #231, #237, #240, #241.
- #78 and #124 are superseded by the head (selection actions live in `Services/SelectionActions.swift`; skills are in `.claude/skills`); the owner closes them. #239 is moot once they are closed.
- Next: **#196** P2 (`ready`), then **#197** P3, then #180, #185, #198 P4, #199 P5. #225 test-isolation fix is queued. Nothing is `in-progress`.
- **Owner rule (2026-10-15):** clean up worktrees after each PR merges, rather than letting them pile up (28 reached 17 GB). `git worktree remove <path>`; never a dirty or unmerged one, nor one a running app was built from. Written into `AGENTS.md`.

**State (2026-10-18):**
- Merged today: #290 (Global S3 time-words + weekday fix), #292 (Messages/Safari WAL readers), #291 (Claude project setup), #294 (S5 learn-from-picks), #295 (P3b two lanes), plus ChatGPT Subscription #293. #247 closed (already shipped via #251–#256).
- #279 (mail.search bulk) merged 2026-10-19 on the owner's "merge 279".
- #296 filed: data-lane Mail search not wired on the ChatGPT provider + Mail scope.
- App-agent lane: #197 P3 done (#276), #277 P3b done (#295), #198 P4 in review (#297, awaiting owner hand-check); next **#199** P5.
- **Owner rule (2026-10-18):** never merge before the owner's hand-check — a CI-green PR waits for the owner's "merge N".

**State (2026-10-19):**
- Merged into `general-chat-agent`: #297 (P4 shortcut steps), #299 (P5 reasoning-steps panel), #301 (#300 graphify platform-specific). **P1–P5 of the app-agent plan are done.**
- Mail app-chat bugs **#302, #296, #211 closed as phantoms** — all three were already fixed on `general-chat-agent`: mail body reads (commit `71da5937`, `MailMessageReaderTests`); `mail.search` headless route for tool-less providers in Mail scope (#279 bulk search + #293 ChatGPT provider); nested `dorax_ask` refused outright (`DoraXMCPServer.swift`). Full suite green (2759 passed). #302 was owner-hand-checked on a current GCA build. They had been reported from **stale main-based hand-check builds** (see the branch rule below) — not real regressions.
- App-agent lane frontier: **#200 P6** (`ready`) → **#201 P7** (`ready`) → #202/#203 P8/P9 · #208 P13 (after P6) · #204 P10 · #205/#206. Nothing `in-progress`.
- Verification card out for the other app-chat bugs (#235, #233, #188, #180): check each against current GCA before a builder writes any fix.

**State (2026-10-22):**
- Merged: **#309 (P8 CLI learner)** into `general-chat-agent` (`a51fea40`) on the owner's hand check ("hand check passed" 2026-10-22; CI green, suite 2792). Hand check found and fixed in-tree: the write gate read only the first token (nested deletes ran cardless — `2e1ab5e0`+`225ba472`), and scan feedback (`a97e89b7`): spinner + live scan-log tail, per-tool status (scanned-flat vs unreadable vs not-installed), 20 s exec watchdog for GUI tools (Obsidian --help hung forever), app-bundle run paths (iina-cli).
- **P1–P9 of the app-agent plan are done.** Merged: **#311 (P9 curated catalog + no-route card, folds the lane-fall fix)** into `general-chat-agent` (`5ca378af`) on the owner's hand check ("works perfect" 2026-10-22; CI green, suite 2804). The owner's Mail hand checks drove five in-tree fixes, all folded into #311: curated `AppToolCatalog` + `find_route` suggestions; the typed no-route card (installed-check, copy-install-only, menu fallback — shared across Corner and window); the data→UI lane fall with its plan card (`LanePlan.decide`, writes included — the closed-app dead ends in `LaneCoordinator.prepare` and `operate_app` are gone); the exec PATH now reads `TerminalPackageManager.userBinDirectories()` (a go-installed linked CLI ran → "command not found" before); and the app-chat prompt's CLI line carries the learned command manifest (the model composed `mail-app-cli archive` from the name alone before). Worktree `issue-203` removed after the merge; branch deleted.
- Owner 2026-10-22: the Settings sidebar reads as clutter (App Packs / Integrations / Plugins / Plugin Creator all take capabilities) — flagged, no issue filed yet, not part of #203.
- **Next: #208 P13 (scripting-dictionary rung)** → #204 P10 → #205/#206.

**State (2026-10-25):**
- **#200 P6 and #201 P7 closed** (done, hand-checked). P1–P9 complete.
- **#208 P13** in review on PR #312 (draft). Commits pushed (typed Apple Events, gated registration, read-back verify; hand-check rounds 5–6). CI green on the last build but the PR went **CONFLICTING** — base `general-chat-agent` moved under it; the builder must rebase before it can undraft/merge. Planner leaves it to the builder.
- **Queue fed:** `ready` = #208 (in-flight), **#205 P11**, **#204 P10** (two fresh ahead of the builder). #205 deps P5/#299 + E2/#170 are merged. #206 P12 stays blocked (needs #205 + E19a).
- **#310** (opencode.json config, non-queue) set to squash auto-merge on the owner's "merge 310"; `--admin` was blocked by the auto-mode classifier this session (no `Bash(gh pr merge:*)` allow rule), so auto-merge is the path. Branch was `BEHIND`; may need a re-update if auto-merge stalls.
- **#204 P10 shortcut 1 (Notes) done & merged** — #314 (retire the Notes keyword shortcut; owner hand-checked "314 passed") + follow-up #315 (`3cbee5ab`: owner hand check found gaps #314 missed — a **credential-redaction security fix** so note titles/snippets no longer reach the AI provider via `notes.search` model output; `notes.count` for real totals; and a tightly-scoped lane fix so find/search in a record-set app routes as a read, not `operate_app` screen-driving — `isActionRequest` untouched, two-sided test). Owner hand-checked "315 passed". #204 stays OPEN — ~14 more shortcuts, one PR each — but **HELD by the owner (2026-10-25, weekly-limit)**; resume by re-labelling `ready`.
- **#316 filed** (from #315 hand check): a tool's model-facing refusal text can surface to the user as the answer (`.ambiguous` branch of `operate_app` in `ComputerUseTool.swift`); #315 removed only this one trigger — other refusal branches/tools share the shape. Queue candidate, not yet `ready`.
- **#318 unify Dock surface — OWNER CONFIRMED, builder live (2026-10-25).** Merge Global Context + Context Dock (frontmost-app scope) into **one surface**: frontmost app = default focus, ⌘ zooms to Global, one shared state/row/input; lanes (headless read / UI act) unchanged. Overrides the blueprint's "never merge layers" rule (job-separation kept via query intent + lane; only shell/state merge) — brain decision `bea3d04e`. Issue #318 `in-progress`; a Sonnet builder session is running on branch `claude/issue-318-unify-dock-surface`, posting a **design note in the PR first** (reviewed before deep edits), then building. The work also rewords the "never merge layers" rule in AGENTS.md/CLAUDE.md/blueprint.
- **#310** (opencode.json config) still OPEN — squash auto-merge enabled but stalled on `BEHIND`; needs a branch re-update or manual nudge.
- **Model routing:** planner stays Opus; **builder sessions the planner spawns must be set to Sonnet** (`start_session model=claude-sonnet-5-5`) — see memory `planner-spawns-builder-sessions-on-sonnet`.
- **Next: #208 P13** (builder to finish) → (#204 resumes when the owner unholds) → #205/#206.

**State (2026-10-27):**
- Merged into `general-chat-agent`: **#324** (Task 323 Corner UI — Raycast-size compact chat, expand
  to the full window with the transcript, shared rail; `6c6c1a2e`). Owner hand-checked it in the Codex
  session ("its prefect", 00:17) and accepted expand staying in the conversation header rather than
  the footer. Also **#328** (`1ebcfae9`): the seven daily briefs 2026-10-19 → 10-27 that had been
  stranded on local branches.
- **In progress — #327 (Codex, owner's session): App Pets + Combined Chat blueprint, docs only**, in
  worktree `issue-327-app-pets-blueprint`. It edits `docs/master/DORAX-BLUEPRINT.md`,
  `docs/architecture/PRODUCT_LAYERS.md`, `UNIFIED_DOCK_SURFACE.md`, `CHAT_SCOPES.md` and adds
  `docs/superpowers/specs/2026-10-27-app-pets-combined-chat-design.md` and
  `docs/superpowers/specs/2026-10-28-pet-presentation-and-expansion-lifecycle.md` (3-tier lifecycle:
  floating desktop pet mascot with pinned bubbles and inline input, compact launcher, and expanded window).
  **Do not edit those files until #327 merges.** Direction the owner approved in that session: one Dock that opens as the
  frontmost app's Pet (⌘ or Backspace on an empty field goes to Global Context); every running-app
  icon is a dormant Pet that can be dragged out; General Chat stays Dora's Mac-wide conversation and
  borrows app abilities per turn without inheriting Pet memory; an App Pet becomes Combined Chat only
  when another persistent Pet is connected after approval; headless first; one shared native layer (selection, clipboard,
  windows, sharing, notifications, files). Open owner question: does a selection made before launch
  auto-attach to the frontmost Pet, or open the Selection Scope first?
- **#321** (draft Corner UI/UX plan) is superseded by #324 + #327; closed on the owner's request 2026-10-27.
- **Next:** #205 P11 (`ready`). #204 P10 stays held by the owner. #316 is a queue candidate.
- **Correction:** the 2026-10-27 daily brief compared against `main` (a stale release base), so its
  "00-NOW is 4 days stale" and "start at #208 P13" lines were wrong. The brief script should read
  `general-chat-agent` and skip held or merged items.
- **Repo repair (2026-10-27):** the pack index `pack-4eaf658c…` had lost its `.pack` data file, and a
  stale `multi-pack-index` (Sep 24) referenced it — together they produced 10,611 `git fsck` errors.
  The 54 objects that existed only there are unreachable and all still on GitHub. One reachable tree
  (`acb5f4f4`, local branch `claude/skills-folder-setup-2ed3e5`) was rebuilt from that worktree's
  index. The index files were moved to `~/cd-git-backup-20261027/` and `multi-pack-index` was
  regenerated; `fsck` is now clean apart from macOS `Icon\r` files that something wrote into `.git`
  on 2026-10-21 (owner to decide on removing them).
- **Rescue snapshots:** local branches `rescue/20261027-1155/*` (7) snapshot every dirty or
  branchless worktree as of 11:55. **Never merge them** — the main-checkout snapshot contains personal
  files. Delete once the owner has triaged the old local branches.
- **Worktrees:** removed `cd-docs-312` (#326 merged) and `issue-323-corner-ui` (#324 merged); pruned
  the stale `omnirouter-pricing-001390` entry.
- **Housekeeping (2026-10-27, owner-approved, Cowork session):** moved 12 stale worktrees to the
  macOS Trash (not `rm`; empty the Trash to free the space): `/private/tmp/ctx-323-verify`,
  `../Context-Dock-p13-check`, `../Context-Dock-t9`, `../Context-Dock-test`, `../Context-Dock-test-204b`,
  and `.claude/worktrees/` `daily-brief-2026-10-27`, `issue-150`, `issue-180-safari-follow-link`,
  `issue-208-handcheck`, `jolly-morse-b51c3e`, `skills-folder-setup-2ed3e5`, `task-189`; then
  `git worktree prune`. Kept: main checkout, both `~/.codex/worktrees/*`, `issue-327-app-pets-blueprint`.
  Their uncommitted work was checked before removal and not committed: t9's ~1,150 of 1,170 added
  lines were already on `general-chat-agent`; `-test` only reverted the droplet split; `issue-150` and
  `skills-folder-setup` were mode-bit and `caveman*` symlink noise; `task-189` turned the pbxproj
  `Icon\r` sweep into `Icon\n` (a bug). Patches are kept in
  `~/Developer/Context-Dock-worktree-backups/2026-10-27/`; detached commits not on the base are kept as
  local branches `backup/wt-{ctx-323-verify,Context-Dock-p13-check,Context-Dock-test-204b,issue-208-handcheck}`.
  Branches (incl. `claude/issue-180-safari-follow-link`, 1 unmerged commit) were left in place.
- **Personal files:** the two untracked résumé `.docx` files in the main checkout were moved to
  `~/Documents/Cv's/`. Other untracked items (Kanban Pro files, `skills/`, `.freebuff`, `.superpowers`,
  `release-beta.sh`, `sync-agents.sh`, `docs/ENGINEERING_TODO.md`) are project tooling and stayed.
- **Untracked sweep (2026-10-27, owner-approved, `0a1e0b3`):** gitignored the agent/tooling scratch
  so it stops showing as untracked — `.kanban/`, `.superpowers/`, `.freebuff/`, `skills/`,
  `attachments/`, `tickets/`, `MAPPING.md`, `sync-agents.sh`, `*.local-bak`,
  `.claude/skills/finish-before-expanding/`. Also deleted the orphan
  `Context-Dock/Services/OnDeviceStructuredStubs.swift` (never tracked, absent from `project.pbxproj`,
  zero callers). Left untracked for the owner to triage: `.gitattributes`,
  `.github/copilot-instructions.md`, `ORGANOGRAM.md`, `docs/ENGINEERING_TODO.md`, `scripts/release-beta.sh`.
- **graphify:** the main graph had not been rebuilt since 2026-09-22 — worktree updates never reached
  it. Rebuilt 2026-10-27; git hooks installed; worktree `--graph` rule and llmbrain lookup order
  added to `AGENTS.md`; OpenCode graph plugin added.

> **Integration branch — read this before catching up or cutting a worktree.** The live branch is
> **`general-chat-agent`**. Every builder PR bases on it (#276/#295/#297/#299/#301). **`main` is a
> stale release base, ~788 commits behind** — its tip is still PR #8; it only advances when a release PR
> (`scripts/release-prep.sh`) merges at `ship it`; `scripts/ship.sh` then only publishes. Therefore: catch up from `general-chat-agent`'s `00-NOW.md`, never main; cut
> every worktree with `source_branch general-chat-agent`; open PRs with base `general-chat-agent`. A
> build cut from main shows **old UI** and yields bug reports for things already fixed — exactly what
> made #302/#296/#211 phantoms.

## Next, in order (GitHub issues)

Owner order (2026-10-01): security first, then the AI engine plan, with the two owner bugs after E1.
The planner labels the next issue `ready` when the one before it is in review.

Updated 2026-11-29: every engine and agent item above the release work is done — App agent plan P1–P13 incl. ~~#204 P10~~ (closed), Agent Harness ~~#405–#413~~ H0–H6, ~~#152 E5a~~ (#488), ~~#153 E5b~~ (#489), ~~#397~~ native image input (#497). Those PRs merged into `general-chat-agent`, so GitHub did not auto-close the issues; close #152, #153, #397, #413 by hand.

1. ~~**#160 E8c**~~ Replay judge: heuristic judge (#394) is enough for 1.0 (2026-11-29); model judge after 1.0.
2. ~~**#134**~~ Settings-card follow-ups — done (follow-up 1 shipped earlier; follow-up 2 = shortcut keys in the card, PR #500).
3. **1.0 release items** (order set 2026-11-29, see Decisions; **#36 B3 deferred to next month** while awaiting paid Developer ID certificate): ~~#34 B1 Onboarding~~ (PR #502) · ~~#35 B2 Settings~~ (PRs #503/#510) · #36 B3 Signed, notarized install + signed updates (held) · ~~#37 B4 Privacy~~ (PRs #513/#515/#516/#517) · ~~#40 B7 Accessibility~~ (PRs #537/#538) · ~~#38 B5 Receipts & history~~ (PR #540) · ~~#39 B6 Feedback~~ (PR #541) · ~~#41 B8 Crash reporting + usage counts~~ (privacy verification complete).
4. **Agent harness hardening** complete: #508/#505/#504/#506/#507/#509 merged in #512/#514/#523/#525/#526/#527/#529; audit follow-up in #531. #41 B8, #51 Global Extensions verification, and #76 App Packs Stage 1 are complete.
5. **Bugs and loose wiring:** ~~#48 shipped plugins have no upgrade path~~ (`0c5024a8`, `PluginSeedUpgradeTests`) · ~~**#50** Plugins P1 leftovers~~ (PR #565, `da93c374`) · **#49** Corner folder hover card focus (`ready`) · **#57** `GeneralChatScopeResolver` Corner/`DockCore` call-site audit & wiring (`ready`; `GeneralChatWindowModel:1099` already wired in #339).

Labs, after 1.0: ~~E9 / E9a~~ (#340 / PR #361), ~~E9b `/mods`~~ (#341 / PR #362), ~~E17 CLI learner~~ (#202 / PR #309), ~~E18 / E19 proactive watch mode~~ (#343 / PR #366); remaining: E10–E16 from the engine plan, plus the blueprint's "Later" items — undo log and dry-run preview for writes, latency targets (first token under ~1 s), a per-turn "what left the Mac" view, a model-upgrade gate (rerun E8 before any new default model). **#398** App Intents / Siri AI (macOS 27.3+, opens discoverability via "Hey Siri, open Context-Dock for Xcode" — post-1.0).

**#327 owner-verified (2026-10-27, “okay. perfect”):** write a staged implementation plan and split it into issues in
this order: naming/scope model → conversation promotion/participant consent → three-tier memory →
`/mods` → detached Pet presentation → proactive Pet behavior. Each stage reuses the existing
Corner, stores, capability index and shared executor; no second engine or registry.
Plan written: [`2026-10-27-app-pets-rollout.md`](../superpowers/plans/2026-10-27-app-pets-rollout.md).
Implementation issues (all 6 stages complete): ~~#338 identity/scope~~ (#356, merged 2026-10-30) → ~~#339 promotion/consent~~ (#360, merged 2026-10-30) → ~~#340 memory~~ (#361, merged 2026-10-30) →
~~#341 `/mods`~~ (#362, closed 2026-10-31) → ~~#342 detached presentation~~ (#364, closed 2026-11-01) → ~~#343 proactive behavior~~ (#366, merged 2026-11-02).
Study copy (diagrams, reasoning, interview notes; not the source of truth for tasks): the owner's DoraX Master Blueprint and its pages — [AI turn](https://claude.ai/artifact/4jFrmW4XwXuetpV7sp5YLD), [target architecture](https://claude.ai/artifact/CDYUTY2zVpMTQDcSbyCQzT), [harness and graph](https://claude.ai/artifact/NX49kAEX2FskD9XWM57MmS), [agent blueprint](https://claude.ai/artifact/T7U6PWYuhZvbgCCdLc56sf).

Also open: cloud sessions must never merge their own PR (#114 merged before review).

## Skipped hand checks (re-check in one pass before any `ship it`)

- #224, #210, #194 — merged without a hand check on the owner's word, 2026-10-11 (none was `Hand check: required`).

## Hand-check queue

- **Harness/Rex integration:** Advanced ▸ Context-Dock MCP Server retains enabled state and shows port `8213`; per-app Connections shows Installed Packs and Live App Actions; Rex dynamic actions and smart menu availability remain available. Antigravity read-only history validation previously returned an empty answer; the quota-stopped investigation is unresolved and is not claimed fixed.

- (none waiting; #175's injection test passed with #187 on 2026-10-06)

Checked and passed: #118, #119, #121, #123, #125, #127, #137, #141 (2026-09-29/30); #148, #163, #164, #170, #174 (2026-10-04); #187 (#184, incl. #175's injection test) (2026-10-06).
A failed check becomes a `Fix:` issue at the top of the queue and its sentence goes into the matching test (routing: `RoutingPhrasebookTests`).

## Done — earlier log (2026-09 to 2026-10, table)

| Date | Task | PR |
|---|---|---|
| 2026-10-30 | #340 App Pets Stage 3: Three-tier memory separation (`AppPetMemoryController` for Tier 1 Pet identity memory with inferred confirmation, `CombinedWorkspaceMemory` for Tier 2 shared working memory across connected participants, `preferences.md` for Tier 3 Mac-wide Global memory; `dorax_remember` MCP tool saving to `preferences.md` with zero shell fallbacks; provider context projection with token budgets and near-limit choices; 'App Pet' header badges); owner hand-checked ("every request worked prefectly") | #361 |
| 2026-10-30 | #339 App Pets Stage 2: participant consent, atomic Combined Chat promotion, and General Chat TurnScope isolation — first-class ParticipantSet with minimumAdditionalPets offer ('+ Messages' preview chip + 'Connect Messages to this chat'), atomic in-place Combined Chat promotion without copying transcript, action approval separation, regression test forbidding hybrid 'Mail General Chat' identity | #360 |
| 2026-10-30 | #338 App Pets Stage 1: Pet identity (`AppPetID`) and single-Dock scope switching — clicking a running-app icon selects that Pet inside the Dock without activating the app, explicit Open App stays in the icon menu, ⌘ tap / empty-Backspace returns to Global Context, existing `dock_app_<bundleID>` history preserved; owner hand-checked ("working prefect") | #356 |
| 2026-10-26 | #208 P13: scripting-dictionary rung — read any scriptable app via its sdef; tool-less providers get a deterministic live property read (`sound volume`, `current track`) before the model, adapter/lanes untouched; owner hand-checked "312 passed" | #312 |
| 2026-10-26 | #318: unify Global Context + frontmost Context Dock into one surface (`SurfaceFocus` + pure decide fn; frontmost = default focus, ⌘ zooms to Global; lanes untouched; "never merge layers" reworded); owner hand-checked "320 passed" | #320 |
| 2026-10-19 | P5: Progress panel shows the whole reasoning trace — Understood→Lane→Tools→Chose→Gate→Result; folds #185 | #299 |
| 2026-10-19 | #300: graphify is platform-specific — documented, not mirrored | #301 |
| 2026-10-19 | P4: pre-model shortcuts report a "Shortcut: …" step | #297 |
| 2026-10-19 | Fix: mail.search scans in bulk (was 9-28 s per call); owner hand-tested ("merge 279") | #279 |
| 2026-10-18 | P3b: the app agent's two lanes — data never takes the window, UI lane's last rung is Computer Use | #295 |
| 2026-10-18 | S5: the router learns from the owner's picks | #294 |
| 2026-10-18 | Claude project setup — connectors off, skills parity, model routing | #291 |
| 2026-10-11 | A `dorax_ask` inside a `dorax_ask` is refused, not recursed (Mail chat showed 6 stacked rows, each failing after ~60 s); hand check skipped | #224 |
| 2026-10-11 | Spawned `claude`/`codex` CLIs drop the host Claude Code session's env ("Not logged in" in Mail chat when DoraX is launched from a Claude session); hand check skipped | #210 |
| 2026-10-11 | A `[TERMINAL_COMMAND: …]` directive runs and is hidden in app scopes (Corner Finder chat "list the files in Downloads"); hand check skipped | #194 |
| 2026-10-11 | Desktop planner takes the Coordinator line | #240 |
| 2026-10-11 | #232 Corner dock magnification: continuous, unclipped, macOS-Dock smooth; search, clipboard, selection, shelf and feedback icons magnify too; owner hand-tested ("234 passed") | #234 |
| 2026-10-11 | Clipboard board: ⌘↩ with several clips opens a paste-target picker; a mix of images with text or files pastes the images, not row labels; multi-clip drag to Finder; owner hand-tested ("237 passed"). The #232 session merged it itself — planners merge, builders never | #237 |
| 2026-10-11 | Recovered from backup: MCP servers match bundle ids case-insensitively (Safari chats see `safari-mcp`); an app's name doing its ordinary job ("console", "notes") no longer offers that app; owner hand-tested ("231 passed"). Follow-ups: #233, #235 | #231 |
| 2026-10-10 | Build log goes to `.build/build-debug.log`; `dev-run.sh`/`build-debug.sh` print only `build: OK` or the errors (agent tokens per build); owner hand-tested | #226 |
| 2026-10-10 | #195 P1: the Mail search shortcut claims only an exact "search/find …" command and answers headless through `mail.search` (Mail's window untouched); the owner's "from" sentence goes to the model; panel no longer says "Answered without running anything" after a step; owner hand-tested | #209 |
| 2026-10-10 | UI/UX: "/" jumps to any app's scope from Global or a Context Dock (owner's Corner lane) | #222 |
| 2026-10-10 | UI/UX: Finder from Global is Finder's own Context Dock, with an Ask AI row (owner's Corner lane) | #221 |
| 2026-10-09 | Corner UI/UX: one field — apps are steps inside Global; ⌘ and swipes walk them (owner's Corner lane) | #220 |
| 2026-10-09 | Corner UI/UX: layout previews show the desktop's windows; the app card opens in the sheet's right half (owner's Corner lane) | #219 |
| 2026-10-08 | UI round 2: list duplicates, Dock ← chip, command arrows, Context Dock pill, drag to dock (owner's Corner lane) | #218 |
| 2026-10-08 | Corner: resting on the apps folds into the dock; one ← back chip for every scope (owner's Corner lane) | #217 |
| 2026-10-08 | Corner: Terminal freeze and keys; droplet split; app step-in rests as its own Context Dock (owner's Corner lane) | #216 |
| 2026-10-07 | Corner: running app icons manage windows; pinned extensions in the apps piece; compact app card (owner's Corner lane) | #215 |
| 2026-10-06 | E1c: Claude Code CLI loses WebFetch/WebSearch/Bash in private-data chats; `dorax_read_url` / `dorax_run_command` and on-device tools go through the outbound gate; owner hand-tested ("184 passed") | #187 |
| 2026-10-05 | Mail chat reads the message body (selected, open or latest; Mail closed or open), fenced and capped; never routes Mail to Messages; owner hand-tested. Gate test moved to #184 | #183 |
| 2026-10-04 | Mail chat: choices only for matching routes; a turn that ran a step shows no pick card (Corner, Dock, chat window); owner hand-tested ("quit mail") | #181 |
| 2026-10-04 | E1b gate: Mail/Messages/Notes reads count as untrusted, shell allow-list, only the exact typed URL is trusted, every tool name classified; text-recovered sends go through the gate (injection hand check owed) | #175 |
| 2026-10-04 | Drop Shelf is an icon at the end of the dock in every app, Dock and Corner; the floating card is gone; owner hand-tested | #174 |
| 2026-10-02 | Flaky turn-log and Shortcuts temp-file tests fixed (hand check optional) | #171 |
| 2026-10-02 | E2 Recorder: one trace per turn in the turn log; owner hand-tested | #170 |
| 2026-10-02 | Builder pauses after one required hand check; `hand-check-optional` label; "merge N without hand check" | #168 |
| 2026-10-02 | Finder chat carries out a resolved call or says why not; owner hand-tested | #163 |
| 2026-10-01 | E1 outbound gate: private + untrusted turns ask before sending out (owner hand-tested; gaps in #165) | #164 |
| 2026-10-01 | A read-back that disagrees with the request fails the step | #142 |
| 2026-10-01 | Clipboard notice no longer blocks the frontmost app | #144 |
| 2026-10-01 | Chat transcript rewrite loop no longer pins the main thread; app quits during a turn; owner hand-tested | #148 |
| 2026-09-30 | Skill audit of 16a–18: 4 P1 fixed (approval queue instead of a dropped request, cancellable file search, `nonisolated ShortcutsService`, per-file VoiceOver labels on file cards); 15 P2 listed in the PR; owner hand-tested | #141 |
| 2026-09-30 | Result cards skip `~/Library` / system paths from step output (iCloud Drive and paths the answer names are kept) | #138 |
| 2026-09-30 | Flaky `AXMenuReaderScriptedFallbackTests` fixed: each reader posts as itself, each test listens to its own (5×2241 green) | #136 |
| 2026-09-30 | Old Shortcuts route retired: only `run_shortcut` (16d) runs a shortcut; owner hand-tested | #137 |
| 2026-09-24 | Plans, blueprint, harness, check.sh | #76 |
| 2026-09-24 | Corner fixes (restore, folder preview, pins, Dock navigation) | #79 |
| 2026-09-25 | One-shell dock; → never runs a system command (D4); ↑ reaches Global (F2) | #80, #81 |
| 2026-09-25 | First letter typed from the resting strip no longer lost (B5) | #82 |
| 2026-09-25 | Selection in the Corner (D10 ✅): the Dock's rows on the captured selection, answers in the card, Share, "send to …" with confirmation, Quick Note, file preview, Computer Use rule | #84 |
| 2026-09-25 | AGENTS.md: Dock/Corner rule, 00-NOW.md in "Start here" | #88 |
| 2026-09-25 | Menu safety list (4a): whole words; History ▸ Forward is navigation; Reopen Last Closed Window / Recently Closed stay in results; page rows still open by URL; unsure stays gated | #91 |
| 2026-09-25 | Safari tabs in the Corner (D13): Context Dock folds into its tab bar | #89 |
| 2026-09-26 | Pins in the Corner strip (4b): per-app pins of menu commands, actions, extensions and tabs lead the app's bar; any app with pins gets the bar; pinned destructive commands still ask. Safari "Save as Markdown" / "Ask AI" actions not built (asked in PR) | #94 |
| 2026-09-26 | AppleScript runs on one serial queue (fixes the Safari tab-click crash) | #95 |
| 2026-09-26 | Keyboard rules (task 5) in the shared `DockKeyRules`: result focus, pill row, empty-field Backspace ladder, list arrows, Return, Space, Finder folders, ⌘R in the Corner; one key press, one handler; ←/→ walk the apps both ways | #96, #98 |
| 2026-09-27 | AppleScript re-entrancy crash: one recursive lock owned by a thread, not `DispatchQueue.sync`; also the Corner dock auto-hides and shows (setting) | #100 |
| 2026-09-27 | The Corner no longer pulls DoraX in front of the app you are using; no blink when the strip hands the keyboard back | #101 |
| 2026-09-28 | Safari actions (task 6): Ask AI about this page, Save as Markdown (Downloads, never overwrites, Reveal); sensitive pages refused | #102 |
| 2026-09-28 | Per-app settings card: pin beside +, ⚙ in the app chip opens Can do / Sees now / Allowed | #105 |
| 2026-09-28 | Remaining scopes (task 7): a Global Command's row steps in, never runs (D4, D5); attach Finder's front folder (D7); D14 marked; D6 left for the owner | #106 |
| 2026-09-28 | Plugins from search open in the Corner's board (D6); Finder in front lists its menus; the Dock's window layouts in the app field | #107, #108 |
| 2026-09-28 | Sensitive pages never reach the chat: the page reader keeps only the origin and the guard's reason; `read_page` returns the refusal; sensitive tabs listed by origin (task 9) | #111 |
| 2026-09-28 | The Dock's menu reader never runs System Events on the main thread; the walk runs off-main and fills in (task 10) | #110 |
| 2026-09-28 | ⌘R in the Dock re-reads the app's menus, one rule and one re-read shared with the Corner (task 11, C12) | #112 |
| 2026-09-28 | System connectors: Global Commands as chat tools — reads free, writes ask, same runner as the Global row (task 12a) | #113 |
| 2026-09-29 | App Packs page in Settings: one switch per pack, detail page with the card's sections, "Sends data out" (task 12b) | #114 |
| 2026-09-29 | Activity rows: one row per real step in General Chat, Dock and Corner; read-back results; picker risk Medium; status reads preferred (task 14) | #115 |
| 2026-09-29 | Result cards for every chat turn: paths in an answer or step output become Open / Reveal / Quick Look / drag cards in Dock, Corner and the Chat Window; owner hand-tested (task 16b). Follow-up: paths under `~/Library` from step output are noise | #118 |
| 2026-09-29 | "find my …" no longer routes to Find My: phrase-like app names need a real cue, discovery never launches an app, a generic Edit row is not an answer to a search; owner hand-tested (task 16e) | #119 |
| 2026-09-29 | Model-first routing: the keyword shortcut preempts the model only on an exact command; the model picks from the scoped app's commands; phrasebook tests of the owner's real sentences (task 17) | #121 |
| 2026-09-29 | File search with Spotlight off: `find_files` agent tool (Spotlight, then a bounded scan of Desktop, Documents, Downloads, iCloud Drive), Finder pack and `dorax_find_files` MCP tool; owner hand-tested (task 18) | #123 |
| 2026-09-29 | Output files: `write_output_file` writes .md/.txt/.csv/.docx into `~/Documents/DoraX Outputs/` (never overwrites, confined to that folder, approval sheet, refused when unattended) and shows a card; `dorax_write_output_file` on the MCP server; owner hand-tested (task 16c) | #125 |
| 2026-09-29 | Shortcuts connector: `list_shortcuts` and `run_shortcut` (exact/case-insensitive name from the list, High-risk approval sheet, 60 s timeout, output cap, refused when unattended) and MCP twins; "shortcut" is a noun, not the Shortcuts app; owner hand-tested (task 16d) | #127 |
| 2026-09-29 | Approval bridge: a CLI turn DoraX launched gets the normal approval sheet; unattended refusal is per-run (task 16a) | #117 |

## Owner decisions (append-only)

| Date | Decision |
|---|---|
| 2026-09-24 | Name: **General Chat** everywhere, never "AI Assistant". |
| 2026-09-24 | Priority: move the ⌥⌥ Dock into the Corner with exactly the same behaviour, functions and navigation. |
| 2026-09-24 | Swipes in the Corner: exactly the Dock's, horizontal and vertical, over the input only (`00-DOCK-AND-CORNER.md` §4b). |
| 2026-09-24 | Selection actions + swipes are one task (`corner-parity`). |
| 2026-09-24 | Global Context lives on the ⌘⌘ row; no separate hotkey row. |
| 2026-09-25 | Selection in the Corner: **B** — reuse the Dock's rows through a bridge now, extract later. Conditions: (1) behind a `SelectionActionProviding` protocol, the Corner never names DockCore; (2) works cold, before ⌥⌥ was ever opened (verified: DockCore is built at launch); (3) Corner-side tests for rows, order, close button, Esc; (4) GitHub issue "Extract SelectionActionSource out of DockCore", must land before the Dock retires. |
| 2026-09-25 | Selection AI rows (Ask AI, presets) run through the Corner's own ask path; the prompt lives only in `DockPill.selectionAIPrompt`, which the Dock also reads. |
| 2026-09-25 | Selection Share rows left out of the Corner for now; D10 stays 🟡 ("Share missing") until they return. |
| 2026-09-25 | The Corner captures the selection when it builds its list and runs every row on that copy, never on the live Dock payload. |
| 2026-09-25 | New bug-fix sessions wait until the Selection PR merges. |
| 2026-09-25 | Replaces "Share left out": the Selection card does everything the Dock's Selection does **inside one panel** — answers (never a second card), Share (the app's own share routes: native destinations, typed "send to …"), file preview, all extensions. D10 → ✅ when these ship. |
| 2026-09-25 | AX-driven work (menus, Writing Tools, writing into another app) runs only with Computer Use on for that app; otherwise the user's AI provider does it (surface-cost spec). |
| 2026-09-25 | Quick Note: a Save-to-Quick-Note action on answers; the knowledge graph gets no action. |
| 2026-09-25 | Test sends go only to the owner (Gokula Kannan J). |
| 2026-09-25 | Selection test matrix: Safari is checked like the other apps, not in depth. |
| 2026-09-25 | The Context Dock (frontmost-app chat) folds its field away at rest into a bar of the app's own things — pinned actions, open tabs, pinned tabs — like Global Context's running apps; not Global's pins. Open tabs in #89; pins are task 5. |
| 2026-09-25 | ⌥⌥ opens the **Dock**, ⌘⌘ opens the **Corner** — fixed, no setting. Task 3 ("⌥⌥ opens Dock / Corner" setting) is dropped. |
| 2026-09-25 | Chat Window hotkey stays **⌃C** (advised ⌃⌥C). Known cost: a global hotkey takes the key from every app, so ⌃C no longer interrupts a running command in Terminal (or reaches any other app) while DoraX runs. Revisit if that bites. |
| 2026-09-25 | Safari tabs show as **pills in the Corner's strip next to the input**, like the Dock's tab strip — not as rows in the result list. The strip auto-sizes. |
| 2026-09-25 | The Corner's strip holds the user's **pins per app**: tabs, menu commands, app actions (e.g. Safari: Add to Bookmarks, Export as PDF, Save as Markdown, Ask AI) and the user's own actions. |
| 2026-09-25 | Every Corner scope (frontmost app / Context Dock, Safari, …) uses the **same shell size, field and strip style as Global Context** — one look, not a wider or smaller variant per scope. |
| 2026-09-25 | UI changes are checked by eye against a reference screenshot before a PR is called done (AGENTS.md); tests alone are not enough. |
| 2026-09-26 | Build Safari **"Ask AI about this page"** and **"Save as Markdown"** as app actions (task 6, after task 5). |
| 2026-09-26 | While typing, every Context Dock is compact: no tabs pill, no pinned pages, no extensions — just attach (+), send and pin; no expand. Replaces "Safari's tabs stay while a question is typed" (2026-09-25). An app's pins show in its bar and the field's pill at rest, ahead of the tabs. |
| 2026-09-26 | B2 (Backspace into inline text pills) is "—" in the Corner: its scope is one chip outside the text; leaving it is B3. (Accepted by merging #98, which asked for it.) |
| 2026-09-29 | Strict order: finish 16 (a, b, e) and 17, hand test, merge, then 18. 16c/16d move after 18. |
| 2026-09-28 | "App Pack" is the name for an app's bundle of actions, skills, menus and tools; System packs group Global Commands. No Discover/marketplace in 1.0. |
| 2026-09-30 | Planner (cloud) and builder (Mac Desktop) roles; GitHub issue labels are the queue; hand-check queue emptied — all merged work through #137 checked by the owner. |
| 2026-10-01 | AI engine plan accepted: `docs/master/00-AI-ENGINE-PLAN.md` (#161). E1–E8c are 1.0; E9–E16 are Labs. |
| 2026-10-01 | Security first: E1 (#149) runs next, then #146, E2, #147. #134 stays needs-owner. #44 closed (fixed in f2d3d5f). |
| 2026-10-01 | On-device fixes (E5a, E5b) are 1.0: on-device chat ships today and loses its history. |
| 2026-10-01 | The engine plan file defines tasks; this file sets the order. The owner's Master Blueprint pages are the study copy, not a second plan. |
| 2026-10-04 | E1b yes (#165): Mail/Messages/Notes reads count as untrusted; shell commands use an allow-list; only the exact typed URL is trusted. Runs after #147, before E3. |
| 2026-10-05 | Merges (A): only the cloud planner merges, on the owner's words "merge <n>" in the planner chat. The Mac builder never merges, even after a passed hand check. |
| 2026-10-05 | Owner "yes": the owner's "N passed" (hand check) is also permission to merge that PR once CI is green; docs-only PRs (no hand check) the planner merges itself once CI is green. |
| 2026-10-06 | Adopted the app agent + plugin manager plan: two lanes (data never takes the window; UI lane's last rung is Computer Use), menus out of the default prompt, plugin manager fronting existing registries, CLI learner, curated catalog, solved-task library. P1–P12 = #195–#206; P1–P3 go before #180/#185 (`00-APP-AGENT-PLUGIN-PLAN.md`). |
| 2026-10-27 | Product end state: **one Dock**. A normal launch opens the frontmost **App Pet**; Global Context is the launcher/home. Centre and corner are placements of the same shell. |
| 2026-10-27 | Running/pinned app icons are dormant Pets: click switches the Dock to that Pet; drag out creates a persistent detached Pet backed by the same profile, conversation stores and agent harness. |
| 2026-10-27 | Every Pet composes app identity, knowledge, skills, connectors, capability routes, conversation, short/long memory and `/mods`; it is not a permanent model process and not a new registry. |
| 2026-10-27 | Cross-app requests connect the minimum required Pets and promote the same thread to **Combined Chat**. Connecting scope is separate from write/outbound approval. |
| 2026-10-27 | Headless first: do not launch when a route can finish headlessly; start hidden if only the process is needed; explicit open/show launches directly; visible UI used only as fallback asks before taking focus. |
| 2026-10-27 | Selection, clipboard, windows, files, native sharing and notifications are shared host capabilities available to all Pets through one scope/approval/execution/verification layer. |
| 2026-10-27 | Command or empty Backspace returns an App Pet to Global Context without recreating the Dock or discarding typed text. |
| 2026-10-27 | #327 architecture confirmed after clarification: headless means structured adapter/API/MCP/CLI/Shortcut work, not Computer Use; Computer Use is the visible-UI last resort. Clicking a running-app icon changes the active Pet inside the same Dock and does not foreground the underlying app or create a window; dragging detaches it. |
| 2026-10-28 | **General Chat and App Pet Chat are separate identities.** General Chat is Dora's Mac-wide conversation and may use an app ability only for the current turn; this does not rename it, load Pet memory or restrict later turns. **Open in App Pet** explicitly creates the anchored, remembered app conversation. Combined Chat requires persistent connected Pets, not merely multiple tool routes. |
| 2026-10-28 | **Pet presentation & expansion lifecycle:** clicking/double-clicking the floating desktop mascot jumps directly to Tier 3 (Expanded Window); action receipt bubbles stay pinned until explicitly closed with ✕; micro-bar ✏️ expands into inline input `[+] [Start new chat] [↑]` without opening a window (spec: `docs/superpowers/specs/2026-10-28-pet-presentation-and-expansion-lifecycle.md`). |
| 2026-11-05 | **Two-Sided Normalized Adapter Architecture & Settings Consolidation:** Documented in `FRONTMOST_AGENT.md` (§7) and `CAPABILITY_LAYER.md`. DoraX acts as the governor and sandbox between frontmost apps and AI providers (Claude Code / Codex / Gemini), replacing fragmented manual scripts with the 3-Tier Escalation Ladder (built-in/UTCP → synthesized scripting → Computer Use UI automation). Settings UI consolidated via Task #373 (`docs/superpowers/specs/2026-11-05-streamline-settings-and-extensions.md`). |
| 2026-11-08 | **Apple API opportunities noted (not yet owner-confirmed):** (1) Foundation Models native image input (macOS 26.4+) — `OnDeviceToolBridge` already uses `FoundationModels` but falls back to Vision OCR for images; native multimodal is now available. Filed as **#397**, queued after E5b (#153). (2) Siri AI / App Intents (macOS 27.3 dev preview) — expose OpenAppPet, SwitchScope, SummariseContext as App Intents so Siri AI can invoke them. Filed as **#398**, Labs / post-1.0. Neither is `ready` until the owner labels it so. |
| 2026-11-09 | **Agent harness model (owner direction, details pending approval):** the AI provider is only the brain; Context-Dock is the harness ("our version of the Claude app"): it builds context from the frontmost app and selection, offers skills by name and a small tool core, runs tools, asks approval, verifies and **learns**. Menu commands stay, with two jobs: knowledge (titles, never pressed to know) and action as rung 3, above Computer Use and below saved skill / direct data / AI-written script, except in the UI lane where the menu goes first. A route that worked is saved as a skill (script, direct call or menu path, not only clicks) and tried first next time, on-device too (learn online, replay offline). Spec: `docs/superpowers/specs/2026-11-09-agent-harness-model.md`. Proposed work H1–H6 is not filed until the owner approves the spec and its §13 questions. |
| 2026-11-09 | **Agent harness spec approved** ("Confirm, do best that fits our app"): `docs/superpowers/specs/2026-11-09-agent-harness-model.md` rev. 3, Goldfish review 4 = 0 blocking. Owner confirmed: (13.1) read skills auto-save with "Saved as a skill · Undo", write/send/delete skills are offered ("Save as a skill?"), per #205 rule 4; (13.2) a replayed skill is approved like a fresh run, with existing "always allow" honoured and delete/send never standing, per SAFETY.md; (13.5) learned skills are listed in the app's Resources (Global tab for global ones) under "Made by DoraX", replacing #205 rule 6's "Settings › Plugins". (13.3, delegated) the menu browser stays as a power-user view. Filed **#405–#413** (H0–H6); none `ready` until labelled. |
| 2026-11-09 | **Unified Spotlight-Pet Surface approved** ("Yes make it prefect"): dissolves the modal ⌘ toggle between Global Context and App Pet into a single, context-biased intent bar. Queries simultaneously evaluate frontmost menus (boosted +500), global apps, system commands, files, and clipboard clips. High-confidence commands display inline ghost completion and run instantly on ↵. Natural-language questions apply a -100 penalty to incidental file keyword collisions, boosting [ 🤖 Ask Pet ] and [ 🌐 Search Web ] to the top. Spec: `docs/superpowers/specs/2026-11-10-unified-spotlight-pet-surface.md`. |
| 2026-11-09 | **Docs audit cleanup (owner: "do 1–5, delete CONTEXT.md, … do the best thing"):** `CONTEXT.md` and its generator `generate-context.sh` deleted (a June snapshot naming 24 removed files and the retired layer rule). `docs/ENGINEERING_TODO.md` deleted (99% duplicate of `docs/history/ENGINEERING_TODO.md`; TODOs live in #69–#74). `CHANGES.md` (journal stalled 2026-07-21), `FOUND.md`, `PRERELEASE_AUDIT.md`, `ARCHITECTURE_RELEASE.md` moved to `docs/history/`. Kanban Pro's `.github/copilot-instructions.md` and `ORGANOGRAM.md` (auto-generated on project load; swept into git by #371; left for triage on 2026-10-27) untracked and gitignored, so Kanban Pro keeps writing them locally and GitHub Copilot stops reading Kanban rules as repo instructions. `docs/engineering/codebase.md` refreshed against the code; `CLAUDE.md` skills table marks Mac-only skills. |
| 2026-11-12 | **App Pet composer, Claude-style:** in an App Pet conversation the provider chip moves from the header to a lower row inside the composer — `[App ⌄] [Provider · meter ⌄] … [+]` under the field row — so switching provider is one click where the user types. The header no longer draws it there. Global Context, scopes stepped into from it, the clipboard board and every pre-chat phase keep the single Siri-size field row. Rule: `AppChatComposerToolbar`. General Chat's composer is not changed by this decision. |
| 2026-11-18 | **U1 — Collapse split-brain chat pipeline:** unify Corner App Pet (`DockCore+AIChat.swift`) onto `AppScopedChatService.send` (`TurnEngine.run`) so General Chat and Corner App Pet share one execution pipeline and persist rich cards, chips, and receipts across thread switches (shipped in PR #474; last-mile on-device/card persistence in U8d). |
| 2026-11-18 | **U2 — General Chat scope isolation, OS primitives & screenshot/directive fixes:** (U2a) never bleed `previousFrontmostApp` into `.general`/`.thread` `effectiveBundleId`; (U2b) strip the 40-item `Menu commands` group from `ScopedAppPromptBuilder.appIdentityBlock`; (U2c) treat OS Core System Primitives (`calendar.*`, `notes.*`, `reminders.*`, `contacts.*`, `finder.*`, `window.*`, `system.*`) as ungated in General Chat and auto-borrow read-only routes for explicitly named apps; (U2d) route `"show me my screenshots"` to the user's configured screenshot folder + Spotlight `kMDItemIsScreenCapture == 1`; (U2e) recover `capability_call` directives in `ScopedTurnRunner`; (U2f) replace brittle keyword tool-withholding gates with capability-driven routing (shipped in PR #475; U2b completion in U8d). |
| 2026-11-18 | **U3 — Single canonical `.doraxpack` v2 format & 5 first-party dogfooded packs:** consolidate the 6 overlapping plugin/pack formats into `.doraxpack` v2 (`pack.json` + `AGENT.md` + `modes.json` + `skills/*/SKILL.md` + `scripts/` + `page_scripts/`), ship 5 first-party packs in `Packs/` (`Finder`, `Safari`, `Mail`, `IINA`, `Antigravity`), and bind all resources atomically via `StorePackInstaller` and `CapabilityRegistry` (shipped in PR #476; full `CapabilityRegistry`/CLI/MCP/modes wiring in U8c). |
| 2026-11-18 | **U4 — 4-Stage Agentic AI Pack Builder:** `AgenticAIPackBuilder` performs Stage 1 offline bundle introspection (including `.app/Contents/MacOS/` embedded CLIs like `iina-cli`, `Info.plist` URL schemes, `PATH` `--help`, `sdef`, cached menus, Shortcuts, and local IPC sockets) + Stage 2 version-cached official vendor docs/GitHub/OpenAPI/`utcp.io` lookup + Stage 3 deterministic 8-channel selection + Stage 4 `0644` staging, read-only `--help` dry-run, and `OwnerReviewCard` (shipped in PR #477; UI wiring into `PluginCreatorPane` and Notch approval in U8a). |
| 2026-11-18 | **U5 — Dual-engine Safari power (two-way Web Extension bridge + `safaridriver --mcp` escalation):** combine Engine 1 (`Context-DockExtension` executing declarative pack `extension_hooks` / `page_scripts/*.js` on real tabs with `withheldPageBlock` sensitive-URL blocking) and Engine 2 (`SafariEscalationPolicy` escalating to `safaridriver --mcp` for console logs, network inspection, screenshots, and multi-step automation) (shipped in PR #478; live chat/`CapabilityRegistry` wiring in U8b). |
| 2026-11-18 | **U6 & U7 — Spec archival, Dynamic Notch `.doraxpack` v2 (`views.notch`), and Apple `container` sandbox:** (U6, PR #479) archive pre-November superseded specs into `docs/history/specs/` with `docs/README.md`; (U7, PRs #480 & #481) unify Notch window tiling with `WindowManagementService.shared`, add `.notch` (`wing` + `page`) to `PluginManifest`, add `NotchPinStore` + `[ + Notch ]` per-app action strip, and support optional Apple `container` CLI micro-VM sandboxing in `PluginScriptRunner`. |
| 2026-11-20 | **U8 — Last-mile blueprint wiring (`U8a–U8d`):** wire `AgenticAIPackBuilder` + `OwnerReviewCard` into `PluginCreatorPane` and `DynamicNotchLiveActivityView` (`U8a`), wire `SafariEscalationPolicy` + `ExtensionHookRegistry` into `CapabilityRegistry` and `AppScopedChatService` (`U8b`), complete `StorePackInstaller.installV2` binding for `CapabilityRegistry`/`cli_tools`/`mcp_servers`/`modes.json` (`U8c`), and finish `ScopedAppPromptBuilder` 40-menu removal + thread card persistence (`U8d`). |
| 2026-11-20 | **Unified Spotlight-Pet Surface & General Chat Scope Integrity queued (owner direction):** (1) Queued the **Unified Spotlight-Pet Surface** (spec `docs/superpowers/specs/2026-11-10-unified-spotlight-pet-surface.md`) directly into `## Queued (next)` to dissolve modal ⌘/Backspace switching into a single, context-biased intent bar. (2) Queued **General Chat Scope Integrity fix**: eliminate `effectiveBundleId` fallback to frontmost app in `.general` scope (`AppScopedChatService.swift:1885`), stopping frontmost menu bar bleed into global chat; wire native OS fast-paths (0-LLM window arrangement) and post-update running app restart verification card. |
| 2026-11-23 | **Unified Global Launcher, Bounded Search, Green Dots, Window Management & Pinned Actions (owner direction):** (1) Complete surface unification: no separate Context Dock — both `⌘⌘` and `⌥⌥` open the same Unified Global Launcher in the user's chosen placement (Center or Bottom); `⌘,` remains reserved for direct Frontmost App Chat. (2) Raycast-grade Window Management in Global Context: typing `left`, `right`, `center`, `maximize`, `tile`, `arrange` executes `WindowManagementService` on the underlying active frontmost app window (0ms native snap) and displays under `Window layouts`. (3) Visual indicator: running applications display a green status dot (`isRunningApp == true`). (4) Pinned Actions: adopt Context Dock pins directly into unified surface — top 2–3 pinned actions for frontmost app appear as satellite micro-pills beside frontmost app chip (`[ ✳️ Safari ⌄ ] [ 📄 PDF ] [ 🔗 URL ]`), elevate to `★ Pinned for <App>` with `+300` score boost and numbered shortcuts (`⌘1`, `⌘2`, `⌘3`), and support `⌘P` toggle. (5) Bounded file search: disk/file queries strictly search user-selected folders configured in App Settings (`settings.useCustomSearchDirectories` / `settings.searchDirectories`), protecting privacy and performance. (6) Raycast/Spotlight canonical results grouping: Top Hit -> Frontmost App Actions -> Applications -> Commands -> Open Tabs -> Window Layouts -> Files & Folders -> Dual AI Fallbacks (`Ask Dora` ↵ for General Chat, `Ask <App> Pet` ⌥↵ for Frontmost App Pet, `Search Google` ⌘↵). (7) Self-learning top hints via `GlobalPickMemory` and `UsageTracker`. Spec: `docs/superpowers/specs/2026-11-23-unified-global-launcher-and-file-boundaries.md`. |
| 2026-11-29 | **Owner delegated three calls ("make decisions like your app, and start"):** (1) **#160 E8c** — the deterministic heuristic judge from #394 (>= 90% agreement with the 20 hand grades, above the 16/20 bar) is enough for 1.0; a Claude Sonnet model judge moves to Labs after 1.0, on demand only. (2) **#134** — not blocked: both follow-ups were settled 2026-10-20. Follow-up 1 (⚙ on an app scoped from Global) already ships: an app stepped into from Global rests as its own Context Dock with the ⚙ chip (`7e609b07`, `ac024d0f`). Follow-up 2 (each card action shows its existing shortcut) is built now on `claude/issue-134-settings-card-followups`. (3) **1.0 release order:** B3 #36 signed + notarized install first, then B1 #34 Onboarding, B4 #37 Privacy, B2 #35 Settings, B7 #40 Accessibility, B5 #38 Receipts, B6 #39 Feedback, B8 #41 Crash reporting. B3 needs a Developer ID Application certificate (paid Apple Developer Program); this Mac has only Apple Development certificates, so B3's build work waits on the owner buying it. |
| 2026-11-29 | **Developer ID certificate deferred to next month (owner):** owner plans to purchase the paid Apple Developer Program / Developer ID Application certificate next month. Leave **#36 B3** (signed/notarized install + signed updates) on hold as-is until then; **#34 B1 · Onboarding** is next for 1.0. |
| 2026-12-01 | **Agent harness hardening planned (owner: "make doc perfect, understand our app clearly and plan, like your app"):** an external agent playbook was checked against the code. Keep one engine and code-based routing; ruled out specialist agents, a graph engine, a vector memory store and a pre-1.0 model judge. Real gaps: the read-only promise is enforced by trimming the tool list, not where tools run (#357's cause); there is no single effect field; substring classifiers (#235); no per-turn time/spend limit; no replay case for the fixed routing bugs; no Pet memory view/delete UI. Spec `docs/superpowers/specs/2026-12-01-agent-harness-hardening.md`; issues **#504–#509**, none `ready` until labelled. |
| 2026-12-01 | **Agent harness hardening approved; owner delegated the open calls ("make it ready, and start to implement like this is your app"):** (1) spec `2026-12-01-agent-harness-hardening.md` rev 6 approved, PR #511. (2) Order: the safety core #508 → #505 → #504 goes first, because a read-only question that can press a menu (#357) matters more for 1.0 than the remaining settings pages; then #506 → #507 → #509, all before the remaining B-items (B2 #35 finished in PRs #503/#510 the same day; B4 #37 part 1 is already in review in PR #513). (3) #507 defaults: 120 s wall-clock per turn (the value `TaskRunStore.Budget` already declares) and a 200k-token cap per API turn, shown in the trace and changeable in Settings ▸ AI. |
| 2026-12-02 | **Antigravity Subscription added to Subscription Bridge (owner):** added `AIProvider.antigravitySubscription` (`AntigravityCLIService` via `agy` CLI) alongside Claude Subscription and ChatGPT Subscription across Settings ▸ Ask & Providers, Settings ▸ Privacy (Cloud), Onboarding, and Global Context Settings search (`settings antigravity` / `agy`). Hand-checked and shipped in PR #521. |
| 2026-12-07 | **App Packs extension plan (v5, rebased to `#534`) approved & queued after `#40 B7` and `#38 B5` (owner):** committed canonical spec `docs/superpowers/specs/2026-12-07-app-packs-extension-plan.md`. Locked decisions: (1) complete `#40 B7 · Accessibility` and `#38 B5 · Receipts & history` first, then execute Stages 1–3 locally on Mac in worktrees gated by `./scripts/check.sh --full` and `./scripts/dev-run.sh`; (2) Stage 1 uses typed `rex-mcp.py` `stdio` tools (`send_to_rex_pane`, `run_in_rex_pane`, auto-bound when `Rex.doraxpack` is enabled, with `OutboundGate` remote `-S` host gating and `get_rex_pane_output` private-read taint) + argv-safe `pack.json` CLI fallback + native Swift `rex events` (`OSC 7501`) stream; (3) `.restored` approvals always re-resolve targets/hosts and ask fresh approval, `VerificationStatus.notApplicable.chipLabel` displays `"No independent read-back"`, and `DoraXActionReceipt` adds optional `decodeIfPresent` evidence fields (`observedEvidence`, `probeIdentifier`, `observedAt`) while keeping its single-arg `init(_ executed:)` overload; (4) Stage 2 projects shipped `GitHub.doraxpack` onto `AppPetID.cli(command: "gh")` and wires whitespace-bounded `@` mentions into `GeneralChatSessionStore.promoteToCombinedChat`; Stage 3 migrates `AgenticAIPackBuilder` from `DoraxPackV2` to `DoraxPackV3` + MCP/OAuth introspection. |

## Open decisions (owner)

- #160 E8c: PR #394 grades replays with a deterministic heuristic judge, not a model. Is that enough for 1.0? (If yes, close #160.)
- E5: in on-device-only mode, may DoraX *offer* a cloud model when a task is too big, or never mention it? Needed before #152.
- D9 Notifications, D11 Quick Note editor, D12 Mail in the Corner: move, or drop from v1?
