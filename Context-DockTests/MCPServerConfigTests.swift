import Testing
@testable import Context_Dock

@Suite("MCPServerConfig")
struct MCPServerConfigTests {

    // MARK: - Migration decode

    @Test func decodesLegacyTransportStringAsStdio() throws {
        let json = """
        [{"id":"11111111-1111-1111-1111-111111111111","name":"test",
          "command":"npx","args":[],"transport":"stdio","bundleIds":[]}]
        """.data(using: .utf8)!
        let configs = try JSONDecoder().decode([MCPServerConfig].self, from: json)
        #expect(configs[0].transportKind == .stdio)
        #expect(configs[0].url == "")
        #expect(configs[0].hasCustomToken == false)
        #expect(configs[0].isEnabled == true)
    }

    @Test func decodesHttpSSETransportKind() throws {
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

    @Test func roundTripsNewFields() throws {
        var config = MCPServerConfig(name: "test", command: "npx", args: ["tsx"])
        config.transportKind = .stdio
        config.url = ""
        config.hasCustomToken = false
        config.isEnabled = false
        let data = try JSONEncoder().encode([config])
        let decoded = try JSONDecoder().decode([MCPServerConfig].self, from: data)
        #expect(decoded[0].isEnabled == false)
        #expect(decoded[0].transportKind == .stdio)
    }

    // MARK: - Validation rejects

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
}
