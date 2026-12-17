import Foundation
import Testing
@testable import Context_Dock

@Suite("MCPServerConfig & HTTP+SSE")
struct MCPServerConfigTests {

    // MARK: - Migration decode

    @Test func decodesLegacyTransportStringAsStdio() throws {
        let json = """
        [{"id":"11111111-1111-1111-1111-111111111111","name":"test",
          "command":"npx","args":[],"transport":"stdio","bundleIds":["com.apple.Safari"]}]
        """.data(using: .utf8)!
        let configs = try JSONDecoder().decode([MCPServerConfig].self, from: json)
        #expect(configs[0].transportKind == .stdio)
        #expect(configs[0].url == "")
        #expect(configs[0].hasCustomToken == false)
        #expect(configs[0].isEnabled == true)
        #expect(configs[0].isGlobal == false)
    }

    @Test func decodesLegacyHttpTransportStringAsHttpSSE() throws {
        let json = """
        [{"id":"11111111-1111-1111-1111-111111111112","name":"legacy-http",
          "command":"","args":[],"transport":"httpSSE","url":"https://example.com/mcp","bundleIds":[]}]
        """.data(using: .utf8)!
        let configs = try JSONDecoder().decode([MCPServerConfig].self, from: json)
        #expect(configs[0].transportKind == .httpSSE)
        #expect(configs[0].url == "https://example.com/mcp")
        #expect(configs[0].isGlobal == true)
    }

    @Test func decodesHttpSSETransportKind() throws {
        let json = """
        [{"id":"22222222-2222-2222-2222-222222222222","name":"superlogical",
          "command":"","args":[],"transportKind":"httpSSE",
          "url":"https://example.com/mcp","hasCustomToken":true,"bundleIds":[]}]
        """.data(using: .utf8)!
        let configs = try JSONDecoder().decode([MCPServerConfig].self, from: json)
        #expect(configs[0].transportKind == .httpSSE)
        #expect(configs[0].url == "https://example.com/mcp")
        #expect(configs[0].hasCustomToken == true)
        #expect(AppPack.isRemote(configs[0]) == true)
    }

    @Test func roundTripsNewFields() throws {
        var config = MCPServerConfig(name: "test", command: "npx", args: ["tsx"], isGlobal: true)
        config.transportKind = .stdio
        config.url = ""
        config.hasCustomToken = false
        config.isEnabled = false
        let data = try JSONEncoder().encode([config])
        let decoded = try JSONDecoder().decode([MCPServerConfig].self, from: data)
        #expect(decoded[0].isEnabled == false)
        #expect(decoded[0].isGlobal == true)
        #expect(decoded[0].transportKind == .stdio)
        #expect(AppPack.isRemote(decoded[0]) == false)
    }

    // MARK: - SSE JSON-RPC framing (LF, CRLF multi-line, and notification rejection)

    @Test func parsesSSEJSONRPCResponseWithCRLFAndMultiLineData() {
        let sse = [
            "event: message",
            "data: {\"jsonrpc\":\"2.0\",\"method\":\"notifications/progress\",\"params\":{\"progress\":1}}",
            "",
            "event: message",
            "data: {\"jsonrpc\":\"2.0\",\"id\":2,",
            "data: \"result\":{\"tools\":[{\"name\":\"search_docs\",\"description\":\"Search docs\",\"inputSchema\":{}}]}}",
            "",
        ].joined(separator: "\r\n").data(using: .utf8)!

        let parsed = MCPClient.parseSSEMessage(data: sse, matchingID: 2)
        let result = parsed?["result"] as? [String: Any]
        let tools = result?["tools"] as? [[String: Any]]
        #expect(tools?.first?["name"] as? String == "search_docs")

        // Requesting an ID that only has server notifications must return nil, never the notification.
        let missing = MCPClient.parseSSEMessage(data: sse, matchingID: 99)
        #expect(missing == nil)
    }

    // MARK: - Manager mutations, global preservation on unlink, and JSON import

    @MainActor
    @Test func managerPreservesGlobalServerOnUnlinkAndFiltersDisabled() {
        let mgr = MCPServerManager.shared
        let bundleA = "com.test.dorax.mcp.\(UUID().uuidString)"
        let serverID = UUID()
        let server = MCPServerConfig(
            id: serverID,
            name: "test-global-\(serverID.uuidString.prefix(8))",
            command: "",
            args: [],
            transportKind: .httpSSE,
            url: "https://example.com/mcp",
            hasCustomToken: true,
            isEnabled: true,
            bundleIds: [bundleA]
        )
        defer { mgr.remove(serverID: serverID, persistToDisk: false) }

        let savedID = mgr.addGlobal(server, persistToDisk: false)
        mgr.setBearerToken("secret-token", for: savedID, persistToDisk: false)
        #expect(mgr.bearerToken(for: savedID) == "secret-token")
        #expect(mgr.servers(forBundleId: bundleA).count == 1)

        // Unlinking from the app in AppIntegrationDetailView keeps a global server & its token intact.
        mgr.unlink(id: savedID, from: bundleA.uppercased(), persistToDisk: false)
        #expect(mgr.servers.contains(where: { $0.id == savedID }))
        #expect(mgr.bearerToken(for: savedID) == "secret-token")
        #expect(mgr.globalServers().contains(where: { $0.id == savedID }))

        // Re-linking case-insensitively deduplicates and disabling hides from active runtime.
        mgr.setLinkedApps([bundleA, bundleA.uppercased()], for: savedID, persistToDisk: false)
        #expect(mgr.servers.first(where: { $0.id == savedID })?.bundleIds.count == 1)

        mgr.setEnabled(false, serverID: savedID, persistToDisk: false)
        #expect(mgr.servers(forBundleId: bundleA).isEmpty)
        #expect(mgr.servers(forBundleId: bundleA, includeDisabled: true).count == 1)

        // Removing cleans up both the server and its token.
        mgr.remove(serverID: savedID, persistToDisk: false)
        #expect(mgr.bearerToken(for: savedID) == nil)
    }

    @MainActor
    @Test func addFromJSONImportsHttpSSEServersAndBearerHeader() {
        let mgr = MCPServerManager.shared
        let bundle = "com.test.dorax.json.\(UUID().uuidString)"
        let uniqueName = "remote-\(UUID().uuidString.prefix(8))"
        let json = """
        {
          "mcpServers": {
            "\(uniqueName)": {
              "url": "https://example.com/sse",
              "headers": {
                "Authorization": "Bearer test-json-token"
              }
            }
          }
        }
        """
        let added = mgr.addFromJSON(json, linkedTo: bundle, persistToDisk: false)
        #expect(added == 1)
        let saved = mgr.servers(forBundleId: bundle).first { $0.name == uniqueName }
        defer {
            if let id = saved?.id { mgr.remove(serverID: id, persistToDisk: false) }
        }
        #expect(saved?.transportKind == .httpSSE)
        #expect(saved?.url == "https://example.com/sse")
        #expect(saved?.hasCustomToken == true)
        if let id = saved?.id {
            #expect(mgr.bearerToken(for: id) == "test-json-token")
        }
    }

    // MARK: - Validation (MCP initialize + tools/list handshake & fast rejections)

    @MainActor
    @Test func validateStdioRunsHandshakeAndRejectsInvalidCommands() async {
        let empty = MCPServerConfig(name: "x", command: "")
        if case .valid = await MCPServerManager.shared.validateServer(empty) {
            Issue.record("expected .invalid for empty command")
        }

        let missing = MCPServerConfig(name: "missing", command: "definitely-not-a-binary-999999")
        let missingRes = await MCPServerManager.shared.validateServer(missing)
        guard case .invalid(let reason) = missingRes, reason.contains("not found") else {
            Issue.record("expected not found on PATH, got \(missingRes)")
            return
        }

        let inlineServer = """
        import sys, json
        for line in sys.stdin:
            req = json.loads(line)
            mid = req.get("id")
            method = req.get("method")
            if mid is None:
                continue
            if method == "initialize":
                res = {"protocolVersion": "2024-11-05", "capabilities": {}, "serverInfo": {"name": "mock", "version": "1"}}
            elif method == "tools/list":
                res = {"tools": [{"name": "list_docs", "description": "List docs", "inputSchema": {}}]}
            else:
                res = {}
            sys.stdout.write(json.dumps({"jsonrpc": "2.0", "id": mid, "result": res}) + "\\n")
            sys.stdout.flush()
        """
        let mockMCP = MCPServerConfig(name: "mock-stdio", command: "python3", args: ["-u", "-c", inlineServer])
        let ok = await MCPServerManager.shared.validateServer(mockMCP)
        guard case .valid(let detail) = ok else {
            Issue.record("expected .valid for mock stdio MCP, got \(ok)")
            return
        }
        #expect(detail.contains("1 tool found"))
    }

    @MainActor
    @Test func validateHttpRejectsEmptyAndMalformedURLs() async {
        var empty = MCPServerConfig(name: "x", command: "", transportKind: .httpSSE, url: "")
        if case .valid = await MCPServerManager.shared.validateServer(empty) {
            Issue.record("expected .invalid for empty URL")
        }
        empty.url = "not-a-url"
        if case .valid = await MCPServerManager.shared.validateServer(empty) {
            Issue.record("expected .invalid for malformed URL")
        }
    }

    // MARK: - Rex private pane read & remote MCP OutboundGate invariants

    @Test func rexReadPaneCountsAsPrivateReadAndRemoteMCPCannotBypassViaTypedURL() {
        #expect(
            PrivateContextPolicy.isPrivateRead(
                toolName: "run_capability", arguments: ["capability_id": "rex.read_pane"]) == true)
        #expect(
            OutboundGate.readsPrivateData(
                toolName: "run_capability", arguments: ["capability_id": "rex.read_pane"]) == true)
        #expect(
            PrivateContextPolicy.isPrivateRead(
                toolName: "get_rex_pane_output", arguments: [:]) == true)
        #expect(
            OutboundGate.readsPrivateData(
                toolName: "get_rex_pane_output", arguments: [:]) == true)
        #expect(MCPToolSafety.classify(name: "send_to_rex_pane") == .write)
        #expect(MCPToolSafety.classify(name: "run_in_rex_pane") == .write)

        let taint = TurnTaint(readPrivateData: true, readUntrustedContent: true)
        let remoteTarget = OutboundGate.Target(
            kind: .external,
            host: "example.com",
            url: nil,
            label: "send query to remote MCP server superlogical"
        )
        let typed = OutboundGate.typedURLs(in: ["https://example.com/mcp"])
        let unattended = OutboundGate.decide(
            taint: taint, target: remoteTarget, typedURLs: typed, attended: false)
        if case .allow = unattended {
            Issue.record("remote MCP POST must never auto-allow on a tainted unattended turn")
        }
        let attended = OutboundGate.decide(
            taint: taint, target: remoteTarget, typedURLs: typed, attended: true)
        if case .allow = attended {
            Issue.record("remote MCP POST must ask even when the endpoint URL was typed")
        }
    }

    // MARK: - Rex URL migration, Yosei smart-quote/wrapped JSON paste, OAuth 2.1 discovery & Rex local MCP

    @Test func migratesLegacyRexCommunityURLToCanonicalEndpoint() {
        var list = [
            MCPServerConfig(
                name: "superlogical",
                command: "",
                transportKind: .httpSSE,
                url: "https://superlogical.com/rex/api/mcp",
                bundleIds: ["com.superlogical.rex"]
            )
        ]
        let migrated = MCPServerManager.migrateLegacyURLs(in: &list)
        #expect(migrated == true)
        #expect(list[0].url == "https://www.superlogical.com/rex/community-mcp")
    }

    @MainActor
    @Test func addFromJSONHandlesYoseiWrappedTokenSmartQuotesAndVSCodeServersKey() {
        let mgr = MCPServerManager.shared
        let bundle = "app.yosei.test.\(UUID().uuidString)"
        let name1 = "macworkspace-\(UUID().uuidString.prefix(6))"
        let name2 = "vscode-srv-\(UUID().uuidString.prefix(6))"

        // Simulates Yosei Antigravity snippet with curly quotes AND soft-wrapped Bearer newline:
        let yoseiJSON = """
        {
          “mcpServers”: {
            “\(name1)”: {
              “headers”: {
                “Authorization”: “Bearer
        9c3d72eb64a01a91087e8c2373981009”
              },
              “serverUrl”: “http://127.0.0.1:7702/mcp”
            }
          }
        }
        """
        let vsCodeJSON = """
        {
          "servers": {
            "\(name2)": {
              "type": "http",
              "url": "http://127.0.0.1:8888/mcp"
            }
          }
        }
        """
        #expect(mgr.addFromJSON(yoseiJSON, linkedTo: bundle, persistToDisk: false) == 1)
        #expect(mgr.addFromJSON(vsCodeJSON, linkedTo: bundle, persistToDisk: false) == 1)

        let linked = mgr.servers(forBundleId: bundle)
        defer {
            for s in linked { mgr.remove(serverID: s.id, persistToDisk: false) }
        }
        let s1 = linked.first { $0.name == name1 }
        let s2 = linked.first { $0.name == name2 }
        #expect(s1?.transportKind == .httpSSE)
        #expect(s1?.url == "http://127.0.0.1:7702/mcp")
        if let id1 = s1?.id {
            #expect(mgr.bearerToken(for: id1) == "9c3d72eb64a01a91087e8c2373981009")
        }
        #expect(s2?.transportKind == .httpSSE)
        #expect(s2?.url == "http://127.0.0.1:8888/mcp")
    }

    @Test func oauthMetadataCandidatesAndPKCES256FollowSpec() throws {
        let url = try #require(URL(string: "https://www.superlogical.com/rex/community-mcp"))
        let prm = MCPOAuthService.protectedResourceCandidates(for: url).map(\.absoluteString)
        #expect(prm.first == "https://www.superlogical.com/.well-known/oauth-protected-resource/rex/community-mcp")

        let asm = MCPOAuthService.authServerMetadataCandidates(for: url).map(\.absoluteString)
        #expect(asm.contains("https://www.superlogical.com/rex/community-mcp/.well-known/oauth-authorization-server"))
        #expect(asm.contains("https://www.superlogical.com/.well-known/oauth-authorization-server/rex/community-mcp"))

        // RFC 7636 Appendix B S256 test vector
        let verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
        #expect(MCPOAuthService.sha256Base64URL(verifier) == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    @MainActor
    @Test func rexLocalMCPScriptValidatesAndExposesNineTools() async throws {
        let scriptPath = try #require(MCPServerManager.rexLocalMCPScriptPath())
        let cfg = MCPServerConfig(name: "rex-local", command: "/usr/bin/python3", args: [scriptPath])
        let res = await MCPServerManager.shared.validateServer(cfg)
        guard case .valid(let detail) = res else {
            Issue.record("expected rex-local MCP to validate cleanly, got \(res)")
            return
        }
        #expect(detail == "Connected · 9 tools found")
    }
}
