# MCP Settings Page + HTTP/SSE Transport + Extension Onboarding — Design
*B2 / issue #35 · 2026-12-02 (integrated 2026-12-06 against PR #522/#530/#531)*

## Intent & why

Users adding MCP servers or opening Packs for the first time lacked a unified management surface and HTTP/SSE support:

- **Global & multi-app MCP visibility** — Per-app `Connections` manages app-scoped links, while global and multi-app MCP servers need a dedicated `MCP Servers` surface inside `Settings ▸ Apps & Integrations` (`[Apps & Integrations | Packs | MCP Servers]`).
- **HTTP + SSE transport & Keychain tokens** — Remote MCP endpoints (such as Rex Community MCP `https://superlogical.com/rex/api/mcp`) require Streamable HTTP + SSE JSON-RPC 2.0 transport and Keychain-backed bearer tokens rather than plaintext JSON secrets.
- **First-run Packs onboarding** — An empty Packs library benefits from a reactive 3-action onboarding card (`Add an MCP Server`, `Browse Store Packs`, `Build with AI`) that disappears once any pack is installed.

## Delivered components

1. **`MCPServerConfig` & `MCPServerManager` (`Services/MCPServerManager.swift`)**
   - `MCPTransport` (`.stdio`, `.httpSSE`) with backward-compatible `init(from:)` migration from legacy `"transport"` strings (`"stdio"`, `"httpSSE"`, `"http"`, `"sse"`).
   - Keychain bearer-token storage (`Context-Dock.mcp-token`, `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, with isolated in-memory storage under `AppDelegate.isHostingTests`).
   - `validateServer(_:tokenOverride:)` using login-shell `command -v` for `.stdio` and authenticated `HEAD` reachability checks for `.httpSSE`.
   - `servers(forBundleId:includeDisabled:)` filtering disabled servers out of active runtime lookups while keeping them visible for toggling in Settings; `setLinkedApps`, `addGlobal`, `update`, `setEnabled`, `remove`, and `addFromJSON` support for both `stdio` and `url`/`headers` JSON entries.
2. **End-to-end Streamable HTTP + SSE runtime & Harness Gate (`Services/MCPClient.swift`, `Services/MCPRuntime.swift`, `Services/AppPack.swift`, `AI/AgentToolRegistry.swift`)**
   - `MCPClient` speaks JSON-RPC 2.0 over both local `stdio` and HTTP `POST` (`application/json` and `text/event-stream` SSE framing, `Mcp-Session-Id` propagation, and Keychain `Authorization: Bearer` header).
   - `MCPRuntime` skips disabled servers and disconnects active clients immediately when disabled, edited, or removed.
   - `AppPack.isRemote` classifies `.httpSSE` servers as off-Mac, and `AgentToolRegistry` passes remote `run_mcp_tool` calls through `OutboundGate` (`Target(kind: .fetch, ...)`).
3. **Settings UI (`UI/Settings/MCPServersSettingsPage.swift`, `UI/Settings/MCPServerAddEditSheet.swift`, `SettingsModels.swift`, `SettingsDetailView.swift`, `SettingsSearch.swift`, `PluginsSettingsPage.swift`, `AppIntegrationDetailView.swift`, `AutomationSettingsView.swift`)**
   - `MCPServersSettingsPage` mounted as the third segmented destination in `SettingsNavigation` under `Apps & Integrations` (`[.integrations, .plugins, .mcpServers]`), keeping the 8-row Settings sidebar intact and discoverable via Global Context (`settings mcp servers`, `settings sse`, `settings rex`).
   - Per-app `Connections` (`AppConnectionsView` & `AddMCPServerSheet`) upgraded with matching `stdio` / `HTTP + SSE` / `Paste JSON` support and enable toggles.
   - Empty-state onboarding card in `PluginsSettingsPage`.
