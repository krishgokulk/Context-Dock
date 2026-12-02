# MCP Settings Page + Extension Onboarding — Design
*B2 / issue #35 · 2026-12-02*

## Intent & why

A new user who wants to add an MCP server or install their first extension has no guided path today:

- **MCP is 3 levels deep** — Settings → Extensions → Apps → pick any app → Resources → add. No global view, no connection status, no tool count. Rex community MCP (HTTP + OAuth) is structurally unsupported.
- **Extensions page opens empty** — a blank "Installed" list and a vague "+ Create Pack" button. No "here's how to start" moment.

This delivers a first-class **MCP Servers settings page** and a **new-user onboarding card** on the Extensions page, without rebuilding the whole Extensions hub (approach C, deferred).

## Goals

- MCP servers get a dedicated sidebar page: list, live status (tool count / error), add/edit/remove.
- Rex community MCP works out of the box: HTTP+SSE transport preset, OAuth token field.
- New user opening Extensions for the first time sees a "Get started" card with 3 quick paths.
- All existing stdio MCP configs continue to work unchanged.

## Non-goals

- Not the full Extensions hub rebuild (approach C).
- No per-turn MCP tool approval UI (separate issue).
- No change to AI routing for MCP tools.
- No full MCP handshake / tool-list at connection test time (path/URL validation only for now).

## Anti-goals

- MCP must not feel like a power-user-only feature.
- Onboarding card must not nag users who already have packs installed.

## Constraints

- `MCPServerConfig` is `Codable` stored as JSON — transport enum must default to `stdio` on decode (backward compat).
- Bearer tokens must **not** go in JSON — stored in Keychain keyed by server UUID.
- Rex community MCP OAuth requires opening a browser URL; we can't do that inside a sandboxed sheet — open it in Safari, user pastes token back.
- Settings sidebar "Extensions" section today has 2 rows: Apps + Store / Packs. MCP goes in as a third row.
- `SettingsDetailView` already switches on `SettingsPage` — adding `.mcpServers` means adding a case there.

## Approach chosen: A (dedicated page)

Three options considered:

| | Pros | Cons |
|---|---|---|
| **B — fix-in-place** | smallest diff | MCP still buried, discoverability unsolved |
| **A — dedicated page** ✓ | first-class surface, clear new-user path, one PR | adds a sidebar row + 2 new files |
| **C — full hub rebuild** | architecturally cleanest | too many files for one PR, deferred |

## What gets built

### 1 · `MCPServerConfig` transport extension (`MCPServerManager.swift`)

```swift
enum MCPTransport: String, Codable {
    case stdio      // existing; default on decode
    case httpSSE    // new: HTTP + Server-Sent Events
}

struct MCPServerConfig: Identifiable, Codable, Hashable {
    // existing fields unchanged …
    var transportKind: MCPTransport = .stdio   // replaces the loose `transport: String`
    // stdio only:
    // command + args stay as-is
    // httpSSE only:
    var url: String = ""
    // bearer token NOT stored here — Keychain, keyed by id.uuidString
    var hasCustomToken: Bool = false
}
```

`MCPServerManager` gains:
- `func bearerToken(for id: UUID) -> String?` — reads Keychain
- `func setBearerToken(_ token: String?, for id: UUID)` — writes/deletes Keychain
- `func validateServer(_ config: MCPServerConfig) async throws` — for stdio: `which <command>` existence check; for HTTP: HEAD request to URL with 5 s timeout

The `transport: String` field on existing JSON rows maps to `transportKind` via a custom `init(from:)` that falls back to `.stdio`.

### 2 · `MCPServersSettingsPage` (new file)

`UI/Settings/MCPServersSettingsPage.swift`

```
┌─ MCP Servers ──────────────────────────────── [+ Add Server] ┐
│                                                               │
│  ● superlogical     HTTP · 12 tools          [enabled] [•••] │
│  ● safari-mcp       stdio · connected · 4 tools      ○ [•••] │
│  ⚠ my-server        stdio · command not found        ○ [•••] │
│                                                               │
│  Empty state (no servers yet):                                │
│  ┌─────────────────────────────────────────────────────────┐ │
│  │  No MCP servers yet.                                    │ │
│  │  MCP servers extend Dora with live data, tools, and     │ │
│  │  search from any service that supports the protocol.    │ │
│  │  [+ Add Rex Community MCP]  [+ Add Custom Server]       │ │
│  └─────────────────────────────────────────────────────────┘ │
└───────────────────────────────────────────────────────────────┘
```

Each server row shows:
- Colored status dot: green (connected, N tools), yellow (connecting/untested), red (error)
- Transport badge: `stdio` or `HTTP`
- `•••` menu: Edit, Validate, Link to Apps…, Remove

"Link to Apps" opens an inline picker over the existing `mcpManager.servers(forBundleId:)` list — multi-select which app adapters this server is available to. Currently the only way to link is in each app's Resources tab; this brings it here.

### 3 · `MCPServerAddEditSheet` (new file)

`UI/Settings/MCPServerAddEditSheet.swift`

Two modes: **stdio** (default) and **HTTP + SSE** (tab switcher at top).

Stdio fields: name, command (with inline PATH check), args (space-separated)  
HTTP fields: name, URL, Bearer token (SecureField + "Get token…" button)

**Rex community MCP preset** — a "Presets" button in the add sheet:
```
  ○ Rex Community MCP
    HTTP · superlogical.com/rex/api/mcp
    [Get OAuth token →]   opens browser, then:
    "Paste your token below:"  [SecureField]
```

Naming note shown inline: "Name this server `superlogical`, not `rex`, to avoid conflicts with Rex skills."

**"Validate"** button: for stdio runs `which <command>` and reports "found at /usr/local/bin/…" or "not on PATH"; for HTTP does a HEAD ping and reports HTTP status. No full handshake.

### 4 · `SettingsPage` + sidebar (`SettingsModels.swift`, `SettingsSidebarSection.all`)

Add `.mcpServers` to the `SettingsPage` enum:
```swift
case mcpServers    // between .plugins and system section
```

Properties:
- `title`: `"MCP Servers"`
- `icon`: `"server.rack"`
- `color`: `.orange`
- `description`: `"External MCP servers linked to apps or Global Context."`

Sidebar: add to the Extensions section as a third row (below Store / Packs):
```swift
SettingsSidebarRow(SettingsPage.mcpServers.title, page: .mcpServers)
```

`SettingsDetailView`: add `case .mcpServers: MCPServersSettingsPage()`.

### 5 · New-user onboarding card in `PluginsSettingsPage.swift`

Shown only when both `registry.plugins.isEmpty` and `v3Registry.packs.isEmpty` (not installed a single pack yet). Injected above `storeCatalogSection`.

```
┌─ Get started with extensions ───────────────────────────────┐
│                                                              │
│  [🔌 Add an MCP Server]  [📦 Browse Store Packs]  [✨ Build] │
│                                                              │
│  MCP servers give Dora live access to any service.          │
│  Store packs add one-tap capabilities for popular apps.     │
│  Build lets you describe what you want and AI drafts it.    │
└──────────────────────────────────────────────────────────────┘
```

Each button navigates directly: MCP → `.mcpServers`, Browse → scrolls to `storeCatalogSection`, Build → `GeneralChatWindowController.shared.showCreator()`.

Card disappears the moment any pack is installed (binding to `registry.plugins + v3Registry.packs`).

## Files changed

| File | Change |
|---|---|
| `Services/MCPServerManager.swift` | `MCPTransport` enum, `url`/`hasCustomToken` on config, Keychain methods, `validateServer` |
| `UI/Settings/MCPServersSettingsPage.swift` | **new** — full page |
| `UI/Settings/MCPServerAddEditSheet.swift` | **new** — add/edit sheet with presets |
| `UI/Settings/SettingsModels.swift` | `.mcpServers` case, icon, color, description, sidebar row |
| `UI/Settings/SettingsDetailView.swift` | `case .mcpServers:` wire |
| `UI/Settings/PluginsSettingsPage.swift` | empty-state onboarding card |

## Builder's calls

- **Transport migration**: `init(from:)` on `MCPServerConfig` reads old `transport: String` → maps to `transportKind`. Existing entries read cleanly.
- **"Validate" = path/URL check only**, not full MCP handshake. Status dot is yellow ("untested") until the user taps Validate, then green/red. Live reconnection is out of scope.
- **Rex OAuth token paste** is manual (SecureField). We open the docs URL in Safari and let the user copy their token. No callback URL scheme.
- **Bearer token Keychain key**: `"mcp-token-\(server.id.uuidString)"` in the app's Keychain group.
- `SettingsSidebarSection.all` is a `static let` — the new row just appends to the Extensions rows array.
