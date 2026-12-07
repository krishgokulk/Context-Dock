// MCPServerManager.swift
// Stores MCP (Model Context Protocol) servers the user links to app adapters or registers globally.
// Scoped dock chat for an app can advertise its linked MCP servers to AI tools. Persisted as JSON
// in Application Support. Stdio transport (command + args) mirrors the standard mcpServers config;
// HTTP+SSE transport stores a URL while bearer tokens live in Keychain (never in JSON).

import Foundation
import Combine
import Security

enum MCPTransport: String, Codable, Hashable, Sendable {
    case stdio
    case httpSSE

    init(legacyString raw: String) {
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch normalized {
        case "httpsse", "http", "sse", "http+sse", "streamable-http", "streamable_http":
            self = .httpSSE
        default:
            self = .stdio
        }
    }
}

enum MCPValidationResult: Equatable, Sendable {
    case valid(detail: String)
    case invalid(reason: String)
}

struct MCPServerConfig: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var name: String
    var command: String
    var args: [String]
    var transportKind: MCPTransport
    var url: String
    var hasCustomToken: Bool
    var isEnabled: Bool
    var isGlobal: Bool
    /// App-adapter bundleIds this server is linked to (shown under that app).
    var bundleIds: [String]

    /// Backward-compatible string accessor used across existing callers.
    var transport: String {
        get { transportKind.rawValue }
        set { transportKind = MCPTransport(legacyString: newValue) }
    }

    init(
        id: UUID = UUID(),
        name: String,
        command: String,
        args: [String] = [],
        transportKind: MCPTransport = .stdio,
        url: String = "",
        hasCustomToken: Bool = false,
        isEnabled: Bool = true,
        isGlobal: Bool = false,
        bundleIds: [String] = []
    ) {
        self.id = id
        self.name = name
        self.command = command
        self.args = args
        self.transportKind = transportKind
        self.url = url
        self.hasCustomToken = hasCustomToken
        self.isEnabled = isEnabled
        self.isGlobal = isGlobal
        self.bundleIds = bundleIds
    }

    init(
        id: UUID = UUID(),
        name: String,
        command: String,
        args: [String] = [],
        transport: String,
        url: String = "",
        hasCustomToken: Bool = false,
        isEnabled: Bool = true,
        isGlobal: Bool = false,
        bundleIds: [String] = []
    ) {
        self.init(
            id: id,
            name: name,
            command: command,
            args: args,
            transportKind: MCPTransport(legacyString: transport),
            url: url,
            hasCustomToken: hasCustomToken,
            isEnabled: isEnabled,
            isGlobal: isGlobal,
            bundleIds: bundleIds
        )
    }

    var argsDisplay: String { args.joined(separator: " ") }

    var endpointDisplay: String {
        switch transportKind {
        case .stdio:
            return ([command] + args).filter { !$0.isEmpty }.joined(separator: " ")
        case .httpSSE:
            return url
        }
    }

    // Migration: legacy JSON holds `"transport": "stdio"` rather than `"transportKind"`.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decode(String.self, forKey: .name)
        command = try c.decodeIfPresent(String.self, forKey: .command) ?? ""
        args = try c.decodeIfPresent([String].self, forKey: .args) ?? []
        url = try c.decodeIfPresent(String.self, forKey: .url) ?? ""
        hasCustomToken = try c.decodeIfPresent(Bool.self, forKey: .hasCustomToken) ?? false
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        bundleIds = try c.decodeIfPresent([String].self, forKey: .bundleIds) ?? []
        isGlobal = try c.decodeIfPresent(Bool.self, forKey: .isGlobal) ?? bundleIds.isEmpty
        if let kind = try? c.decodeIfPresent(MCPTransport.self, forKey: .transportKind) {
            transportKind = kind
        } else if let legacy = try? c.decodeIfPresent(String.self, forKey: .transport) {
            transportKind = MCPTransport(legacyString: legacy)
        } else {
            transportKind = (!url.isEmpty && command.isEmpty) ? .httpSSE : .stdio
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(command, forKey: .command)
        try c.encode(args, forKey: .args)
        try c.encode(transportKind, forKey: .transportKind)
        try c.encode(url, forKey: .url)
        try c.encode(hasCustomToken, forKey: .hasCustomToken)
        try c.encode(isEnabled, forKey: .isEnabled)
        try c.encode(isGlobal, forKey: .isGlobal)
        try c.encode(bundleIds, forKey: .bundleIds)
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, command, args, transport, transportKind, url, hasCustomToken, isEnabled, isGlobal, bundleIds
    }
}

@MainActor
final class MCPServerManager: ObservableObject {
    static let shared = MCPServerManager()

    @Published private(set) var servers: [MCPServerConfig] = []
    private var testTokens: [UUID: String] = [:]

    private let fileURL: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Context-Dock", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("mcp_servers.json")
    }()

    private init() { load() }

    // MARK: - Presets & OAuth

    nonisolated static let rexCommunityMCPURL = "https://www.superlogical.com/rex/community-mcp"
    nonisolated static let rexCommunityMCPDocsURL = "https://www.superlogical.com/rex/docs/community/community-mcp"

    static func rexLocalMCPScriptPath() -> String? {
        guard let packsDir = FirstPartyPacks.resolvePacksDirectory() else { return nil }
        let script = packsDir.appendingPathComponent("Rex.doraxpack/scripts/rex-mcp.py").path
        return FileManager.default.fileExists(atPath: script) ? script : nil
    }

    func signInWithOAuth(
        for serverID: UUID,
        persistToDisk: Bool = !AppDelegate.isHostingTests
    ) async throws {
        guard let config = servers.first(where: { $0.id == serverID }) else {
            throw MCPOAuthError.invalidServerURL
        }
        let accessToken = try await MCPOAuthService.authorize(mcpURLString: config.url)
        setBearerToken(accessToken, for: serverID, persistToDisk: persistToDisk)
    }

    // MARK: - Keychain

    private static let keychainService = "Context-Dock.mcp-token"

    func bearerToken(for id: UUID) -> String? {
        if AppDelegate.isHostingTests {
            return testTokens[id]
        }
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: Self.keychainService,
            kSecAttrAccount: id.uuidString,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    func setBearerToken(
        _ token: String?,
        for id: UUID,
        persistToDisk: Bool = !AppDelegate.isHostingTests
    ) -> Bool {
        let trimmed = token?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasToken: Bool
        let succeeded: Bool
        if AppDelegate.isHostingTests {
            if let trimmed, !trimmed.isEmpty {
                testTokens[id] = trimmed
                hasToken = true
            } else {
                testTokens.removeValue(forKey: id)
                hasToken = false
            }
            succeeded = true
        } else {
            let account = id.uuidString
            let deleteQuery: [CFString: Any] = [
                kSecClass: kSecClassGenericPassword,
                kSecAttrService: Self.keychainService,
                kSecAttrAccount: account,
            ]
            SecItemDelete(deleteQuery as CFDictionary)
            if let trimmed, !trimmed.isEmpty, let data = trimmed.data(using: .utf8) {
                let addQuery: [CFString: Any] = [
                    kSecClass: kSecClassGenericPassword,
                    kSecAttrService: Self.keychainService,
                    kSecAttrAccount: account,
                    kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
                    kSecValueData: data,
                ]
                let status = SecItemAdd(addQuery as CFDictionary, nil)
                succeeded = (status == errSecSuccess)
                hasToken = succeeded
            } else {
                hasToken = false
                succeeded = true
            }
        }
        if let idx = servers.firstIndex(where: { $0.id == id }),
            servers[idx].hasCustomToken != hasToken
        {
            servers[idx].hasCustomToken = hasToken
            if persistToDisk { save() }
        }
        Task { await MCPRuntime.shared.disconnect(serverID: id) }
        return succeeded
    }

    // MARK: - Validation

    /// Validates configuration and performs an MCP `initialize` + `tools/list` discovery check
    /// without invoking any tool (`2026-12-03-settings-redesign.md`).
    func validateServer(_ config: MCPServerConfig, tokenOverride: String? = nil) async -> MCPValidationResult {
        let resolvedToken = tokenOverride?.trimmingCharacters(in: .whitespacesAndNewlines)
            ?? bearerToken(for: config.id)

        switch config.transportKind {
        case .stdio:
            let cmd = config.command.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cmd.isEmpty else { return .invalid(reason: "Command is required") }
            if let missing = await Self.checkCommandMissing(cmd) {
                return .invalid(reason: missing)
            }
        case .httpSSE:
            let raw = config.url.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !raw.isEmpty,
                let url = URL(string: raw),
                let scheme = url.scheme?.lowercased(),
                (scheme == "http" || scheme == "https"),
                url.host != nil
            else {
                return .invalid(reason: "Invalid HTTP/HTTPS URL")
            }
        }

        var probe = config
        probe.isEnabled = true
        let client = MCPClient(config: probe, tokenOverride: resolvedToken)
        let outcome = await withTaskGroup(of: MCPValidationResult.self) { group in
            group.addTask {
                do {
                    try await client.connect(discoverTools: false)
                    let count = try await client.discoverToolCount()
                    return .valid(detail: "Connected · \(count) \(count == 1 ? "tool" : "tools") found")
                } catch {
                    return .invalid(reason: error.localizedDescription)
                }
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                return .invalid(reason: "MCP handshake timed out after 6s")
            }
            let first = await group.next() ?? .invalid(reason: "Validation cancelled")
            group.cancelAll()
            return first
        }
        await client.shutdown()
        return outcome
    }

    private nonisolated static func checkCommandMissing(_ cmd: String) async -> String? {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/bin/zsh")
                proc.arguments = ["-lc", "command -v -- \"$1\"", "zsh", cmd]
                proc.standardOutput = Pipe()
                proc.standardError = Pipe()
                do {
                    try proc.run()
                    DispatchQueue.global().asyncAfter(deadline: .now() + 3) {
                        if proc.isRunning { proc.terminate() }
                    }
                    proc.waitUntilExit()
                    cont.resume(returning: proc.terminationStatus == 0 ? nil : "'\(cmd)' not found on PATH")
                } catch {
                    cont.resume(returning: error.localizedDescription)
                }
            }
        }
    }

    // MARK: - Servers lookup

    /// Servers linked to an app.
    ///
    /// Matched case-insensitively and trimmed, because a bundle id reaches this from four
    /// places — the installed-apps catalogue, a running `NSRunningApplication`, a stored
    /// adapter, and whatever an agent typed over MCP — and those four do not agree on case.
    func servers(forBundleId bundleId: String, includeDisabled: Bool = false) -> [MCPServerConfig] {
        let wanted = bundleId.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !wanted.isEmpty else { return [] }
        return servers
            .filter { config in
                (includeDisabled || config.isEnabled) && config.bundleIds.contains {
                    $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == wanted
                }
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Global MCP servers (added from Settings ▸ MCP Servers or carrying no specific app bundle).
    func globalServers(includeDisabled: Bool = false) -> [MCPServerConfig] {
        servers
            .filter { (includeDisabled || $0.isEnabled) && ($0.isGlobal || $0.bundleIds.isEmpty) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private static func deduplicatedBundleIDs(_ ids: [String]) -> [String] {
        var seen: Set<String> = []
        var out: [String] = []
        for raw in ids {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if seen.insert(trimmed.lowercased()).inserted {
                out.append(trimmed)
            }
        }
        return out
    }

    // MARK: - Mutations

    /// Add a server linked to an app adapter. Merges into an existing same-name server for
    /// the app instead of duplicating.
    func add(
        _ server: MCPServerConfig,
        linkedTo bundleId: String,
        persistToDisk: Bool = !AppDelegate.isHostingTests
    ) {
        var s = server
        let trimmedBundle = bundleId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedBundle.isEmpty {
            s.bundleIds = Self.deduplicatedBundleIDs(s.bundleIds + [trimmedBundle])
        } else {
            s.bundleIds = Self.deduplicatedBundleIDs(s.bundleIds)
        }
        if let idx = servers.firstIndex(where: {
            $0.name.caseInsensitiveCompare(s.name) == .orderedSame
                && $0.transportKind == s.transportKind
                && ($0.transportKind == .stdio ? $0.command == s.command : $0.url == s.url)
        }) {
            var existing = servers[idx]
            existing.bundleIds = Self.deduplicatedBundleIDs(existing.bundleIds + s.bundleIds)
            existing.args = s.args
            existing.transportKind = s.transportKind
            existing.url = s.url
            existing.hasCustomToken = existing.hasCustomToken || s.hasCustomToken
            servers[idx] = existing
            let id = existing.id
            Task { await MCPRuntime.shared.disconnect(serverID: id) }
        } else {
            servers.append(s)
        }
        if persistToDisk { save() }
    }

    /// Add a server managed globally in Settings ▸ MCP Servers.
    @discardableResult
    func addGlobal(
        _ server: MCPServerConfig,
        persistToDisk: Bool = !AppDelegate.isHostingTests
    ) -> UUID {
        var globalServer = server
        globalServer.isGlobal = true
        globalServer.bundleIds = Self.deduplicatedBundleIDs(globalServer.bundleIds)
        let savedID: UUID
        if let idx = servers.firstIndex(where: {
            $0.name.caseInsensitiveCompare(globalServer.name) == .orderedSame
        }) {
            globalServer.id = servers[idx].id
            if globalServer.bundleIds.isEmpty {
                globalServer.bundleIds = servers[idx].bundleIds
            }
            if !globalServer.hasCustomToken {
                globalServer.hasCustomToken = servers[idx].hasCustomToken
            }
            servers[idx] = globalServer
            savedID = globalServer.id
            Task { await MCPRuntime.shared.disconnect(serverID: savedID) }
        } else {
            servers.append(globalServer)
            savedID = globalServer.id
        }
        if persistToDisk { save() }
        return savedID
    }

    func update(_ config: MCPServerConfig, persistToDisk: Bool = !AppDelegate.isHostingTests) {
        guard let idx = servers.firstIndex(where: { $0.id == config.id }) else { return }
        var updated = config
        updated.bundleIds = Self.deduplicatedBundleIDs(updated.bundleIds)
        servers[idx] = updated
        if persistToDisk { save() }
        let id = updated.id
        Task { await MCPRuntime.shared.disconnect(serverID: id) }
    }

    func setLinkedApps(
        _ bundleIds: [String],
        for serverID: UUID,
        persistToDisk: Bool = !AppDelegate.isHostingTests
    ) {
        guard let idx = servers.firstIndex(where: { $0.id == serverID }) else { return }
        servers[idx].bundleIds = Self.deduplicatedBundleIDs(bundleIds).sorted()
        if servers[idx].bundleIds.isEmpty {
            servers[idx].isGlobal = true
        }
        if persistToDisk { save() }
    }

    func setEnabled(
        _ enabled: Bool,
        serverID: UUID,
        persistToDisk: Bool = !AppDelegate.isHostingTests
    ) {
        guard let idx = servers.firstIndex(where: { $0.id == serverID }) else { return }
        servers[idx].isEnabled = enabled
        if persistToDisk { save() }
        if !enabled {
            Task { await MCPRuntime.shared.disconnect(serverID: serverID) }
        }
    }

    func remove(serverID: UUID, persistToDisk: Bool = !AppDelegate.isHostingTests) {
        servers.removeAll { $0.id == serverID }
        setBearerToken(nil, for: serverID, persistToDisk: false)
        if persistToDisk { save() }
        Task { await MCPRuntime.shared.disconnect(serverID: serverID) }
    }

    /// Unlink a server from one app adapter; drops app-only servers when no app links remain,
    /// while preserving global servers (`isGlobal == true`) and their Keychain tokens.
    func unlink(
        id: UUID,
        from bundleId: String,
        persistToDisk: Bool = !AppDelegate.isHostingTests
    ) {
        guard let idx = servers.firstIndex(where: { $0.id == id }) else { return }
        let wanted = bundleId.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        servers[idx].bundleIds.removeAll {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == wanted
        }
        if servers[idx].bundleIds.isEmpty && !servers[idx].isGlobal {
            servers.remove(at: idx)
            setBearerToken(nil, for: id, persistToDisk: false)
            Task { await MCPRuntime.shared.disconnect(serverID: id) }
        }
        if persistToDisk { save() }
    }

    /// Parse a standard `{ "mcpServers": { "<name>": { "command", "args", "url", "serverUrl", "headers" } } }`
    /// (or VS Code `{ "servers": { ... } }` or bare server dictionary) JSON blob and link every server
    /// found to `bundleId` (or register globally when `bundleId` is empty). Returns the count added.
    @discardableResult
    func addFromJSON(
        _ json: String,
        linkedTo bundleId: String,
        persistToDisk: Bool = !AppDelegate.isHostingTests
    ) -> Int {
        let sanitized = Self.sanitizeJSONInput(json)
        guard let data = sanitized.data(using: .utf8),
            let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let mcp = Self.extractServerMap(from: root)
        else { return 0 }
        let trimmedBundle = bundleId.trimmingCharacters(in: .whitespacesAndNewlines)
        var count = 0
        for (name, value) in mcp {
            guard let cfg = value as? [String: Any] else { continue }
            let command = (cfg["command"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let url = (cfg["url"] as? String ?? cfg["serverUrl"] as? String ?? cfg["httpUrl"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !url.isEmpty {
                let bearer = Self.extractBearerToken(from: cfg["headers"] as? [String: Any])
                let server = MCPServerConfig(
                    name: name,
                    command: "",
                    args: [],
                    transportKind: .httpSSE,
                    url: url,
                    hasCustomToken: bearer != nil,
                    isGlobal: trimmedBundle.isEmpty
                )
                let savedID: UUID?
                if trimmedBundle.isEmpty {
                    savedID = addGlobal(server, persistToDisk: persistToDisk)
                } else {
                    add(server, linkedTo: trimmedBundle, persistToDisk: persistToDisk)
                    savedID = servers.first(where: {
                        $0.name.caseInsensitiveCompare(name) == .orderedSame && $0.url == url
                    })?.id
                }
                if let bearer, let savedID {
                    setBearerToken(bearer, for: savedID, persistToDisk: persistToDisk)
                }
                count += 1
            } else if !command.isEmpty {
                let args = (cfg["args"] as? [String]) ?? []
                let transport = (cfg["transport"] as? String ?? cfg["type"] as? String) ?? "stdio"
                let server = MCPServerConfig(
                    name: name,
                    command: command,
                    args: args,
                    transport: transport,
                    isGlobal: trimmedBundle.isEmpty
                )
                if trimmedBundle.isEmpty {
                    addGlobal(server, persistToDisk: persistToDisk)
                } else {
                    add(server, linkedTo: trimmedBundle, persistToDisk: persistToDisk)
                }
                count += 1
            }
        }
        return count
    }

    /// Normalizes macOS curly smart quotes and repairs literal line wraps pasted inside JSON string literals.
    nonisolated static func sanitizeJSONInput(_ raw: String) -> String {
        let normalizedQuotes = raw
            .replacingOccurrences(of: "\u{201C}", with: "\"")
            .replacingOccurrences(of: "\u{201D}", with: "\"")
            .replacingOccurrences(of: "\u{2018}", with: "'")
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        var out = ""
        out.reserveCapacity(normalizedQuotes.count)
        var inString = false
        var escaped = false
        for ch in normalizedQuotes {
            if escaped {
                out.append(ch)
                escaped = false
                continue
            }
            if ch == "\\" && inString {
                out.append(ch)
                escaped = true
                continue
            }
            if ch == "\"" {
                inString.toggle()
                out.append(ch)
                continue
            }
            if ch == "\n" && inString {
                // Soft-wrapped tokens/URLs copied out of narrow terminal/UI panes often carry a literal
                // newline inside a JSON string (e.g. `"Bearer\n9c3d..."`); collapse nicely.
                if out.last == " " { continue }
                let prevWord = out.split(whereSeparator: { $0 == "\"" || $0 == " " }).last.map(String.init) ?? ""
                if prevWord.lowercased() == "bearer" {
                    out.append(" ")
                }
                continue
            }
            out.append(ch)
        }
        return out
    }

    private nonisolated static func extractServerMap(from root: [String: Any]) -> [String: Any]? {
        if let mcp = root["mcpServers"] as? [String: Any] { return mcp }
        if let servers = root["servers"] as? [String: Any] { return servers }
        // Bare map `{ "macworkspace": { "serverUrl": "..." } }`
        let looksLikeBareServerMap = !root.isEmpty && root.values.contains { val in
            guard let dict = val as? [String: Any] else { return false }
            return dict["command"] != nil || dict["url"] != nil || dict["serverUrl"] != nil || dict["httpUrl"] != nil
        }
        return looksLikeBareServerMap ? root : nil
    }

    private static func extractBearerToken(from headers: [String: Any]?) -> String? {
        guard let headers else { return nil }
        for (key, rawVal) in headers where key.caseInsensitiveCompare("Authorization") == .orderedSame {
            guard let val = rawVal as? String else { continue }
            let trimmed = val.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.lowercased().hasPrefix("bearer ") {
                let token = String(trimmed.dropFirst(7)).trimmingCharacters(in: .whitespacesAndNewlines)
                return token.isEmpty ? nil : token
            }
            return trimmed.isEmpty ? nil : trimmed
        }
        return nil
    }

    // MARK: - Persistence

    nonisolated static func migrateLegacyURLs(in list: inout [MCPServerConfig]) -> Bool {
        var changed = false
        let staleRexURLs: Set<String> = [
            "https://superlogical.com/rex/api/mcp",
            "https://www.superlogical.com/rex/api/mcp",
        ]
        for idx in list.indices {
            let trimmed = list[idx].url.trimmingCharacters(in: .whitespacesAndNewlines)
            if staleRexURLs.contains(trimmed.lowercased()) {
                list[idx].url = Self.rexCommunityMCPURL
                changed = true
            }
        }
        return changed
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
            var decoded = try? JSONDecoder().decode([MCPServerConfig].self, from: data)
        else { return }
        let migrated = Self.migrateLegacyURLs(in: &decoded)
        servers = decoded
        if migrated && !AppDelegate.isHostingTests {
            save()
        }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(servers) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
