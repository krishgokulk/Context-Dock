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

    /// Read, write or unknown, from the tool's name alone.
    ///
    /// Whole words, not substrings (#505): "get_settings" is a read even though it contains
    /// "set", and "forget_history" or "purge_list" are writes even though they end in a read
    /// noun. The name is split on `_`, `-`, spaces and camelCase ("getIssue" → get, issue).
    /// Any change verb anywhere makes it a write; otherwise any read word makes it a read;
    /// otherwise it is unknown, which every caller treats as needing approval.
    nonisolated static func classify(name: String) -> Risk {
        let words = nameWords(name)
        if words.contains(where: isChangeWord) { return .write }
        return words.contains(where: readWords.contains) ? .read : .unknown
    }

    nonisolated private static let changeWords: Set<String> = [
        "create", "add", "append", "update", "edit", "write", "set", "send", "post",
        "publish", "delete", "remove", "move", "rename", "upload", "execute", "run",
        "install", "uninstall", "enable", "disable", "archive", "put", "patch", "insert",
        "forget", "purge", "clear", "reset", "kill", "terminate", "stop", "submit", "approve",
        "merge", "push", "apply", "save", "sync", "reply", "forward", "trash", "empty",
        "drop", "revoke", "cancel", "assign", "invite", "share", "deploy", "restart",
        "shutdown", "close", "mark", "toggle", "replace", "modify", "commit",
    ]

    nonisolated private static let readWords: Set<String> = [
        "read", "get", "list", "search", "find", "query", "lookup", "fetch", "count",
        "status", "history", "recent", "inspect", "describe", "show", "view", "browse",
    ]

    /// A change verb or one of its inflections ("creates", "deleted", "updating", "running").
    /// Exact forms only, so "settings" is not "set" and "markdown" is not "mark".
    nonisolated private static let changeForms: Set<String> = {
        var forms = Set<String>()
        for verb in changeWords {
            let stem = verb.hasSuffix("e") ? String(verb.dropLast()) : verb
            forms.formUnion([verb, verb + "s", verb + "es", verb + "d", verb + "ed",
                             stem + "ed", stem + "ing"])
            if let last = verb.last, !"aeiouwxy".contains(last) {
                forms.formUnion([verb + String(last) + "ing", verb + String(last) + "ed"])
            }
        }
        return forms
    }()

    nonisolated private static func isChangeWord(_ word: String) -> Bool {
        changeForms.contains(word)
    }

    /// "getIssue_by-ID" → ["get", "issue", "by", "id"].
    nonisolated static func nameWords(_ name: String) -> [String] {
        var spaced = ""
        var previous: Character?
        for character in name {
            if let previous, character.isUppercase, previous.isLowercase || previous.isNumber {
                spaced.append(" ")
            }
            spaced.append(character)
            previous = character
        }
        return spaced.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }

    nonisolated static func isClearlyReadOnly(name: String) -> Bool {
        classify(name: name) == .read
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
        guard let config = configs.first(where: { $0.name == server }) ?? configs.first
        else { throw MCPClientError.notConnected }
        guard let client = await connectedClient(for: config) else {
            throw MCPClientError.notConnected
        }
        return try await client.callTool(name: tool, arguments: arguments)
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
            connectCooldown[config.id] = Date().addingTimeInterval(Self.cooldownAfterFailure)
            return nil
        }
        connectCooldown[config.id] = nil
        clients[config.id] = client
        return client
    }

    // MARK: - Global (all-apps) access — used by the general AI chat

    /// Aggregate tools from every configured server across all app adapters.
    func allTools() async -> [(server: String, serverId: UUID, tool: MCPTool)] {
        let configs = await MainActor.run { MCPServerManager.shared.servers }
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

    /// Dispatch a tool call to any configured server by name — no bundleId scope.
    func callToolGlobally(server: String, tool: String, arguments: [String: Any]) async throws -> String {
        let configs = await MainActor.run { MCPServerManager.shared.servers }
        guard let config = configs.first(where: { $0.name == server }) ?? configs.first
        else { throw MCPClientError.notConnected }
        guard let client = await connectedClient(for: config) else {
            throw MCPClientError.notConnected
        }
        return try await client.callTool(name: tool, arguments: arguments)
    }

    func shutdownAll() async {
        for (_, client) in clients { await client.shutdown() }
        clients.removeAll()
    }
}
