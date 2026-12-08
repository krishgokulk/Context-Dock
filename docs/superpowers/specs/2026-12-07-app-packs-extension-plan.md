# DoraX App Packs: Native macOS Engineering Extension Plan (Rebased to `#534`)

Extend Context-Dock (DoraX) on `general-chat-agent` (`00378a00`, PR `#534`) to bring Rex’s deterministic, verifiable ergonomics across installed macOS apps and headless CLI/MCP capabilities—building strictly on shipped subsystems (`AppPack`, `AppPetID.cli`, `MCPClient`/`MCPRuntime`, `MCPOAuthService`, `OutboundGate.TurnTaint`, `DoraXActionReceipt`, `VerificationStatus`, `ApprovalCenter`, `SolvedSkill`, `SolvedSkillCapture`, `LearnedSkillJob`, `GeneralChatSessionStore`, and `AgenticAIPackBuilder`) with zero parallel registries and explicit net-delta scoping.

---

## User Review & Critical Decisions

> [!IMPORTANT]
> **Owner-approved on 2026-12-07, rebased to `general-chat-agent` `HEAD` (`00378a00` / `#534`) with all queue, routing, approval, and Stage 1–2 code-level guardrails locked in.** Recognizes everything landed in `#532` (Streamable HTTP+SSE `MCPClient`/`MCPRuntime`, remote MCP `OutboundGate`, `AppPack.isRemote`, `rex.read_pane` taint) and `#534` (7 typed local `rex-mcp.py` `stdio` tools, native OAuth 2.1 + PKCE `MCPOAuthService`) so implementation builds only the true remaining net delta.
>
> **Execution environment**: Implement strictly in local Mac git worktrees against `general-chat-agent`, gated by `./scripts/check.sh --full` and live hand checks via `./scripts/dev-run.sh` + `./scripts/corner.sh`.

- **Confirmed Queue Order (`00-NOW.md`)**: Land **`#40 B7 · Accessibility`** and **`#38 B5 · Receipts & history`** first, then begin **App Packs Stage 1** directly on top of them (Stage 1 inherits B7 accessibility primitives and B5 receipt/history infrastructure without colliding).
- **Confirmed Stage 1 Rex Routing (`#534` Parity)**: Add `rex send` (immutable block UUID + `-S` remote host binding) and `rex run --wait` as **typed `stdio` MCP tools in `rex-mcp.py` (primary, argv-safe, zero shell interpolation) with argv-safe `pack.json` CLI fallback**, paired with native Swift `rex events` (`OSC 7501`) live attention streaming.
- **Confirmed `.restored` Approvals & `notApplicable` Display Copy**:
  - Tighten `ApprovalCenter` `.restored(commandForReplay:)` so restored command approvals **never auto-execute or blindly re-run**—every restored approval requires fresh target/host/argument re-resolution and fresh user approval.
  - Keep `VerificationStatus: String, Codable` serialized cases untouched (`verified`, `contradicted`, `unverified`, `notApplicable`), and update `VerificationStatus.notApplicable.chipLabel` from `"Executor confirmed"` to **`"No independent read-back"`**.
- **Canonical Subsystem & Type Preservation**:
  - **Participant Identity & `AppPack` Projection**: Desktop apps keep `AppPetID.app` / `AppPack.Kind.app`, system packs keep `AppPack.Kind.system`, and headless CLI tools (`gh`, `docker`) use existing `AppPetID.cli(command:)` (`cli://<command>`) mapped into `AppPack` without fake bundle IDs or fabricated running-app dock icons.
  - **Existing `OutboundGate.TurnTaint`**: Reuse the shipped cumulative two-flag `TurnTaint` (`readPrivateData` + `readUntrustedContent`, `isBoth`) and `UntrustedContent` fencing—no parallel provenance ledger.
  - **Existing `SolvedSkill` Stack (~90% Live)**: Retain `SolvedSkill`, `SolvedSkillCapture` (`build`, `buildWriteOffer`, untrusted-fence rejection, slot derivation, frozen-value checks), `SolvedSkillMatch` (`AgentToolRegistry.dispatch` gate coverage), and `LearnedSkillJob` (dedup/precedence/staleness).
  - **Existing `DoraXActionReceipt`**: Extend `DoraXActionReceipt` (aligned with `#38 B5`) with optional backward-compatible `observedEvidence`, `probeIdentifier`, and `observedAt`, and surface `VerificationStatus` directly on `AppScopedChatService.Answer` alongside `evidenceReceipts`.

---

## 1. Overview & Core Concept

- **What It Does**: Completes the net delta needed to turn DoraX’s already-shipped `.doraxpack` v3, `MCPClient`/`MCPOAuthService`, `TurnTaint`, `SolvedSkill`, and `GeneralChatSessionStore` foundations into a unified, fail-closed **App Packs** experience across running desktop apps and headless CLI/MCP capabilities inside the single Corner/Dock shell. User-facing concepts stay simple: **App Packs** (eyes and hands in an app or tool) and **Skills & Actions** (user extensions and `SolvedSkill` entries).
- **Target Audience / Persona**: macOS developers and power users coordinating across Rex, GitHub, Obsidian, Figma, Docker, cloud workspaces, and native Apple apps without losing focus or trusting unverified writes.
- **Key Value**:
  - **Minimal, honest net delta**: Leverages the 25 shipped v3 packs (including `Rex.doraxpack`, `GitHub.doraxpack`, `Obsidian.doraxpack`), `rex-mcp.py`, `MCPOAuthService`, `TurnTaint`, `SolvedSkill`, and `promoteToCombinedChat` instead of rebuilding them.
  - **End-to-end safety**: Adds the missing pre-read gates, read-phase barrier, `ApprovalBinding` pre-execution re-checks, non-idempotent reconciliation, and separate background/passive/active task lifetimes.
  - **Clean sequencing**: Lands after `#40 B7` and `#38 B5` so accessibility, receipts, and history stay unified.

---

## 2. User Experience & Native macOS Design Alignment

### Key User Flows

1. **Calm Just-in-Time Activation (`App Pet`) & `AppScopeCard` Inspection**:
   - Focusing a running desktop app whose Pack is `detected` shows one calm inline activation row inside `App Pet` (no arrival modals, separate store windows, or debug/cache badges).
   - Enabling turns on authorized read probes and attention streaming immediately while keeping all write/exec/destructive routes approval gated.
   - Clicking the Scope Chip opens existing `AppScopeCard`, extending its current `Can do`, `Knows`, `Sees now`, and `Allowed` sections with **Pack & Transport** (availability, transport, attention health + freshness timestamp, verification coverage, enable toggle) and **Skills & Actions** (`SolvedSkill` rows with run counts, success rates, staleness status, and delete).
2. **Running Desktop Apps vs. Headless CLI Capabilities (`Global Context` & Running Row)**:
   - The running-apps row displays strictly running desktop applications (`AppPetID.app`, `NSWorkspace` running state).
   - Headless CLI tools (`AppPetID.cli(command: "gh")`, `AppPetID.cli(command: "docker")`) project existing v3 packs (starting with shipped `GitHub.doraxpack`) into `AppPack` with binary/auth availability (`available | unauthenticated | missing`), appearing in `Global Context`, `@` mention pickers, and `Connect` selectors—never fabricating running-app entries.
3. **Separate Lifetimes: Background Attention vs. Passive Probes vs. Active-Turn Work**:
   - **Background Attention (`AttentionLifecycleManager`)**: Runs `rex events` (`OSC 7501`) push subscriptions or bounded polling (`live | stale | disconnected | disabled` with `observedAt` TTL and exponential backoff). Bounded polling pauses when the Corner hides; disabling a pack or quitting cancels immediately.
   - **Passive Context Probes**: Background `Sees now` refreshes cancel cleanly when the Corner hides or focus leaves that Pet.
   - **Active-Turn Work**: Explicitly requested user reads, writes, `rex run --wait`, read-back verification, and reconciliation survive Corner hide/dismissal and cancel only on explicit user Stop or step timeout (`TaskRunStore.Budget`).
   - **Snapshot Import Gate**: Cached background attention snapshots imported into a turn must pass TTL freshness validation (`observedAt`) and merge provenance into `OutboundGate.TurnTaint` before any write is eligible.
4. **In-Place `@App` Promotion via Existing `promoteToCombinedChat`**:
   - Typing `@` (at start of input or after whitespace) in `AppChatPromptPill` or `CornerGeneralChatView` opens a keyboard-navigable mention picker of running desktop apps and available CLI/MCP capabilities.
   - Selecting a participant calls the already-shipped `GeneralChatSessionStore.promoteToCombinedChat(from:connecting:currentParticipants:messages:)` (preserving fingerprint deduplication into existing Combined Chats and `ConversationKind.general.loadsAppPetMemory == false`).
5. **Bound Approval, `.restored` Tightening & Four-State Receipt Verification**:
   - Write/exec/destructive routes render in `ApprovalCard` with `ApprovalBinding` (bound host/account, immutable target UUIDv7s, canonical argument digest, verification plan, and 60s expiry timer on high-risk/remote/exec; remote SSH/Tailscale targets show a prominent host banner and disable `Always Allow`).
   - Restored `.restored(commandForReplay:)` entries never auto-run or blindly replay; they re-resolve live target/host/arguments and require fresh approval.
   - Clicking Approve runs an immediate pre-execution re-check against live target IDs, host/account, arguments, permissions, taint, and expiry—halting with an exact drift explanation and `Re-request` on any mismatch.
   - Post-action receipts (`DoraXActionReceipt`) record `VerificationStatus` + `observedEvidence`, `probeIdentifier`, and `observedAt`:
     - `verified` — *"Observed prompt echoed in block `blk-019a`; PTY status changed `idle → working` (confirms delivery, not task completion)."*
     - `contradicted` — *"Read-back observed Dark Mode is still Off after toggle."*
     - `unverified` — *"Read-back timed out (`exit 4`: Rex server unreachable); outcome unconfirmed — reconcile before retrying."*
     - `notApplicable` — Chip label **`"No independent read-back"`** (*"Executor confirmed menu action; no independent verifier exists."*).
6. **Safeguarded `SolvedSkill` Capture & Gated Replay**:
   - Retains all existing `SolvedSkillCapture` guards (untrusted-fence rejection, slot derivation, typed templates, frozen-value checks) and `SolvedSkillMatch` replay routing through `AgentToolRegistry.dispatch`, ensuring read exit-0 is never conflated with write read-back and saving a skill never saves write permission.

### Native Design System & Accessibility

- Built strictly with existing SwiftUI/AppKit Corner/Dock components, San Francisco and SF Mono (`tabular-nums`) typography, automatic macOS Light/Dark system appearance, zero-pill metadata with `·` separators, full keyboard navigation, unique VoiceOver/Voice Control labels (inheriting `#40 B7`), and geometry parity across centred and bottom Corner placements.

---

## 3. Key Product Decisions & Trade-Offs

- **Decision 1 — Typed `rex-mcp.py` `stdio` Tools Primary + Argv-Safe `pack.json` CLI Fallback (Stage 1)**
  - *Chosen Approach*: Add `rex send` and `rex run --wait` as typed argv-safe tools in `#534`’s `rex-mcp.py` (zero shell interpolation), auto-bound when `Rex.doraxpack` is enabled and backed by argv-safe `Packs/Rex.doraxpack` v3 tool / `CLIAdapterTool` fallback if the local `stdio` MCP bridge is unavailable, while running `rex events` (`OSC 7501`) as a native Swift async stream.
  - *Why*: Eliminates shell-escaping bugs, keeps Rex consistent with `#534`’s 7 existing `stdio` tools, works zero-config on Pack enable, and maintains graceful fallback resilience.
  - *Alternatives Considered*: Pure Swift shell-string CLI invocation (higher quoting risk) or MCP-only with no CLI fallback (less resilient).

- **Decision 2 — Two-Stage Route Selection (Operation Eligibility First, Quality Ranking Second)**
  - *Chosen Approach*: Filter candidate routes first by **requested operation semantics** (read vs. write/exec/destructive) → active scope → permissions/privacy policy; then rank eligible routes by **independent verification coverage** (`verified`-capable over `notApplicable`) → **target precision** (immutable IDs over mutable labels) → **transport preference tie-breaker** (`Local stdio MCP / Structured CLI` → `Native Framework / App Intents` → `Scoped Local/OAuth HTTP+SSE MCP` → `AppleScript / JXA` → `URL Scheme / Shortcuts` → `AX Menu`).
  - *Why*: Guarantees a read route never satisfies a requested write and transport never outranks safety or verification coverage.

- **Decision 3 — Pre-Read Authorization & Cumulative `OutboundGate.TurnTaint` Barrier**
  - *Chosen Approach*: Gate every pack/passive/turn probe on scope, read permission, `PrivateContextPolicy`, timeout, and cancellation *before* dispatch; merge cumulative `TurnTaint` flags (`readPrivateData`, `readUntrustedContent`, or both) across initial reads, imported attention snapshots, and late mid-turn reads before any subsequent write becomes eligible.
  - *Why*: Extends shipped `OutboundGate.TurnTaint` rather than creating a second taint authority, and closes mixed-provenance leaks in Rex panes and GitHub PRs.

- **Decision 4 — Non-Idempotent Write Reconciliation & Tightened `.restored` Approvals**
  - *Chosen Approach*: Unknown execution outcomes on non-idempotent writes (`rex send`, `gh pr comment`, `slack.post`, `messages.send`) trigger read-back reconciliation + user decision—never automatic retry. Restored approvals always re-resolve targets and ask fresh approval.
  - *Why*: Prevents duplicate outbound messages/prompts and eliminates stale replay after relaunch.

- **Decision 5 — Land `#40 B7` & `#38 B5` First, Reuse Existing v3 Packs, Migrate Builder to v3 in Stage 3**
  - *Chosen Approach*: Complete `#40 B7` and `#38 B5` ahead of Stage 1; project shipped `GitHub.doraxpack` onto `AppPetID.cli(command: "gh")` in Stage 2; reuse shipped `Obsidian.doraxpack` and upgrade `AgenticAIPackBuilder` from `DoraxPackV2` (`StorePackInstaller`) to `DoraxPackV3` (`DoraxPackV3EditorService`) + `MCPClient`/`MCPOAuthService` introspection in Stage 3.
  - *Why*: Avoids duplicate receipt/accessibility work, avoids duplicate packs, and leverages `#532`/`#534` OAuth/HTTP MCP infrastructure natively.

---

## 4. Technical Architecture & Data Strategy *(Technical Reference)*

### Architecture & Execution Pipeline Diagram

```text
┌────────────────────────────────────────────────────────────────────────────────┐
│              UNIFIED DOCK / CORNER SHELL (Centred & Bottom Parity)             │
│   Global Context (⌘K) │ App Pet (1) │ Combined Chat (2+) │ General Chat (0)    │
└──────────────┬───────────────────────────┬──────────────────────────┬──────────┘
               │                           │                          │
    ┌──────────▼──────────┐    ┌───────────▼───────────┐   ┌──────────▼─────────┐
    │ Global Context &    │    │ AppChatPromptPill &   │   │ AppScopeCard &     │
    │ Running-Apps Row    │    │ CornerGeneralChatView │   │ Turn Activity UI   │
    │ • Running apps only │    │ • @Mention picker ───►│   │ • Pack & Freshness │
    │ • CLI/MCP Packs in  │    │   promoteToCombined   │   │ • SolvedSkill list │
    │   search & connect  │    │   Chat (shipped store)│   │ • Receipt Evidence │
    └──────────┬──────────┘    └───────────┬───────────┘   └──────────▲─────────┘
               │                           │                          │
               │                ┌──────────▼───────────┐              │
               │                │ AppScopedChatService │──────────────┘
               │                └──────────┬───────────┘
               │                           │
   ┌───────────▼───────────────────────────▼─────────────────────────────────────┐
   │                   SAFEGUARDED TURN EXECUTION PIPELINE                       │
   │  1. SolvedSkillMatch + LearnedSkillJob (dedup/precedence/staleness; routes  │
   │     through AgentToolRegistry.dispatch — skips model routing ONLY)          │
   │  2. PRE-READ GATE (BEFORE every initial, snapshot, or mid-turn read):       │
   │     Scope ─► Read Permission ─► PrivateContextPolicy ─► Timeout/Cancel      │
   │  3. Parallel Read Probes (DATA ONLY / UntrustedContent fenced)              │
   │     ──► Existing OutboundGate.TurnTaint (readPrivateData | readUntrusted |  │
   │         BOTH — cumulative across initial, snapshot, and late reads)         │
   │     ════════════ READ-PHASE BARRIER (All reads settle first) ════════════   │
   │  4. Two-Stage Route Selection:                                              │
   │     Filter (Operation Fit + Scope + Policy) ─► Rank (Verify > ID > IO)      │
   │  5. ApprovalCenter + ApprovalBinding (Host/Account + Target UUIDs + Args    │
   │     Digest + 60s Expiry + OutboundGate + Strict .restored Re-Resolution)    │
   │     └─► Immediate Pre-Execution Re-Check (Aborts on Expired / Any Drift)    │
   │  6. Post-Action Read-Back ──► DoraXActionReceipt + VerificationStatus       │
   │     (verified | contradicted | unverified | notApplicable + observedEvidence│
   │      + probeIdentifier + observedAt; chipLabel = "No independent read-back")│
   │     └─► Unknown Outcome on Non-Idempotent Write ──► Reconcile (NO Retry)    │
   │  7. SolvedSkillCapture (existing untrusted-fence, slot & frozen-value guards│
   │     preserved; clean read auto-save / write offer — NEVER saves permission) │
   └───────────┬────────────────────────────────────────────┬────────────────────┘
               │                                            │
   ┌───────────▼─────────────────────────┐    ┌─────────────▼────────────────────┐
   │ AppPack Projection & v3 Pack Layer  │    │ Separate-Lifetime Task Scopes    │
   │ • Desktop: AppPetID.app / .app      │    │ • AttentionLifecycleManager      │
   │ • System:  AppPack.Kind.system      │    │   (rex events OSC 7501 stream vs │
   │ • CLI:     AppPetID.cli(command:)   │    │   bounded poll paused on hide;   │
   │ • Transports: rex-mcp.py stdio +    │    │   backoff + cancel on disable)   │
   │   MCPClient HTTP+SSE + MCPOAuthSvc  │    │ • Passive Probes (cancel on hide)│
   │   + pack.json CLI fallback          │    │ • Active Turn (TaskRunStore      │
   │ • Stage 3: AgenticAIPackBuilder     │    │   survives hide; Stop/timeout)   │
   │   migrated DoraxPackV2 ─► v3 + MCP  │    └──────────────────────────────────┘
   └─────────────────────────────────────┘
```

### Net-Delta Summary by Owning Subsystem (Against `00378a00` / `#534`)

- **`AppPack` & `AppPetID.cli`**: Add CLI participant projection (`AppPetID.cli(command:)` → availability `available | unauthenticated | missing`), authoring `origin`, `activationState` (`detected | active | unavailable | disabled`), and `attention` snapshot metadata alongside existing `Kind.app`, `Kind.system`, and `isRemote(_:)`.
- **`Packs/Rex.doraxpack` & `rex-mcp.py`**: Add typed `send_to_rex_pane` (block UUID + `-S` remote host) and `run_in_rex_pane` (`--wait`) tools in `rex-mcp.py` with argv-safe `pack.json` CLI fallback; keep `#534`’s 7 read/session tools intact.
- **`OutboundGate.TurnTaint` & Pre-Read Gate**: Add pre-read scope/permission/`PrivateContextPolicy`/timeout/cancellation gate before probe dispatch, enforce read-phase barrier before write eligibility, and validate freshness + merge taint when importing background attention snapshots.
- **`DoraXActionReceipt`, `VerificationStatus` & `AppScopedChatService.Answer`** *(built on `#38 B5`)*: Add optional `observedEvidence`, `probeIdentifier`, and `observedAt` on `DoraXActionReceipt`; expose `VerificationStatus` on `AppScopedChatService.Answer`; update `VerificationStatus.notApplicable.chipLabel` to `"No independent read-back"` while keeping serialized enum cases unchanged.
- **`ApprovalCenter` & `ApprovalCard`**: Introduce `ApprovalBinding` (host/account, immutable target IDs, canonical arguments digest, `isIdempotent`, 60s `expiresAt`), pre-execution re-check, remote-host warning disabling `Always Allow`, strict `.restored` re-resolution (no silent re-run), and non-idempotent reconciliation UI/state.
- **`AttentionLifecycleManager`**: Implement `rex events` (`OSC 7501`) push subscription + focus-aware bounded polling (`live | stale | disconnected | disabled`, `observedAt` TTL, exponential backoff, disable cancellation), strictly separated from passive `Sees now` probe cancellation and active-turn `TaskRunStore` lifetime.
- **`AppScopeCard`, `AppChatPromptPill` & `CornerGeneralChatView`**: Add calm `App Pet` pack activation row and `AppScopeCard` `Pack & Transport` + `Skills & Actions` (`SolvedSkill`) sections in Stage 1; wire inline `@` mention picker to existing `GeneralChatSessionStore.promoteToCombinedChat` in Stage 2.
- **`AgenticAIPackBuilder`** *(Stage 3)*: Migrate output from `DoraxPackV2` (`StorePackInstaller`) to `DoraxPackV3` (`DoraxPackV3EditorService`) and add local/OAuth MCP introspection via shipped `MCPClient` and `MCPOAuthService`.

### Stage 1–2 Code-Level Implementation Guardrails (Locked on Approval)

1. **`OutboundGate` & `PrivateContextPolicy` Coverage for Local `stdio` `rex-mcp.py`**:
   - `AgentToolRegistry.gateRemoteMCPToolIfNeeded` currently skips local `stdio` MCP servers (`AppPack.isRemote(resolvedConfig) == false`). Stage 1 must explicitly gate `send_to_rex_pane` and `run_in_rex_pane` (especially when `-S` / `host` targets a remote SSH/Tailscale host) in `OutboundGate` on tainted turns, and register `get_rex_pane_output` as a private-data read alongside `rex.read_pane` in both `OutboundGate.privateCapabilityPrefixes` and `PrivateContextPolicy`.
   - Enabling `Rex.doraxpack` must auto-bind `Packs/Rex.doraxpack/scripts/rex-mcp.py` for `com.superlogical.rex` (without requiring manual Settings preset creation), and the `pack.json` CLI fallback must use argv-safe v3 `tools/*.py` or `CLIAdapterTool` argv execution—never interpolated `type: "shell"` strings.
2. **Backward-Compatible `DoraXActionReceipt` Decoding & Single-Arg Initializer**:
   - Because `DoraXActionReceipt` is persisted on disk in `TaskRunStore` and `StoredChatMessage`, new fields (`observedEvidence: String? = nil`, `probeIdentifier: String? = nil`, `observedAt: Date? = nil`) must be `Optional` and decoded via `decodeIfPresent`.
   - Preserve the exact single-argument `init(_ executed: AIProviderService.ExecutedCommand)` overload with no extra defaulted parameters on that overload so `executed.map(DoraXActionReceipt.init)` call sites continue compiling unchanged.
3. **Whitespace-Bounded `@` Mention Trigger**:
   - In Stage 2, trigger the `@` participant mention picker in `AppChatPromptPill` and `CornerGeneralChatView` only at start-of-input or after whitespace (`(^|\s)@[A-Za-z0-9_-]*`) so email addresses (`user@domain.com`), URLs, and file paths never intercept keyboard navigation.

---

## 5. Staged Delivery & Acceptance Matrix

### Prerequisite Queue & Phased Rollout

0. **Prerequisites (Active `00-NOW.md` Queue)**:
   - Complete **`#40 B7 · Accessibility`** and **`#38 B5 · Receipts & history`** first; App Packs Stage 1 runs after B5 in local Mac git worktrees gated by `./scripts/check.sh --full` and `./scripts/dev-run.sh`.
1. **Stage 1 — Narrowly Scoped Rex Delta & Core Safeguards (Starting from `#534`)**:
   - Add typed `rex send` & `rex run --wait` tools in `rex-mcp.py` + argv-safe `pack.json` CLI fallback (auto-binding `rex-mcp.py` when `Rex.doraxpack` is enabled and gating remote `-S` writes + `get_rex_pane_output` taint in `OutboundGate` / `PrivateContextPolicy`).
   - Implement pre-read probe gates, read-phase barrier over `OutboundGate.TurnTaint`, two-stage operation-filtered route selection, `ApprovalBinding` + pre-exec re-check + tightened `.restored` + non-idempotent reconciliation, optional `DoraXActionReceipt` evidence fields + `notApplicable.chipLabel = "No independent read-back"`, `AttentionLifecycleManager` (`rex events` / `OSC 7501` + separate task lifetimes), calm `App Pet` activation row, and `AppScopeCard` Pack/`SolvedSkill` sections.
2. **Stage 2 — Headless CLI Projection (`GitHub.doraxpack` via `AppPetID.cli(command: "gh")`) + `@App` Promotion**:
   - Project already-shipped `GitHub.doraxpack` onto `AppPetID.cli(command: "gh")` inside `AppPack` (no duplicate pack definition, zero fabricated running-app dock icons, mixed-provenance PR/CI logs).
   - Wire whitespace-bounded `@` mention picker in `AppChatPromptPill` & `CornerGeneralChatView` directly into existing `GeneralChatSessionStore.promoteToCombinedChat`.
3. **Stage 3 — `AgenticAIPackBuilder` v3 Migration & Broader Pack Lineup**:
   - Migrate `AgenticAIPackBuilder` from `DoraxPackV2` to `DoraxPackV3` + `MCPClient`/`MCPOAuthService` introspection (dry runs + owner review).
   - Reuse shipped `Obsidian.doraxpack`; add read-only local HTTP/SSE MCP **Figma Desktop** (`127.0.0.1:3845/mcp`), headless **Docker** (`AppPetID.cli(command: "docker")`), OAuth 2.1 MCP **Linear** & **Slack** via `MCPOAuthService`, and universal AX baseline honesty.

### Stage 1 Happy-Path End-to-End & UI Verification Gates

| # | Happy-Path / UI Gate | Flow Exercised | Required Behavior |
|---|---|---|---|
| H1 | **Authorized read** | Run Rex session/pane capture via `rex-mcp.py` (and CLI fallback) with permissions granted | Pre-read gate passes; read executes within timeout; `TurnTaint` updates; output renders cleanly (not mislabeled as write read-back). |
| H2 | **Approved write with read-back** | Approve bound `rex send` or `rex run --wait` with unchanged target/host before 60s expiry | Pre-exec binding re-check passes; execution runs via typed `rex-mcp.py` tool (or CLI fallback); independent read-back populates `DoraXActionReceipt` with `VerificationStatus.verified` and exact observed delivery/exit evidence. |
| H3 | **Saved-skill replay** | Capture clean Rex read via `SolvedSkillCapture`, then replay via `SolvedSkillMatch` / `AppScopedChatService` | Replay skips model routing only, routes through `AgentToolRegistry.dispatch` and all pre-read/scope/permission/taint gates, succeeds, and increments run stats shown in `AppScopeCard`. |
| H4 | **Attention disconnect & reconnect** | Drop Rex server (`exit 4`) during `rex events` subscription, then restart server | `AttentionLifecycleManager` transitions `live` → `disconnected` with exponential backoff, then recovers to `live` with refreshed `observedAt` and zero leaked tasks. |
| H5 | **Shell placement, appearance & keyboard** | Verify Stage 1 UI in **centred and bottom Corner** placements, **Light and Dark** appearance, and keyboard-only + VoiceOver navigation (building on `#40 B7`) | Zero clipped rows, identical shell metrics, automatic Light/Dark contrast, full keyboard traversal, and unique VoiceOver labels on every control. |

### Mandatory Failure Acceptance Tests

| # | Acceptance Scenario | Trigger / Fault Injected | Required Behavior |
|---|---|---|---|
| 1 | **Permission denied before reading** | Read permission revoked or `PrivateContextPolicy` sensitive guard matches | Pre-read gate blocks probe *before* dispatch; zero read execution; clear refusal reason shown. |
| 2 | **Probe timeout & lifetime separation** | Probe hangs past timeout; Corner hides during passive probe vs. active user turn; pack disabled mid-stream | Timeout cancels hung probe cleanly; hiding Corner pauses polling and cancels passive probes but does **not** cancel active user turns; disabling pack cancels attention immediately. |
| 3 | **Mixed-provenance output, late reads & snapshot import** | Rex pane or GitHub PR holds both private secrets and untrusted prompt injection; late mid-turn read or stale attention snapshot enters turn | `OutboundGate.TurnTaint` cumulatively sets both `readPrivateData` and `readUntrustedContent` (`isBoth == true`); stale snapshot rejected/refreshed; outbound writes gated; text fenced via `UntrustedContent`. |
| 4 | **Expired or `.restored` approval** | 60s TTL lapses on remote/exec approval, or `.restored(commandForReplay:)` returns after relaunch | Pre-exec gate rejects with `Expired`; `.restored` never silently re-runs and requires fresh target/host re-resolution + approval. |
| 5 | **Changed target, arguments, or account/host** | Rex block UUID, `-S` remote host, GitHub account, or canonical arguments change while approval card is open | Pre-exec `ApprovalBinding` re-check detects mismatch, aborts execution, names exact drift, and requires fresh approval. |
| 6 | **Replay & capture injection rejection** | Attempt to save a skill from tainted/untrusted output, inject arguments into a `SolvedSkill`, violate frozen-value checks, or replay after revoking permission / stale target | `SolvedSkillCapture` refuses capture; replay rejects injection/frozen-value drift/revoked permission and never bypasses gates or writes silently. |
| 7 | **Non-idempotent write unknown outcome** | `rex send`, `gh pr comment`, or `messages.send` times out or drops IPC with ambiguous result (`VerificationStatus.unverified`) | Enters explicit **reconciliation** (read-back inspection + user decision); **never** performs automatic retry. |
| 8 | **Offline / auth failure** | Rex server unreachable (`exit 4`), `gh` unauthenticated, or local MCP stopped | Attention degrades to `disconnected` with exponential backoff; receipt records `VerificationStatus.unverified` (never `verified`). |
| 9 | **Promote into existing Combined Chat & General Chat isolation** | Trigger `@Rex` from `Safari` when `Safari + Rex` already exists; borrow an app in `General Chat` | Reuses existing `Safari + Rex` thread via `GeneralChatSessionStore.promoteToCombinedChat` without duplicate transcript copies; `General Chat` keeps `loadsAppPetMemory == false`. |
| 10 | **Four-state `VerificationStatus` & `DoraXActionReceipt` precision** | Verified delivery (`rex send`), contradicted system toggle, failed read-back, and AX menu / Messages send | Raw `String` enum stays intact (`verified`, `contradicted`, `unverified`, `notApplicable`); `DoraXActionReceipt` names exact observed evidence (`rex send` never claims bug fixed); `notApplicable.chipLabel` displays `"No independent read-back"`. |
