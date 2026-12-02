// MCPServerManager.swift
// Stores MCP (Model Context Protocol) servers the user links to app adapters. Scoped dock
// chat for an app can advertise its linked MCP servers to AI tools. Persisted as JSON in
// Application Support. Stdio transport (command + args) mirrors the standard mcpServers config.
// HTTP+SSE transport stores a URL; bearer tokens are in Keychain, not JSON.

import Foundation
import Combine
import Security

enum MCPTransport: String, Codable {
    case stdio
    case httpSSE
}

enum MCPValidationResult {
    case valid(detail: String)
    case invalid(reason: String)
}

struct MCPServerConfig: Identifiable, Codable, Hashable {
    var id: UUID
    var name: String
    var command: String
    var args: [String]
    var transportKind: MCPTransport
    var url: String
    var hasCustomToken: Bool
    var isEnabled: Bool
    /// App-adapter bundleIds this server is linked to (shown under that app).
    var bundleIds: [String]

    init(
        id: UUID = UUID(),
        name: String,
        command: String,
        args: [String] = [],
        transportKind: MCPTransport = .stdio,
        url: String = "",
        hasCustomToken: Bool = false,
        isEnabled: Bool = true,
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
        self.bundleIds = bundleIds
    }

    var argsDisplay: String { args.joined(separator: " ") }

    // Migration: old JSON has `"transport": "stdio"` as a string key, not `"transportKind"`.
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
        // Prefer new `transportKind` key; fall back to legacy `transport` string → .stdio
        transportKind = (try? c.decodeIfPresent(MCPTransport.self, forKey: .transportKind)) ?? .stdio
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, command, args, transportKind, url, hasCustomToken, isEnabled, bundleIds
    }
}

@MainActor
final class MCPServerManager: ObservableObject {
    static let shared = MCPServerManager()

    @Published private(set) var servers: [MCPServerConfig] = []

    private let fileURL: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Context-Dock", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("mcp_servers.json")
    }()

    private init() { load() }

    // MARK: - Keychain

    private static let keychainService = "Context-Dock.mcp-token"

    func bearerToken(for id: UUID) -> String? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: Self.keychainService,
            kSecAttrAccount: id.uuidString,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func setBearerToken(_ token: String?, for id: UUID) {
        let account = id.uuidString
        let deleteQuery: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: Self.keychainService,
            kSecAttrAccount: account
        ]
        SecItemDelete(deleteQuery as CFDictionary)
        guard let token, !token.isEmpty, let data = token.data(using: .utf8) else { return }
        let addQuery: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: Self.keychainService,
            kSecAttrAccount: account,
            kSecValueData: data
        ]
        SecItemAdd(addQuery as CFDictionary, nil)
    }

    // MARK: - Validation

    nonisolated func validateServer(_ config: MCPServerConfig) async -> MCPValidationResult {
        switch config.transportKind {
        case .stdio:
            let cmd = config.command.trimmingCharacters(in: .whitespaces)
            guard !cmd.isEmpty else { return .invalid(reason: "Command is required") }
            return await withCheckedContinuation { cont in
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/which")
                proc.arguments = [cmd]
                let pipe = Pipe()
                proc.standardOutput = pipe
                proc.standardError = Pipe()
                do {
                    try proc.run()
                    // 3 s timeout
                    DispatchQueue.global().asyncAfter(deadline: .now() + 3) {
                        if proc.isRunning { proc.terminate() }
                    }
                    proc.waitUntilExit()
                    if proc.terminationStatus == 0 {
                        let raw = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                        let path = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                        cont.resume(returning: .valid(detail: "Found at \(path)"))
                    } else {
                        cont.resume(returning: .invalid(reason: "'\(cmd)' not found on PATH"))
                    }
                } catch {
                    cont.resume(returning: .invalid(reason: error.localizedDescription))
                }
            }
        case .httpSSE:
            let raw = config.url.trimmingCharacters(in: .whitespaces)
            guard !raw.isEmpty, let url = URL(string: raw), url.scheme != nil else {
                return .invalid(reason: "Invalid URL")
            }
            var req = URLRequest(url: url, timeoutInterval: 5)
            req.httpMethod = "HEAD"
            do {
                let (_, response) = try await URLSession.shared.data(for: req)
                if let http = response as? HTTPURLResponse {
                    return .valid(detail: "Reachable (HTTP \(http.statusCode))")
                }
                return .valid(detail: "Reachable")
            } catch {
                return .invalid(reason: error.localizedDescription)
            }
        }
    }

    // MARK: - Servers lookup

    /// Servers linked to an app.
    ///
    /// Matched case-insensitively and trimmed, because a bundle id reaches this from four
    /// places — the installed-apps catalogue, a running `NSRunningApplication`, a stored
    /// adapter, and whatever an agent typed over MCP — and those four do not agree on case.
    /// They disagreed here: `safari-mcp` sat in `mcp_servers.json` linked to Safari while every
    /// Safari chat was told "MCP servers: none linked", so the server the owner had added and
    /// the settings page showed as Added was invisible to the model that needed it.
    func servers(forBundleId bundleId: String) -> [MCPServerConfig] {
        let wanted = bundleId.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !wanted.isEmpty else { return [] }
        return servers
            .filter { config in
                config.bundleIds.contains {
                    $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == wanted
                }
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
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
        if !s.bundleIds.contains(bundleId) { s.bundleIds.append(bundleId) }
        if let idx = servers.firstIndex(where: {
            $0.name.caseInsensitiveCompare(s.name) == .orderedSame && $0.command == s.command
        }) {
            var existing = servers[idx]
            if !existing.bundleIds.contains(bundleId) { existing.bundleIds.append(bundleId) }
            existing.args = s.args
            existing.transportKind = s.transportKind
            existing.url = s.url
            servers[idx] = existing
        } else {
            servers.append(s)
        }
        if persistToDisk { save() }
    }

    /// Add a server not linked to any specific app.
    func addGlobal(
        _ server: MCPServerConfig,
        persistToDisk: Bool = !AppDelegate.isHostingTests
    ) {
        if let idx = servers.firstIndex(where: {
            $0.name.caseInsensitiveCompare(server.name) == .orderedSame
        }) {
            servers[idx] = server
        } else {
            servers.append(server)
        }
        if persistToDisk { save() }
    }

    func update(_ config: MCPServerConfig, persistToDisk: Bool = !AppDelegate.isHostingTests) {
        guard let idx = servers.firstIndex(where: { $0.id == config.id }) else { return }
        servers[idx] = config
        if persistToDisk { save() }
    }

    func remove(serverID: UUID, persistToDisk: Bool = !AppDelegate.isHostingTests) {
        servers.removeAll { $0.id == serverID }
        if persistToDisk { save() }
    }

    func setEnabled(_ enabled: Bool, serverID: UUID, persistToDisk: Bool = !AppDelegate.isHostingTests) {
        guard let idx = servers.firstIndex(where: { $0.id == serverID }) else { return }
        servers[idx].isEnabled = enabled
        if persistToDisk { save() }
    }

    /// Unlink a server from one app adapter; drops the server entirely if unused afterwards.
    func unlink(
        id: UUID,
        from bundleId: String,
        persistToDisk: Bool = !AppDelegate.isHostingTests
    ) {
        guard let idx = servers.firstIndex(where: { $0.id == id }) else { return }
        servers[idx].bundleIds.removeAll { $0 == bundleId }
        if servers[idx].bundleIds.isEmpty { servers.remove(at: idx) }
        if persistToDisk { save() }
    }

    /// Parse a standard `{ "mcpServers": { "<name>": { "command", "args", "transport" } } }`
    /// JSON blob and link every server found to `bundleId`. Returns the count added.
    @discardableResult
    func addFromJSON(_ json: String, linkedTo bundleId: String) -> Int {
        guard let data = json.data(using: .utf8),
            let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let mcp = root["mcpServers"] as? [String: Any]
        else { return 0 }
        var count = 0
        for (name, value) in mcp {
            guard let cfg = value as? [String: Any],
                let command = cfg["command"] as? String, !command.isEmpty
            else { continue }
            let args = (cfg["args"] as? [String]) ?? []
            var server = MCPServerConfig(name: name, command: command, args: args)
            server.transportKind = .stdio
            add(server, linkedTo: bundleId)
            count += 1
        }
        return count
    }

    // MARK: - Persistence

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
            let decoded = try? JSONDecoder().decode([MCPServerConfig].self, from: data)
        else { return }
        servers = decoded
    }

    func save() {
        guard let data = try? JSONEncoder().encode(servers) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
