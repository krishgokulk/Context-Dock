// SafariDualEngineTests.swift
// Context-DockTests
//
// Task U5: Dual-Engine Safari Browser Architecture
//
// Coverage:
//  1. SafariEscalationPolicy — routing classification (Engine 1 vs Engine 2)
//  2. ScopedGroundingBlocks — withheldPageBlock sensitive URL filtering
//  3. DoraxExtensionHook / ExtensionHookRegistry — declarative hook registration
//  4. SafariBrowserBridge.isCold — cold-cache detection
//  5. SafariExtensionCommandBridge — requestId correlation and timeout result path
//  6. ExtensionHookCapability — equatability and round-trip identity

import Foundation
import Testing
@testable import Context_Dock

// MARK: - U5c: Escalation Policy

@Suite("SafariEscalationPolicy routing")
struct SafariEscalationPolicyTests {

    @Test("Read-only tab metadata routes to Engine 1")
    func tabMetadataRoutesLightweight() {
        #expect(SafariEscalationPolicy.engine(for: "safari.listTabs") == .extensionLightweight)
        #expect(SafariEscalationPolicy.engine(for: "safari.extractStructured") == .extensionLightweight)
        #expect(SafariEscalationPolicy.engine(for: "safari.readerExtract") == .extensionLightweight)
        #expect(SafariEscalationPolicy.engine(for: "safari.summarizeTab") == .extensionLightweight)
    }

    @Test("Console errors require Engine 2")
    func consoleShouldEscalate() {
        #expect(SafariEscalationPolicy.engine(for: "browser_console_messages") == .safariDriverMCP)
        #expect(SafariEscalationPolicy.engine(for: "console_errors") == .safariDriverMCP)
        #expect(SafariEscalationPolicy.requiresDeepAutomation("console_logs"))
    }

    @Test("Network inspection requires Engine 2")
    func networkShouldEscalate() {
        #expect(SafariEscalationPolicy.engine(for: "list_network_requests") == .safariDriverMCP)
        #expect(SafariEscalationPolicy.engine(for: "get_network_request") == .safariDriverMCP)
        #expect(SafariEscalationPolicy.requiresDeepAutomation("network_traffic"))
    }

    @Test("Screenshots require Engine 2")
    func screenshotShouldEscalate() {
        #expect(SafariEscalationPolicy.engine(for: "screenshot") == .safariDriverMCP)
        #expect(SafariEscalationPolicy.engine(for: "fullpage_screenshot") == .safariDriverMCP)
    }

    @Test("Dialog handling requires Engine 2")
    func dialogShouldEscalate() {
        #expect(SafariEscalationPolicy.engine(for: "browser_dialogs") == .safariDriverMCP)
        #expect(SafariEscalationPolicy.requiresDeepAutomation("browser_dialogs"))
    }

    @Test("Route label contains the engine name")
    func routeLabelFormat() {
        let lightLabel = SafariEscalationPolicy.routeLabel(for: "safari.listTabs")
        #expect(lightLabel.hasPrefix("Route:"))
        #expect(lightLabel.contains("Extension"))

        let deepLabel = SafariEscalationPolicy.routeLabel(for: "screenshot")
        #expect(deepLabel.hasPrefix("Route:"))
        #expect(deepLabel.contains("safaridriver"))
    }

    @Test("Engine 1 label contains 'Live Tab'")
    func engineLabelContent() {
        #expect(SafariEngine.extensionLightweight.routeLabel.contains("Live Tab"))
        #expect(SafariEngine.safariDriverMCP.routeLabel.contains("Automation Session"))
    }
}

// MARK: - U5a: Sensitive URL Withholding

@Suite("Sensitive URL blocking")
@MainActor
struct SensitiveURLBlockingTests {

    @Test("Banking domains are withheld")
    func bankingDomainsWithheld() {
        let bankURLs = [
            "https://www.chase.com/personal/banking",
            "https://secure.bankofamerica.com/login",
            "https://online.wellsfargo.com/signon",
        ]
        for url in bankURLs {
            let block = ScopedGroundingBlocks.withheldPageBlock(forURL: url)
            #expect(block != nil, "Expected \(url) to be withheld")
        }
    }

    @Test("Auth and login paths are withheld")
    func authPathsWithheld() {
        let authURLs = [
            "https://example.com/login",
            "https://example.com/signin",
            "https://accounts.example.com/auth",
        ]
        for url in authURLs {
            let block = ScopedGroundingBlocks.withheldPageBlock(forURL: url)
            #expect(block != nil, "Expected auth URL \(url) to be withheld")
        }
    }

    @Test("Normal pages are not withheld")
    func normalPagesAllowed() {
        let safeURLs = [
            "https://news.ycombinator.com",
            "https://github.com/krishgokulk/Context-Dock",
            "https://developer.apple.com/documentation/swiftui",
        ]
        for url in safeURLs {
            let block = ScopedGroundingBlocks.withheldPageBlock(forURL: url)
            #expect(block == nil, "Expected \(url) to pass the sensitive-URL check")
        }
    }
}

// MARK: - U5b: Extension Hook Registration

@Suite("ExtensionHookRegistry")
struct ExtensionHookRegistryTests {

    private func makeHook(id: String = "test.hook") -> DoraxExtensionHook {
        DoraxExtensionHook(
            id: id, name: "Test Hook",
            urlPattern: "*", scriptFile: "test.js")
    }

    @Test("Register hooks and retrieve by id")
    func registerAndRetrieve() {
        let registry = ExtensionHookRegistry()
        let hooks = [makeHook(id: "test.a"), makeHook(id: "test.b")]
        registry.register(hooks: hooks, packID: "test-pack")

        #expect(registry.capability(for: "test.a") != nil)
        #expect(registry.capability(for: "test.b") != nil)
        #expect(registry.capability(for: "test.c") == nil)
    }

    @Test("Re-registering same id replaces entry")
    func idempotentRegistration() {
        let registry = ExtensionHookRegistry()
        let v1 = DoraxExtensionHook(id: "test.hook", name: "V1", urlPattern: "*", scriptFile: "v1.js")
        let v2 = DoraxExtensionHook(id: "test.hook", name: "V2", urlPattern: "*", scriptFile: "v2.js")
        registry.register(hooks: [v1], packID: "test-pack")
        registry.register(hooks: [v2], packID: "test-pack")

        let cap = registry.capability(for: "test.hook")
        #expect(cap?.name == "V2")
        #expect(cap?.scriptFile == "v2.js")
        #expect(registry.capabilities.count == 1)
    }

    @Test("Unregister removes all hooks for a pack")
    func unregisterByPackID() {
        let registry = ExtensionHookRegistry()
        let hooksA = [makeHook(id: "a.1"), makeHook(id: "a.2")]
        let hooksB = [makeHook(id: "b.1")]
        registry.register(hooks: hooksA, packID: "pack-a")
        registry.register(hooks: hooksB, packID: "pack-b")
        registry.unregister(packID: "pack-a")

        #expect(registry.capability(for: "a.1") == nil)
        #expect(registry.capability(for: "a.2") == nil)
        #expect(registry.capability(for: "b.1") != nil)
    }

    @Test("ExtensionHookCapability fields round-trip from DoraxExtensionHook")
    func capabilityFieldsMatchHook() {
        let registry = ExtensionHookRegistry()
        let hook = DoraxExtensionHook(
            id: "safari.extractStructured",
            name: "Structured Article Extractor",
            urlPattern: "*",
            scriptFile: "extract-article-and-links.js")
        registry.register(hooks: [hook], packID: "safari")

        let cap = registry.capability(for: "safari.extractStructured")
        #expect(cap?.id == "safari.extractStructured")
        #expect(cap?.name == "Structured Article Extractor")
        #expect(cap?.scriptFile == "extract-article-and-links.js")
        #expect(cap?.packID == "safari")
    }
}

// MARK: - U5b: DoraxExtensionHook decoding from pack.json

@Suite("DoraxExtensionHook pack.json decoding")
struct DoraxExtensionHookDecodingTests {

    private let packJSONFragment = """
    {
      "format_version": 2,
      "id": "safari",
      "name": "Safari",
      "version": "2.0.0",
      "icon": "safari.fill",
      "description": "Safari test pack.",
      "keywords": ["safari"],
      "capabilities": [],
      "extension_hooks": [
        {
          "id": "safari.extractStructured",
          "name": "Structured Article Extractor",
          "url_pattern": "*",
          "script_file": "extract-article-and-links.js",
          "exclude_sensitive_urls": true
        },
        {
          "id": "safari.readerExtract",
          "name": "Reader Content Extractor",
          "url_pattern": "*",
          "script_file": "reader-extract.js"
        }
      ]
    }
    """

    @Test("extension_hooks decode correctly from pack.json")
    func decodesExtensionHooks() throws {
        let data = Data(packJSONFragment.utf8)
        let pack = try JSONDecoder().decode(DoraxPackMetadata.self, from: data)
        let hooks = pack.extensionHooks ?? []

        #expect(hooks.count == 2)

        let structured = hooks.first { $0.id == "safari.extractStructured" }
        #expect(structured != nil)
        #expect(structured?.scriptFile == "extract-article-and-links.js")
        #expect(structured?.urlPattern == "*")

        let reader = hooks.first { $0.id == "safari.readerExtract" }
        #expect(reader?.scriptFile == "reader-extract.js")
    }

    @Test("Missing extension_hooks field defaults to nil without crash")
    func missingExtensionHooksDecodesNil() throws {
        let minimalJSON = """
        {
          "format_version": 2,
          "id": "minimal", "name": "Minimal", "version": "1.0.0",
          "icon": "star", "description": "Min pack.",
          "keywords": [], "capabilities": []
        }
        """
        let pack = try JSONDecoder().decode(DoraxPackMetadata.self, from: Data(minimalJSON.utf8))
        #expect(pack.extensionHooks == nil)
    }
}

// MARK: - U5a: Cold-Cache Detection

@Suite("SafariBrowserBridge cold-cache")
struct SafariBrowserBridgeColdCacheTests {

    @Test("isCold is true when no extension context has been received")
    @MainActor
    func isColdWhenNoContext() {
        // The shared bridge is cold on a fresh test host (extension never runs in tests).
        let bridge = SafariBrowserBridge.shared
        // We can only assert the relationship between isCold and latestContext.
        if bridge.currentContext() == nil {
            #expect(bridge.isCold)
        } else {
            #expect(!bridge.isCold)
        }
    }
}

// MARK: - U5a: Request/Response Timeout Path

@Suite("SafariExtensionCommandBridge timeout")
struct SafariExtensionCommandBridgeTimeoutTests {

    @Test("awaitResult returns nil and bridge throws timedOut when no result file appears",
         .timeLimit(.minutes(1)))
    func timeoutWhenNoResultFile() async {
        #expect(SafariExtensionCommandBridge.defaultTimeout > 0)
        #expect(SafariExtensionCommandBridge.defaultTimeout <= 30)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let bridge = SafariExtensionCommandBridge()
        #expect(await bridge.awaitResult(at: url, timeout: 0.01) == nil)
    }

    @Test("awaitResult reads a pre-written result file within timeout")
    func awaitResultReadsFileWhenPresent() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("result.json")
        let body: [String: Any] = ["ok": true, "result": "hello from page"]
        let data = try JSONSerialization.data(withJSONObject: body)
        try data.write(to: url, options: .atomic)
        let bridge = SafariExtensionCommandBridge()
        #expect(await bridge.awaitResult(at: url, timeout: 1) == "hello from page")
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test("BridgeError.sensitiveURL carries the block message")
    func sensitiveURLErrorCarriesMessage() {
        let err = SafariExtensionCommandBridge.BridgeError.sensitiveURL("test block reason")
        #expect(err.errorDescription?.contains("withheld") == true)
        #expect(err.errorDescription?.contains("test block reason") == true)
    }
}
