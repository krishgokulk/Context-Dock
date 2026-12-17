// MCPRuntime.swift
// Owns the live MCPClient connections and exposes the linked servers' tools to scoped dock
// chat. Builds a tool-description block for the AI prompt and dispatches tool calls the AI
// requests back to the right server.

import Foundation

/// Conservative governance for free-form provider tool loops. Registered/deterministic
/// MCP routes already have approval; provider-authored calls may auto-run only tools whose
/// names are unambiguously read-only. Unknown and mutating tools must use an approved route.
enum MCPToolSafety {
    enum Risk: String, Sendable {
        case read
        case write
        case unknown

        var requiresApproval: Bool { self != .read }
    }

    /// Read, write or unknown, from the tool's name alone (#505, spec §4.3).
    ///
    /// Whole words, not substrings: the name is split on `_`, `-`, spaces and camelCase
    /// ("getIssue" → get, issue).
    /// - **write** when the first word is a change verb, or any word is an unambiguous one
    ///   ("get_or_create_item", "deleted_items_purge").
    /// - **read** only when the first word is a read verb and no word is an unambiguous change
    ///   verb ("get_settings", "list_closed_issues", "get_sync_status").
    /// - **unknown** otherwise ("forget_history", "safari_list_tabs", "autorun_status"),
    ///   which every caller treats as needing approval.
    ///
    /// Past participles after a read verb are filters, not actions ("list_shared_drives"), so
    /// only base and third-person forms count; no inflection is generated.
    nonisolated static func classify(
        name: String,
        readOnlyHint: Bool? = nil,
        destructiveHint: Bool? = nil
    ) -> Risk {
        let words = nameWords(name)
        guard let first = words.first else { return .unknown }
        if isChangeVerb(first) || words.contains(where: isUnambiguousChange) { return .write }
        if destructiveHint == true || readOnlyHint == false { return .write }
        return readVerbs.contains(first) ? .read : .unknown
    }

    /// Verbs that only ever mean a change, wherever they sit in the name.
    nonisolated private static let unambiguousChangeVerbs: Set<String> = [
        "create", "delete", "remove", "update", "edit", "write", "send", "publish", "rename",
        "move", "upload", "execute", "run", "install", "uninstall", "enable", "disable",
        "archive", "insert", "append", "purge", "forget", "kill", "terminate", "submit",
        "approve", "merge", "push", "apply", "revoke", "cancel", "deploy", "restart",
        "shutdown", "replace", "modify", "commit", "reset", "overwrite", "trash",
    ]

    /// Words that are a change only as the leading verb; after a read verb they are nouns or
    /// adjectives ("get_sync_status", "get_empty_folders", "list_set_members").
    nonisolated private static let leadingOnlyChangeVerbs: Set<String> = [
        "add", "set", "post", "put", "patch", "save", "sync", "share", "mark", "toggle",
        "clear", "close", "empty", "drop", "assign", "invite", "reply", "forward", "stop",
    ]

    nonisolated private static let readVerbs: Set<String> = [
        "read", "get", "list", "search", "find", "fetch", "show", "describe", "query",
        "lookup", "count", "view", "browse", "inspect",
    ]

    /// The base form or its third-person form ("creates", "pushes").
    nonisolated private static func matches(_ word: String, in verbs: Set<String>) -> Bool {
        if verbs.contains(word) { return true }
        if word.hasSuffix("es"), verbs.contains(String(word.dropLast(2))) { return true }
        if word.hasSuffix("s"), verbs.contains(String(word.dropLast())) { return true }
        return false
    }

    nonisolated private static func isUnambiguousChange(_ word: String) -> Bool {
        matches(word, in: unambiguousChangeVerbs)
    }

    nonisolated private static func isChangeVerb(_ word: String) -> Bool {
        matches(word, in: unambiguousChangeVerbs) || matches(word, in: leadingOnlyChangeVerbs)
    }

    /// "getIssue_by-ID" → ["get", "issue", "by", "id"]; "getURLDelete" → ["get", "url", "delete"].
    nonisolated static func nameWords(_ name: String) -> [String] {
        let chars = Array(name)
        var spaced = ""
        for i in chars.indices {
            let ch = chars[i]
            if i > 0, ch.isUppercase {
                let prev = chars[i - 1]
                let nextIsLower = (i + 1 < chars.count) && chars[i + 1].isLowercase
                if prev.isLowercase || prev.isNumber || (prev.isUppercase && nextIsLower) {
                    spaced.append(" ")
                }
            }
            spaced.append(ch)
        }
        return spaced.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }

    private nonisolated static let annotationsLock = NSLock()
    private nonisolated(unsafe) static var annotationsCache: [String: (readOnlyHint: Bool?, destructiveHint: Bool?)] = [:]

    nonisolated static func recordAnnotations(for tools: [MCPTool]) {
        annotationsLock.lock()
        defer { annotationsLock.unlock() }
        for tool in tools where tool.readOnlyHint != nil || tool.destructiveHint != nil {
            let existing = annotationsCache[tool.name]
            let mergedReadOnly: Bool? = (existing?.readOnlyHint == false || tool.readOnlyHint == false)
                ? false : (tool.readOnlyHint ?? existing?.readOnlyHint)
            let mergedDestructive: Bool? = (existing?.destructiveHint == true || tool.destructiveHint == true)
                ? true : (tool.destructiveHint ?? existing?.destructiveHint)
            annotationsCache[tool.name] = (mergedReadOnly, mergedDestructive)
        }
    }

    nonisolated static func cachedAnnotations(for name: String) -> (readOnlyHint: Bool?, destructiveHint: Bool?) {
        annotationsLock.lock()
        defer { annotationsLock.unlock() }
        return annotationsCache[name] ?? (nil, nil)
    }

    nonisolated static func isClearlyReadOnly(name: String) -> Bool {
        let hints = cachedAnnotations(for: name)
        return classify(name: name, readOnlyHint: hints.readOnlyHint, destructiveHint: hints.destructiveHint) == .read
    }

    /// What to tell a model that named a tool the server does not have, or one that is not
    /// read-only. The prompt lists a linked server by name only, so the model guesses the tool
    /// ("browser_tabs" for Safari, whose tab reader is `list_tabs`); the refusal used to leave
    /// it with nothing to correct the guess from, and the turn ended without an answer (#357).
    nonisolated static func readToolHint(available: [String]) -> String {
        let reads = available.filter(isClearlyReadOnly).sorted()
        guard !reads.isEmpty else { return "" }
        return " Read tools available: \(reads.joined(separator: ", "))."
    }
}

actor MCPRuntime {
    static let shared = MCPRuntime()

    private var clients: [UUID: MCPClient] = [:]  // keyed by MCPServerConfig.id

    /// Opens the message of a tool call the user turned down. A route that failed with this
    /// was an answer, not a fault, so nothing may quietly try another way (`ChatRouteResolver.fallbackRoute`).
    nonisolated static let userDeclinedPrefix = "The user did not approve"

    private init() {}

    /// Connect (lazily) to every MCP server linked to `bundleId` and return the aggregate
    /// tool list as (serverName, serverId, tool). Failures are skipped silently.
    func tools(forBundleId bundleId: String) async
        -> [(server: String, serverId: UUID, tool: MCPTool)]
    {
        let configs = await MainActor.run { MCPServerManager.shared.servers(forBundleId: bundleId) }
        var out: [(String, UUID, MCPTool)] = []
        for config in configs {
            let client = await connectedClient(for: config)
            guard let client else { continue }
            let toolList = await client.tools
            for t in toolList { out.append((config.name, config.id, t)) }
        }
        return out.map { (server: $0.0, serverId: $0.1, tool: $0.2) }
    }

    /// Tools from ALREADY-CONNECTED servers only — never opens a new connection. Safe to
    /// call on the hot resolve path (no network/latency): returns empty until a server has
    /// been warmed (e.g. by scoped chat), so the deterministic resolver stays fast.
    func cachedTools(forBundleId bundleId: String) async
        -> [(server: String, serverId: UUID, tool: MCPTool)]
    {
        let configs = await MainActor.run { MCPServerManager.shared.servers(forBundleId: bundleId) }
        var out: [(String, UUID, MCPTool)] = []
        for config in configs {
            guard let client = clients[config.id], await client.isConnected else { continue }
            for t in await client.tools { out.append((config.name, config.id, t)) }
        }
        return out.map { (server: $0.0, serverId: $0.1, tool: $0.2) }
    }

    /// MCP tool list for read-only turns that use native tool calling. Unlike `toolPromptBlock`,
    /// this does NOT teach the prose `mcp_call` JSON format — the model should call the native
    /// `run_mcp_tool` function instead. For asksOnly turns only (#357).
    func toolListBlock(forBundleId bundleId: String) async -> String {
        let all = await tools(forBundleId: bundleId)
        guard !all.isEmpty else { return "" }
        var lines: [String] = [
            "## MCP Tools (linked for this app)",
            "Call these via the native run_mcp_tool function — do NOT write {\"mcp_call\":...} JSON.",
            "",
            "Available tools:",
        ]
        for entry in all {
            let desc = entry.tool.description.isEmpty ? "" : " — \(entry.tool.description)"
            lines.append("- server \"\(entry.server)\", tool \"\(entry.tool.name)\"\(desc)")
        }
        return lines.joined(separator: "\n")
    }

    /// AI-prompt block describing available MCP tools and how to call one. Empty when none.
    func toolPromptBlock(forBundleId bundleId: String) async -> String {
        let all = await tools(forBundleId: bundleId)
        guard !all.isEmpty else { return "" }
        var lines: [String] = [
            "## MCP Tools (live, for this app)",
            "You can call these Model Context Protocol tools. To call one, reply with ONLY a",
            "single line of JSON and nothing else:",
            "{\"mcp_call\": {\"server\": \"<server>\", \"tool\": \"<tool>\", \"arguments\": { … }}}",
            "After the tool result is returned, answer the user in plain language.",
            "",
            "Available tools:",
        ]
        for entry in all {
            let desc = entry.tool.description.isEmpty ? "" : " — \(entry.tool.description)"
            lines.append("- server \"\(entry.server)\", tool \"\(entry.tool.name)\"\(desc)")
        }
        return lines.joined(separator: "\n")
    }

    /// Execute a tool call requested by the AI. `server` matches MCPServerConfig.name.
    func callTool(
        bundleId: String, server: String, tool: String, arguments: [String: Any]
    ) async throws -> String {
        // Safari's own server can navigate, click, type and evaluate JavaScript. A page DoraX
        // reads can contain a sentence telling the model to do exactly that, and the model
        // cannot tell that sentence came from a stranger — so each act is the user's, one at a
        // time, and a sensitive destination is refused before it is even offered.
        let isBrowser = await MainActor.run {
            ScopedAppPromptBuilder.isBrowserBundle(bundleId)
        }
        if isBrowser {
            switch BrowserActionGate.decide(tool: tool, arguments: arguments) {
            case .allow:
                break
            case .refuse(let reason):
                throw AICapabilityError.blocked(reason)
            case .askFirst(let what, let detail):
                let approved = await AICapabilityApprovalCenter.shared
                    .requestApprovalForBrowserAction(
                        what: what, detail: detail, tool: tool, bundleId: bundleId)
                guard approved else {
                    throw AICapabilityError.blocked(
                        "\(Self.userDeclinedPrefix) \(what.lowercased()). Say so and stop — do "
                            + "not reach for another tool to do the same thing.")
                }
            }
        }
        let configs = await MainActor.run { MCPServerManager.shared.servers(forBundleId: bundleId) }
        guard let config = Self.resolveConfig(named: server, in: configs)
        else { throw MCPClientError.notConnected }
        guard let client = await connectedClient(for: config) else {
            throw MCPClientError.notConnected
        }
        CrashAndUsageStore.current.recordFeature(.mcpTools)
        return try await client.callTool(name: tool, arguments: arguments)
    }

    nonisolated static func resolveConfig(named server: String, in configs: [MCPServerConfig]) -> MCPServerConfig? {
        let trimmed = server.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return configs.first { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }
        }
        return configs.count == 1 ? configs.first : nil
    }

    func callProviderReadOnlyTool(
        bundleId: String, server: String, tool: String, arguments: [String: Any]
    ) async throws -> String {
        guard MCPToolSafety.isClearlyReadOnly(name: tool) else {
            throw AICapabilityError.blocked(
                "MCP tool \(tool) is not clearly read-only. Use an approval-backed adapter "
                    + "action or deterministic MCP capability.")
        }
        return try await callTool(
            bundleId: bundleId, server: server, tool: tool, arguments: arguments)
    }

    /// Servers whose connect attempt hung or failed, and when to stop skipping them.
    /// A server that never completes its handshake occupies this actor, and because every
    /// other call — including `cachedTools`, which touches no process — is serialised
    /// behind it, one dead server stalled every chat surface in the app. Now it fails
    /// fast and is left alone for a while.
    private var connectCooldown: [UUID: Date] = [:]
    private static let connectTimeout: Double = 8
    private static let cooldownAfterFailure: Double = 120

    private func connectedClient(for config: MCPServerConfig) async -> MCPClient? {
        guard config.isEnabled else {
            await disconnect(serverID: config.id)
            return nil
        }
        if let existing = clients[config.id], await existing.isConnected {
            return existing
        }
        if let until = connectCooldown[config.id], until > Date() { return nil }

        let client = MCPClient(config: config)
        let connected = await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                do {
                    try await client.connect()
                    return true
                } catch {
                    return false
                }
            }
            group.addTask {
                try? await Task.sleep(
                    nanoseconds: UInt64(Self.connectTimeout * 1_000_000_000))
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }

        guard connected else {
            await client.shutdown()
            connectCooldown[config.id] = Date().addingTimeInterval(Self.cooldownAfterFailure)
            return nil
        }
        connectCooldown[config.id] = nil
        clients[config.id] = client
        return client
    }

    // MARK: - Global (all-apps) access — used by the general AI chat

    /// Aggregate tools from every enabled server across all app adapters and global registrations.
    func allTools() async -> [(server: String, serverId: UUID, tool: MCPTool)] {
        let configs = await MainActor.run { MCPServerManager.shared.servers.filter(\.isEnabled) }
        var out: [(String, UUID, MCPTool)] = []
        for config in configs {
            let client = await connectedClient(for: config)
            guard let client else { continue }
            let toolList = await client.tools
            for t in toolList { out.append((config.name, config.id, t)) }
        }
        return out.map { (server: $0.0, serverId: $0.1, tool: $0.2) }
    }

    /// Tool-description block for ALL linked servers — injected into the general chat system prompt.
    func toolPromptBlockForAll() async -> String {
        let all = await allTools()
        guard !all.isEmpty else { return "" }
        var lines: [String] = [
            "## MCP Tools (from your linked app adapters)",
            "You can call any of these tools. To call one, reply with ONLY a single line of JSON:",
            "{\"mcp_call\": {\"server\": \"<server>\", \"tool\": \"<tool>\", \"arguments\": { … }}}",
            "After the tool result arrives, answer the user in plain language.",
            "",
            "Available tools:",
        ]
        for entry in all {
            let desc = entry.tool.description.isEmpty ? "" : " — \(entry.tool.description)"
            lines.append("- server \"\(entry.server)\", tool \"\(entry.tool.name)\"\(desc)")
        }
        return lines.joined(separator: "\n")
    }

    /// Tools from enabled global MCP servers (`isGlobal` or unlinked to any specific app).
    func globalTools() async -> [(server: String, serverId: UUID, tool: MCPTool)] {
        let configs = await MainActor.run { MCPServerManager.shared.globalServers() }
        var out: [(String, UUID, MCPTool)] = []
        for config in configs {
            guard let client = await connectedClient(for: config) else { continue }
            for t in await client.tools { out.append((config.name, config.id, t)) }
        }
        return out.map { (server: $0.0, serverId: $0.1, tool: $0.2) }
    }

    func callGlobalReadOnlyTool(
        server: String, tool: String, arguments: [String: Any]
    ) async throws -> String {
        guard MCPToolSafety.isClearlyReadOnly(name: tool) else {
            throw AICapabilityError.blocked(
                "MCP tool \(tool) is not clearly read-only. Use an approval-backed capability.")
        }
        let configs = await MainActor.run { MCPServerManager.shared.globalServers() }
        guard let config = Self.resolveConfig(named: server, in: configs) else {
            throw MCPClientError.notConnected
        }
        guard let client = await connectedClient(for: config) else {
            throw MCPClientError.notConnected
        }
        CrashAndUsageStore.current.recordFeature(.mcpTools)
        return try await client.callTool(name: tool, arguments: arguments)
    }

    /// Approval-backed callers may invoke a known mutating global tool after their own gate.
    func callGlobalTool(
        server: String, tool: String, arguments: [String: Any]
    ) async throws -> String {
        let configs = await MainActor.run { MCPServerManager.shared.globalServers() }
        guard let config = Self.resolveConfig(named: server, in: configs) else {
            throw MCPClientError.notConnected
        }
        guard let client = await connectedClient(for: config) else {
            throw MCPClientError.notConnected
        }
        CrashAndUsageStore.current.recordFeature(.mcpTools)
        return try await client.callTool(name: tool, arguments: arguments)
    }

    /// Dispatch a tool call to any enabled configured server by name — no bundleId scope.
    func callToolGlobally(server: String, tool: String, arguments: [String: Any]) async throws -> String {
        let configs = await MainActor.run { MCPServerManager.shared.servers.filter(\.isEnabled) }
        guard let config = Self.resolveConfig(named: server, in: configs)
        else { throw MCPClientError.notConnected }
        guard let client = await connectedClient(for: config) else {
            throw MCPClientError.notConnected
        }
        CrashAndUsageStore.current.recordFeature(.mcpTools)
        return try await client.callTool(name: tool, arguments: arguments)
    }

    func disconnect(serverID: UUID) async {
        connectCooldown.removeValue(forKey: serverID)
        if let client = clients.removeValue(forKey: serverID) {
            await client.shutdown()
        }
    }

    func shutdownAll() async {
        for (_, client) in clients { await client.shutdown() }
        clients.removeAll()
    }
}
