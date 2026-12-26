import Testing
import Foundation
@testable import Context_Dock

// MARK: - Context Dock Chat route authority
//
// Context Dock Chat resolved its own routes and ran them without consulting
// AppAccessPolicy, so a chat scoped to an app the user had granted nothing beyond
// "I know it is installed" could still reach that app's MCP tools. These cover the
// mapping that lets this path ask the question, and the answers it must get.

@MainActor
struct ContextDockChatAuthorityTests {

    /// Every kind that runs something has to name its mechanism, or the gate has nothing to
    /// check and the guard silently lets it through.
    @Test func everyExecutingKindNamesItsMechanism() {
        #expect(ChatRoute.Kind.cli.executionRoute == .cli)
        #expect(ChatRoute.Kind.adapterAction.executionRoute == .adapter)
        #expect(ChatRoute.Kind.menuCommand.executionRoute == .verifiedMenu)
        #expect(ChatRoute.Kind.mcpTool.executionRoute == .mcp)
    }

    /// Skill steers the model and model answers from nothing. Neither executes, so neither
    /// has a mechanism to gate — and both must stay nil rather than borrow one.
    @Test func kindsThatRunNothingHaveNoMechanism() {
        #expect(ChatRoute.Kind.skill.executionRoute == nil)
        #expect(ChatRoute.Kind.model.executionRoute == nil)
    }

    /// The distinction menuOnly exists to draw: a menu command is public and observable, an
    /// MCP tool or an adapter CLI reads state the user never opened for us.
    @Test func menuOnlyPermitsTheMenuAndNothingElse() {
        #expect(AppAccessPolicy.allows(.verifiedMenu, at: .menuOnly))
        #expect(AppAccessPolicy.allows(.appLaunch, at: .menuOnly))
        #expect(AppAccessPolicy.allows(.keyboardShortcut, at: .menuOnly))

        #expect(!AppAccessPolicy.allows(.mcp, at: .menuOnly))
        #expect(!AppAccessPolicy.allows(.adapter, at: .menuOnly))
        #expect(!AppAccessPolicy.allows(.cli, at: .menuOnly))
        #expect(!AppAccessPolicy.allows(.api, at: .menuOnly))
        #expect(!AppAccessPolicy.allows(.automation, at: .menuOnly))
        #expect(!AppAccessPolicy.allows(.axFallback, at: .menuOnly))
    }

    @Test func awarenessPermitsOnlyLaunching() {
        #expect(AppAccessPolicy.allows(.appLaunch, at: .awareness))
        for route: DoraXActionCandidate.ExecutionRoute in
            [.verifiedMenu, .keyboardShortcut, .mcp, .adapter, .cli, .api, .automation, .axFallback]
        {
            #expect(!AppAccessPolicy.allows(route, at: .awareness))
        }
    }

    @Test func adapterPermitsEverything() {
        for route: DoraXActionCandidate.ExecutionRoute in
            [.appLaunch, .verifiedMenu, .keyboardShortcut, .mcp, .adapter, .cli, .api,
             .automation, .axFallback]
        {
            #expect(AppAccessPolicy.allows(route, at: .adapter))
        }
    }

    /// Every kind Context Dock Chat can run maps onto a route the policy actually has an
    /// opinion about. A mechanism the gate does not recognise would be waved through.
    @Test func everyChatRouteMechanismIsGatedAtMenuOnly() {
        let executing: [ChatRoute.Kind] = [.cli, .adapterAction, .menuCommand, .mcpTool]
        for kind in executing {
            let mechanism = try! #require(kind.executionRoute)
            // Nothing is universally allowed at menuOnly except the menu itself; the point
            // is that each one has a defined answer rather than falling off the end.
            let allowed = AppAccessPolicy.allows(mechanism, at: .menuOnly)
            #expect(allowed == (mechanism == .verifiedMenu))
        }
    }

    // MARK: - Outbound menu gating (Issue #68)

    /// Safe menu commands (view, window, navigation) run freely at `.menuOnly`.
    @Test func safeMenuPathAllowedAtMenuOnly() {
        #expect(AppAccessPolicy.allows(.verifiedMenu, at: .menuOnly, menuPath: ["Window", "Minimize"]))
        #expect(AppAccessPolicy.allows(.verifiedMenu, at: .menuOnly, menuPath: ["Edit", "Select All"]))
        #expect(AppAccessPolicy.allows(.verifiedMenu, at: .menuOnly, menuPath: ["View", "Show Toolbar"]))
        #expect(AppAccessPolicy.allows(.verifiedMenu, at: .menuOnly, menuPath: ["History", "Forward"]))
    }

    /// Outbound menu commands (Send, Reply, Forward outside History/Go, Share) are blocked at `.menuOnly`.
    @Test func outboundMenuPathBlockedAtMenuOnly() {
        #expect(!AppAccessPolicy.allows(.verifiedMenu, at: .menuOnly, menuPath: ["Message", "Send"]))
        #expect(!AppAccessPolicy.allows(.verifiedMenu, at: .menuOnly, menuPath: ["Message", "Reply"]))
        #expect(!AppAccessPolicy.allows(.verifiedMenu, at: .menuOnly, menuPath: ["Message", "Forward"]))
        #expect(!AppAccessPolicy.allows(.verifiedMenu, at: .menuOnly, menuPath: ["File", "Share"]))
        #expect(!AppAccessPolicy.allows(.verifiedMenu, at: .menuOnly, menuPath: ["File", "Share…"]))
    }

    /// All menu paths are allowed at `.adapter`, including outbound ones.
    @Test func outboundMenuPathAllowedAtAdapter() {
        #expect(AppAccessPolicy.allows(.verifiedMenu, at: .adapter, menuPath: ["Message", "Send"]))
        #expect(AppAccessPolicy.allows(.verifiedMenu, at: .adapter, menuPath: ["Message", "Reply"]))
        #expect(AppAccessPolicy.allows(.verifiedMenu, at: .adapter, menuPath: ["File", "Share"]))
    }

    /// An empty path falls back to the route-only answer (no spurious block).
    @Test func emptyMenuPathDoesNotBlock() {
        #expect(AppAccessPolicy.allows(.verifiedMenu, at: .menuOnly, menuPath: []))
    }

    /// The explanation names the outbound block when a path triggers it.
    @Test func explanationNamesOutboundBlock() {
        let msg = AppAccessPolicy.explanation(
            for: "Mail", level: .menuOnly, wantedRead: false, menuPath: ["Message", "Send"])
        #expect(msg.contains("sends something to another person"))
    }

    @Test func mcpWritesRequireExactActionApproval() {
        let write = ChatRoute(
            id: "mcp:reminders.create", kind: .mcpTool,
            title: "Create Reminder", payload: "reminders\u{1}create",
            appName: "Reminders", bundleId: "com.apple.reminders",
            isReadOnly: false)
        #expect(ChatRouteResolver.executionApproval(for: write) == .ask)
    }

    @Test func mcpReadsRemainUnattended() {
        let read = ChatRoute(
            id: "mcp:reminders.list", kind: .mcpTool,
            title: "List Reminders", payload: "reminders\u{1}list",
            appName: "Reminders", bundleId: "com.apple.reminders",
            isReadOnly: true)
        #expect(
            ChatRouteResolver.executionApproval(for: read)
                == .granted(.accessPolicy))
    }

    @Test func adapterWritesKeepTheirOwnConsentGate() {
        let write = ChatRoute(
            id: "action:create", kind: .adapterAction,
            title: "Create Item", payload: "create",
            appName: "Example", bundleId: "com.example.app",
            isReadOnly: false)
        #expect(
            ChatRouteResolver.executionApproval(for: write)
                == .granted(.accessPolicy))
        #expect(
            !GeneralAIActionExecutor.suppressesAdapterPrompt(
                ChatRouteResolver.executionApproval(for: write)))
    }

    @Test func arbitraryBundleDoesNotGetAdapterLevelFromGlobalCapabilities() {
        let arbitraryBundle = "com.example.issue572.nonexistent"
        // Confirm the test exercises the real hazard: global capabilities are present.
        #expect(!CapabilityRegistry.shared.capabilities(for: arbitraryBundle).isEmpty)
        #expect(!CapabilityRegistry.shared.hasAppScopedCapabilities(for: arbitraryBundle))
        #expect(!CapabilityRegistry.shared.hasAppScopedCapabilities(for: ""))
        #expect(!DockCore.hasAppAdapterOrCapability(for: arbitraryBundle))
        #expect(AppAccessPolicy.level(for: arbitraryBundle) == .awareness)
        #expect(AppAccessPolicy.level(for: arbitraryBundle, chatGranted: [arbitraryBundle]) == .menuOnly)
    }

    @Test func bundleScopedCapabilityGrantsAdapterLevel() {
        let bundleID = "com.example.issue572.scoped"
        let capabilityID = "test.issue572.scopedAction"
        let registry = CapabilityRegistry.shared
        registry.register(
            AICapability(
                id: capabilityID,
                title: "Issue 572 Test Action",
                appBundleID: bundleID,
                inputSchema: AICapabilityInputSchema(fields: []),
                riskLevel: .low,
                executor: { _ in AICapabilityExecutionResult(success: true, output: "") }
            )
        )
        defer { registry.removeCapability(id: capabilityID) }

        #expect(registry.hasAppScopedCapabilities(for: bundleID))
        #expect(DockCore.hasAppAdapterOrCapability(for: bundleID))
        #expect(AppAccessPolicy.level(for: bundleID) == .adapter)
    }
}
