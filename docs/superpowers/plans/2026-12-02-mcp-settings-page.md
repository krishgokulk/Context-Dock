# MCP Settings Page + Extension Onboarding Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a first-class MCP Servers settings page (with live status, HTTP+SSE transport, and Rex community MCP preset) plus a new-user onboarding card on the Extensions page.

**Architecture:** `MCPServerManager` gains a typed `MCPTransport` enum and Keychain-backed bearer token storage, keeping all existing JSON-persisted stdio configs valid via a custom `init(from:)` migration. Two new SwiftUI views (`MCPServersSettingsPage` + `MCPServerAddEditSheet`) are wired into the existing Settings navigation via a new `.mcpServers` `SettingsPage` case. `PluginsSettingsPage` gains a conditional onboarding card shown only when no packs are installed.

**Tech Stack:** Swift 5, SwiftUI, AppKit, Security.framework (Keychain), swift-testing

**Spec:** `docs/superpowers/specs/2026-12-02-mcp-settings-page-design.md`

## Global Constraints

- `MCPTransport` default on JSON decode: `.stdio` — no existing config must break
- Bearer tokens stored in Keychain, never in `MCPServerConfig`'s JSON on disk
- Keychain key format: `"mcp-token-\(id.uuidString)"`, service `"Context-Dock.mcp-token"`
- `validateServer` for stdio: `which <command>` only, 3 s timeout; for HTTP: HEAD request, 5 s timeout
- Rex preset: name = `"superlogical"`, URL = `"https://superlogical.com/rex/api/mcp"`, docs URL = `"https://www.superlogical.com/rex/docs/beta/community-mcp"`
- Onboarding card shown only when `registry.plugins.isEmpty && v3Registry.packs.isEmpty`
- `SettingsSidebarSection` id for the Extensions section: `"extensions"`
- Tests: swift-testing format (`import Testing`, `@Test`, `#expect`)
- Build gate after every task: `./scripts/check.sh`

## Review Focus

1. **Legacy JSON migration** — old `mcp_servers.json` entries have `"transport": "stdio"` as a string, not `"transportKind"`. `init(from:)` must map this to `.transportKind = .stdio`; a decode that ignores the field or throws breaks all saved servers. → Task 1 migration decode test.
2. **HTTP server with empty URL** — `validateServer` must reject an `httpSSE` config whose `url` is `""` before the user can save it; otherwise an unkeyable server enters the list. → Task 1 HTTP validation test.
3. **Keychain token survives restart** — a bearer token written in one app launch must be readable via a fresh `MCPServerManager` init; in-memory caching alone is not enough. → Task 1 Keychain roundtrip test.
4. **Onboarding card disappears immediately** when the first pack is installed — requires a reactive binding (`@ObservedObject` on both registries), not a one-time check at view init. → Task 5 binding verified in the build step.
5. **Link to Apps saves correctly** — the "Link to Apps" sheet must call `MCPServerManager.add(_:linkedTo:)`, not a silent no-op or a duplicate-creating re-add. Builder note in Task 4 step 5 names the exact method.

---

### Task 1: MCPServerConfig transport + Keychain + validateServer

**Files:**
- Modify: `Context-Dock/Services/MCPServerManager.swift`
- Create: `Context-DockTests/MCPServerConfigTests.swift`

**Interfaces:**
- Produces:
  - `enum MCPTransport: String, Codable { case stdio, httpSSE }`
  - `MCPServerConfig.transportKind: MCPTransport = .stdio`
  - `MCPServerConfig.url: String = ""`
  - `MCPServerConfig.hasCustomToken: Bool = false`
  - `MCPServerConfig.isEnabled: Bool = true`
  - `MCPServerManager.bearerToken(for id: UUID) -> String?`
  - `MCPServerManager.setBearerToken(_ token: String?, for id: UUID)`
  - `enum MCPValidationResult { case valid(detail: String), invalid(reason: String) }`
  - `MCPServerManager.validateServer(_ config: MCPServerConfig) async -> MCPValidationResult`
  - `MCPServerManager.remove(serverID: UUID)`
  - `MCPServerManager.setEnabled(_ enabled: Bool, serverID: UUID)`

- [ ] **Step 1: Write migration decode tests**

```swift
import Testing
@testable import Context_Dock

@Test func decodesLegacyTransportStringAsStdio() throws {
    let json = """
    [{"id":"11111111-1111-1111-1111-111111111111","name":"test",
      "command":"npx","args":[],"transport":"stdio","bundleIds":[]}]
    """.data(using: .utf8)!
    let configs = try JSONDecoder().decode([MCPServerConfig].self, from: json)
    #expect(configs[0].transportKind == .stdio)
    #expect(configs[0].url == "")
    #expect(configs[0].hasCustomToken == false)
}

@Test func decodesHttpSseTransportKind() throws {
    let json = """
    [{"id":"22222222-2222-2222-2222-222222222222","name":"rex",
      "command":"","args":[],"transportKind":"httpSSE",
      "url":"https://example.com/mcp","hasCustomToken":true,"bundleIds":[]}]
    """.data(using: .utf8)!
    let configs = try JSONDecoder().decode([MCPServerConfig].self, from: json)
    #expect(configs[0].transportKind == .httpSSE)
    #expect(configs[0].url == "https://example.com/mcp")
    #expect(configs[0].hasCustomToken == true)
}
```

- [ ] **Step 2: Run — confirm FAIL (types don't exist yet)**

```bash
./scripts/check.sh
```

- [ ] **Step 3: Add `MCPTransport` enum and update `MCPServerConfig`**

Add before the struct:
```swift
enum MCPTransport: String, Codable { case stdio, httpSSE }
```

Add to `MCPServerConfig`: `var transportKind: MCPTransport = .stdio`, `var url: String = ""`, `var hasCustomToken: Bool = false`, `var isEnabled: Bool = true`.

Write a custom `init(from decoder: Decoder)` that first attempts to decode `"transportKind"`; if absent or if `"transport"` is the only key present (legacy), sets `transportKind = .stdio`. All other fields use standard decoding with defaults.

Rename the existing `var transport: String` computed property (used for display) to `var transportDisplay: String` — search for all callers and update them.

- [ ] **Step 4: Run decode tests — confirm PASS**

```bash
./scripts/check.sh
```

- [ ] **Step 5: Write Keychain roundtrip test**

```swift
@MainActor
@Test func keychainRoundTrip() {
    let mgr = MCPServerManager.shared
    let id = UUID()
    mgr.setBearerToken("tok-abc123", for: id)
    #expect(mgr.bearerToken(for: id) == "tok-abc123")
    mgr.setBearerToken(nil, for: id)
    #expect(mgr.bearerToken(for: id) == nil)
}
```

- [ ] **Step 6: Implement `bearerToken(for:)` and `setBearerToken(_:for:)`**

Use `Security.framework`: `SecItemAdd` / `SecItemUpdate` / `SecItemCopyMatching` / `SecItemDelete`. Query dict: `kSecClass: kSecClassGenericPassword`, `kSecAttrService: "Context-Dock.mcp-token"`, `kSecAttrAccount: id.uuidString`. `setBearerToken(nil, for:)` deletes the item; writing an existing item calls `SecItemUpdate`.

- [ ] **Step 7: Run Keychain test — confirm PASS**

```bash
./scripts/check.sh
```

- [ ] **Step 8: Write validateServer tests**

```swift
@MainActor
@Test func validateStdioRejectsEmptyCommand() async {
    let config = MCPServerConfig(name: "x", command: "")
    let r = await MCPServerManager.shared.validateServer(config)
    guard case .invalid = r else { Issue.record("expected .invalid"); return }
}

@MainActor
@Test func validateHttpRejectsEmptyURL() async {
    var config = MCPServerConfig(name: "x", command: "")
    config.transportKind = .httpSSE
    let r = await MCPServerManager.shared.validateServer(config)
    guard case .invalid = r else { Issue.record("expected .invalid"); return }
}

@MainActor
@Test func validateHttpRejectsMalformedURL() async {
    var config = MCPServerConfig(name: "x", command: "")
    config.transportKind = .httpSSE
    config.url = "not-a-url"
    let r = await MCPServerManager.shared.validateServer(config)
    guard case .invalid = r else { Issue.record("expected .invalid"); return }
}
```

- [ ] **Step 9: Implement `validateServer`, `remove`, `setEnabled`**

`validateServer`:
- `.stdio`: empty command → `.invalid("Command is required")`. Run `Process("/usr/bin/which", args: [command])`, capture stdout, 3 s timeout. If exit 0 → `.valid("Found at \(path.trimmingCharacters(in: .whitespacesAndNewlines))")`, else → `.invalid("'\(command)' not found on PATH")`.
- `.httpSSE`: empty or nil `URL(string: url)` → `.invalid("Invalid URL")`. `URLSession.shared` dataTask HEAD, 5 s timeout. 2xx → `.valid("Reachable (HTTP \(code))")`, else → `.invalid("HTTP \(code)")`. URLError → `.invalid(error.localizedDescription)`.

`remove(serverID:)`: `servers.removeAll { $0.id == serverID }; save()`.  
`setEnabled(_:serverID:)`: mutate `servers[idx].isEnabled = enabled; save()`.

- [ ] **Step 10: Run all Task 1 tests — confirm PASS**

```bash
./scripts/check.sh
```

- [ ] **Step 11: Commit**

```bash
git add Context-Dock/Services/MCPServerManager.swift Context-DockTests/MCPServerConfigTests.swift
git commit -m "feat(mcp): typed transport, HTTP+SSE config, Keychain tokens, validateServer, remove, setEnabled"
```

---

### Task 2: `SettingsPage.mcpServers` + sidebar + detail stub

**Files:**
- Modify: `Context-Dock/UI/Settings/SettingsModels.swift`
- Modify: `Context-Dock/UI/Settings/SettingsDetailView.swift`

**Interfaces:**
- Produces:
  - `SettingsPage.mcpServers` with `.title = "MCP Servers"`, `.icon = "server.rack"`, `.color = .orange`
  - Third row in `SettingsSidebarSection.all` Extensions section
  - `SettingsDetailView` routes `.mcpServers` → placeholder `Text("MCP Servers")` (replaced in Task 4)

- [ ] **Step 1: Add `.mcpServers` to `SettingsPage` in `SettingsModels.swift`**

Insert `case mcpServers` after `case plugins`. Add matching lines to `title`, `description`, `icon`, `color` switch exhaustions.

- [ ] **Step 2: Add sidebar row to Extensions section**

In `SettingsSidebarSection.all`, inside the `id: "extensions"` section `rows` array, append:
```swift
SettingsSidebarRow(SettingsPage.mcpServers.title, page: .mcpServers)
```

- [ ] **Step 3: Add placeholder case to `SettingsDetailView`**

Find the switch on `SettingsPage` and add:
```swift
case .mcpServers:
    Text("MCP Servers — implemented in Task 4")
```

- [ ] **Step 4: Build — confirm no errors, sidebar shows "MCP Servers" row**

```bash
./scripts/check.sh
```

- [ ] **Step 5: Commit**

```bash
git add Context-Dock/UI/Settings/SettingsModels.swift Context-Dock/UI/Settings/SettingsDetailView.swift
git commit -m "feat(settings): add MCP Servers sidebar page stub"
```

---

### Task 3: `MCPServerAddEditSheet`

**Files:**
- Create: `Context-Dock/UI/Settings/MCPServerAddEditSheet.swift`

**Interfaces:**
- Consumes: `MCPTransport`, `MCPServerConfig`, `MCPServerManager.validateServer`, `MCPServerManager.bearerToken(for:)`, `MCPServerManager.setBearerToken(_:for:)` (all from Task 1)
- Produces:
  - `struct MCPServerAddEditSheet: View` with:
    ```swift
    init(editing: MCPServerConfig? = nil,
         onSave: @escaping (MCPServerConfig, String?) -> Void,
         onDismiss: @escaping () -> Void)
    ```
    `onSave` receives the config and an optional bearer token string (caller stores it in Keychain)

- [ ] **Step 1: Create file with `@State` vars and `.onAppear` pre-population**

`@State private var`: `name: String`, `command: String`, `argsText: String`, `url: String`, `token: String`, `transportKind: MCPTransport = .stdio`, `validationResult: MCPValidationResult?`, `isValidating: Bool = false`.

In `.onAppear`, if `editing != nil`: populate from that config; for `token`, call `MCPServerManager.shared.bearerToken(for: editing!.id) ?? ""`.

- [ ] **Step 2: Build transport tab switcher**

```swift
Picker("Transport", selection: $transportKind) {
    Text("stdio").tag(MCPTransport.stdio)
    Text("HTTP + SSE").tag(MCPTransport.httpSSE)
}
.pickerStyle(.segmented)
```

- [ ] **Step 3: Build stdio fields (shown when `transportKind == .stdio`)**

Name `TextField`, Command `TextField` with inline `Image(systemName: "terminal")` tint, Args `TextField("Args (space-separated)", text: $argsText)`.

- [ ] **Step 4: Build HTTP fields + Rex preset button (shown when `transportKind == .httpSSE`)**

Name `TextField`, URL `TextField`, `SecureField("Bearer Token", text: $token)`.

Rex preset `Button("Use Rex Community MCP Preset")`:
- Sets `name = "superlogical"`, `url = "https://superlogical.com/rex/api/mcp"`
- Calls `NSWorkspace.shared.open(URL(string: "https://www.superlogical.com/rex/docs/beta/community-mcp")!)`
- Shows inline note text: `"Name this server \"superlogical\", not \"rex\", to avoid conflicts with Rex skills."`

- [ ] **Step 5: Build Validate button + result display**

Button label: `isValidating ? "Validating…" : "Validate"`. Disabled while `isValidating`. On tap:
```swift
isValidating = true
Task {
    validationResult = await MCPServerManager.shared.validateServer(builtConfig)
    isValidating = false
}
```
Below the button, if `validationResult != nil`: green checkmark for `.valid`, red warning for `.invalid`, each showing `detail`/`reason` text.

- [ ] **Step 6: Build Save + Cancel buttons, name `builtConfig` helper**

`private var builtConfig: MCPServerConfig` constructs the config from `@State` vars. `argsText` splits on whitespace.

Save disabled when `name.trimmingCharacters(in: .whitespaces).isEmpty` or (HTTP mode) `url.trimmingCharacters(in: .whitespaces).isEmpty`. On tap: calls `onSave(builtConfig, token.isEmpty ? nil : token)`.

- [ ] **Step 7: Build — confirm no errors**

```bash
./scripts/check.sh
```

- [ ] **Step 8: Commit**

```bash
git add Context-Dock/UI/Settings/MCPServerAddEditSheet.swift
git commit -m "feat(settings): MCPServerAddEditSheet with stdio/HTTP tabs, Rex preset, inline validate"
```

---

### Task 4: `MCPServersSettingsPage` + wire into detail view

**Files:**
- Create: `Context-Dock/UI/Settings/MCPServersSettingsPage.swift`
- Modify: `Context-Dock/UI/Settings/SettingsDetailView.swift` (replace Task 2 placeholder)

**Interfaces:**
- Consumes: `MCPServerManager.shared`, `MCPServerConfig`, `MCPTransport`, `MCPValidationResult`, `MCPServerAddEditSheet` (all from prior tasks), `AppAdapterManager.shared.adapters`, existing `SettingsPageHeader(page:)` component
- Produces: `struct MCPServersSettingsPage: View`

- [ ] **Step 1: Create file — header bar + empty state**

Header: `SettingsPageHeader(page: .mcpServers)` + `Spacer()` + `Button("+ Add Server")` → sets `@State var showsAddSheet = true`.

Empty state (shown when `mcpManager.servers.isEmpty`):
```
No MCP servers yet.
MCP servers extend Dora with live data, tools, and search.
[+ Add Rex Community MCP]  [+ Add Custom Server]
```
"Add Rex Community MCP" opens the add sheet and sets a flag that pre-selects the HTTP tab and fires the Rex preset path.

- [ ] **Step 2: Implement server list rows**

For each `MCPServerConfig` in `mcpManager.servers`:
- 8pt status dot: `Circle().fill(statusColor(for: config.id))` — yellow if `validationResults[config.id] == nil`, green if `.valid`, red if `.invalid`
- Transport badge capsule: `Text(config.transportKind == .stdio ? "stdio" : "HTTP")` in a small tinted capsule
- Name + URL/command subtitle
- `Toggle("", isOn: Binding(get: { config.isEnabled }, set: { MCPServerManager.shared.setEnabled($0, serverID: config.id) }))` with `.toggleStyle(.switch).controlSize(.mini)`

`@State private var validationResults: [UUID: MCPValidationResult] = [:]`

- [ ] **Step 3: Implement `•••` context menu per row**

```swift
Menu {
    Button("Edit…") { editingConfig = config; showsEditSheet = true }
    Button("Validate") {
        Task {
            let r = await MCPServerManager.shared.validateServer(config)
            validationResults[config.id] = r
        }
    }
    Button("Link to Apps…") { linkingConfig = config; showsLinkSheet = true }
    Divider()
    Button("Remove", role: .destructive) {
        MCPServerManager.shared.remove(serverID: config.id)
    }
} label: { Image(systemName: "ellipsis.circle").foregroundStyle(.secondary) }
.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
```

- [ ] **Step 4: Implement edit sheet**

`.sheet(isPresented: $showsEditSheet)` presents `MCPServerAddEditSheet(editing: editingConfig, onSave: { updated, token in ... }, onDismiss: { showsEditSheet = false })`.

In `onSave`: update the server in `MCPServerManager` — if `editing != nil`, mutate `servers[idx] = updated; save()`; call `MCPServerManager.shared.setBearerToken(token, for: updated.id)` (call with `nil` if `token == nil`).

> **Builder note:** `MCPServerManager` currently has `add` but no `update`; add `func update(_ config: MCPServerConfig)` that finds by `id` and replaces, then calls `save()`.

- [ ] **Step 5: Implement "Link to Apps" sheet**

`.sheet(isPresented: $showsLinkSheet)` presents a simple `List` of `AppAdapterManager.shared.adapters`, each row with a checkmark toggle. "Done" button iterates selected adapters and calls `MCPServerManager.shared.add(linkingConfig!, linkedTo: bundleId)` for each.

> **Builder note:** Use `MCPServerManager.add(_:linkedTo:)` exactly — this method already handles deduplication (merges into existing same-name server). Do not call a different method.

- [ ] **Step 6: Replace Task 2 placeholder in `SettingsDetailView`**

```swift
case .mcpServers:
    MCPServersSettingsPage()
```

- [ ] **Step 7: Build — confirm no errors, page renders**

```bash
./scripts/check.sh
```

- [ ] **Step 8: Commit**

```bash
git add Context-Dock/UI/Settings/MCPServersSettingsPage.swift \
        Context-Dock/UI/Settings/SettingsDetailView.swift \
        Context-Dock/Services/MCPServerManager.swift
git commit -m "feat(settings): MCPServersSettingsPage — server list, status dots, edit/validate/link"
```

---

### Task 5: Extension onboarding card in `PluginsSettingsPage`

**Files:**
- Modify: `Context-Dock/UI/Settings/PluginsSettingsPage.swift`

**Interfaces:**
- Consumes: `PluginRegistry.shared.plugins`, `DoraxPackV3Registry.shared.packs` (already `@ObservedObject` on the page), `NotificationCenter.default.post(name: .openSettingsPage, ...)` with `SettingsRouteResolver.notificationPayload`, `GeneralChatWindowController.shared.showCreator()`
- Produces: `private var showsOnboardingCard: Bool`, `private var onboardingCard: some View` on `PluginsSettingsPage`

- [ ] **Step 1: Add `showsOnboardingCard` computed var**

```swift
private var showsOnboardingCard: Bool {
    registry.plugins.isEmpty && v3Registry.packs.isEmpty
}
```

Both `registry` and `v3Registry` are already `@ObservedObject` on the page — the card will appear/disappear reactively.

- [ ] **Step 2: Build `onboardingCard` view**

Three `Button` tiles in an `HStack(spacing: 12)`, each `frame(maxWidth: .infinity)`:

1. **"Add an MCP Server"** — icon `server.rack`. Action:
```swift
NotificationCenter.default.post(
    name: .openSettingsPage, object: nil,
    userInfo: ["page": SettingsPage.mcpServers.rawValue])
```

2. **"Browse Store Packs"** — icon `bag.fill`. Action: scroll to store section. Add `.id("storeCatalog")` anchor to `storeCatalogSection` in the view, and use a `ScrollViewProxy` via `.scrollViewReader` to call `proxy.scrollTo("storeCatalog", anchor: .top)`.

3. **"Build with AI"** — icon `sparkles`. Action: `GeneralChatWindowController.shared.showCreator()`.

Card container: `RoundedRectangle(cornerRadius: 12).stroke(Color.secondary.opacity(0.2))` border, `Color.secondary.opacity(0.04)` fill, `padding(16)`.

- [ ] **Step 3: Inject card into body**

In the `ScrollView > VStack` body, add before `storeCatalogSection`:
```swift
if showsOnboardingCard { onboardingCard }
```

- [ ] **Step 4: Wrap `ScrollView` in `ScrollViewReader` if not already, to support tile 2 scroll action**

If the `ScrollView` is not already in a `ScrollViewReader`, wrap it. Pass the proxy into the tile 2 button action via a closure or `@State`.

- [ ] **Step 5: Build — confirm no errors, card shows when no packs installed**

```bash
./scripts/check.sh
```

- [ ] **Step 6: Commit**

```bash
git add Context-Dock/UI/Settings/PluginsSettingsPage.swift
git commit -m "feat(settings): new-user onboarding card on Extensions page"
```

---

## Hand-check after all tasks

Run the app from the worktree:

```bash
./scripts/dev-run.sh
```

Checklist:
- [ ] Settings sidebar shows "MCP Servers" under Extensions
- [ ] "MCP Servers" page opens with empty state and two add buttons
- [ ] "+ Add Server" sheet opens; switching transport tab swaps stdio/HTTP fields
- [ ] Rex preset button fills name + URL, opens browser
- [ ] Validate button shows green/red inline result
- [ ] Save adds server to list with yellow status dot
- [ ] After Validate, dot turns green or red
- [ ] Enable toggle disables/enables server in list
- [ ] "Link to Apps" sheet lists installed apps, selecting one links the server
- [ ] Remove deletes the server row
- [ ] Extensions page shows onboarding card when no packs installed; card disappears after installing any pack
