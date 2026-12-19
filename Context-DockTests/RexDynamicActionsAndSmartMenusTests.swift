// Context-DockTests/RexDynamicActionsAndSmartMenusTests.swift
// Context-DockTests
//
// Offline swift-testing suite covering:
// 1. Dynamic Pack Action Catalogs (`DoraxDynamicActionStore`: visibility, ranking, argv security, caching, forms)
// 2. Shadow Menu Deduplication (`FrontmostMenuMatcher.excludingShadowedPaths`)
// 3. Intelligent Available vs. Grayed-Out Menu Engine (`MenuAvailabilityEvaluator`)
// 4. First-party `Packs/Rex.doraxpack` validation + offline fixture execution of `commands/catalog.py`

import ApplicationServices
import Foundation
import Testing
@testable import Context_Dock

@Suite("Dynamic Pack Actions & Smart Menus")
struct RexDynamicActionsAndSmartMenusTests {

    @MainActor
    private func waitForCatalog(
        _ store: DoraxDynamicActionStore,
        packID: String,
        expected: [DoraxDynamicAction],
        timeout: Duration = .seconds(2)
    ) async {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if store.actions(forPackID: packID) == expected { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(store.actions(forPackID: packID) == expected)
    }

    @MainActor
    private func waitForFile(_ url: URL, timeout: Duration = .seconds(2)) async {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if FileManager.default.fileExists(atPath: url.path) { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(FileManager.default.fileExists(atPath: url.path))
    }

    private func writeCatalog(_ actionsJSON: String, to folderURL: URL) throws {
        let commands = folderURL.appendingPathComponent("commands", isDirectory: true)
        try FileManager.default.createDirectory(at: commands, withIntermediateDirectories: true)
        try "#!/bin/sh\nprintf '%s' '\(actionsJSON)'\n"
            .write(to: commands.appendingPathComponent("catalog.sh"), atomically: true, encoding: .utf8)
    }

    private func makeRexPack(folderURL: URL = URL(fileURLWithPath: "/tmp/rex.doraxpack")) -> DoraxPackV2 {
        let meta = DoraxPackMetadata(
            formatVersion: 2,
            schemaVersion: 3,
            id: "rex",
            name: "Rex",
            version: "3.0.0",
            icon: "terminal.fill",
            description: "Rex headless pack",
            bundleId: "com.superlogical.rex",
            keywords: ["rex", "terminal", "session", "pane"],
            capabilities: [],
            cliTools: [DoraxCLITool(name: "rex", binary: "rex", description: "Rex CLI")],
            scope: DoraxPackScope(surfaces: ["global", "appPet"], apps: ["com.superlogical.rex"], domains: []),
            actionCatalogs: [DoraxPackActionCatalog(id: "rex-live", script: "commands/catalog.py")],
            menuPreconditions: [
                DoraxMenuPrecondition(menuMatch: "Split", requires: "window", reason: "No open Rex window"),
                DoraxMenuPrecondition(menuMatch: "Copy", requires: "selection", reason: "Select text first"),
            ])
        return DoraxPackV2(
            metadata: meta,
            agentInstructions: nil,
            modes: [],
            skills: [],
            scripts: [],
            pageScripts: [],
            folderURL: folderURL)
    }

    private func makeMenuItem(
        title: String,
        path: [String],
        isEnabled: Bool = true,
        hasLiveAvailability: Bool = true,
        shortcutChar: String? = nil,
        shortcutModifiers: Int = 0
    ) -> AXMenuItem {
        AXMenuItem(
            title: title,
            path: path,
            isEnabled: isEnabled,
            element: AXUIElementCreateSystemWide(),
            children: [],
            sourcePID: 123,
            sourceAppName: "Rex",
            hasLiveAvailability: hasLiveAvailability,
            shortcutChar: shortcutChar,
            shortcutModifiers: shortcutModifiers)
    }

    // MARK: - 1. Dynamic Action Store: Visibility, Ranking & Argv Security

    @Test("Global actions surface when another app is frontmost; contextual needs frontmost or prefix; paletteOnly stays out of Global")
    @MainActor
    func visibilityFilteringAcrossFrontmostAndBackground() {
        let store = DoraxDynamicActionStore(persistToDisk: false)
        let pack = makeRexPack()
        let actions: [DoraxDynamicAction] = [
            DoraxDynamicAction(
                id: "rex.lua.antigravity",
                title: "Open Antigravity Tab",
                subtitle: "Rex · Agents (init.lua)",
                category: "Agents",
                keywords: ["agy", "antigravity", "tab", "rex"],
                visibility: .global,
                enabled: true,
                runArgv: ["rex", "do", "antigravity"]),
            DoraxDynamicAction(
                id: "rex.client.pane.split.right",
                title: "Split Pane Right",
                subtitle: "Rex · Pane",
                category: "Pane",
                keywords: ["split", "pane", "right", "rex"],
                visibility: .contextual,
                enabled: true,
                shadowsMenuPaths: ["Pane > Split Pane Right"],
                runArgv: ["rex", "do", "pane.split.right"]),
            DoraxDynamicAction(
                id: "rex.client.settings.theme",
                title: "Theme Font Ligatures",
                subtitle: "Rex · Settings",
                category: "Settings",
                keywords: ["settings", "ligatures", "font"],
                visibility: .paletteOnly,
                enabled: true,
                runArgv: ["rex", "do", "settings.ligatures"]),
        ]
        store.setActions(actions, forPackID: pack.id)

        // Safari is frontmost (Global Context): "open antigravity tab" finds global init.lua action!
        let globalAntigravity = store.matchingActions(
            query: "open antigravity tab",
            frontmostBundleID: "com.apple.Safari",
            isGlobalContext: true,
            packs: [pack])
        #expect(globalAntigravity.map(\.action.id) == ["rex.lua.antigravity"])
        #expect(globalAntigravity.first?.isContextual == false)

        // Safari is frontmost: bare "split" does NOT leak contextual Rex pane action into Global Context
        let bareGlobalSplit = store.matchingActions(
            query: "split",
            frontmostBundleID: "com.apple.Safari",
            isGlobalContext: true,
            packs: [pack])
        #expect(bareGlobalSplit.isEmpty)

        // Safari is frontmost: prefixed "rex split" DOES find contextual Rex action from Global Context!
        let prefixedGlobalSplit = store.matchingActions(
            query: "rex split",
            frontmostBundleID: "com.apple.Safari",
            isGlobalContext: true,
            packs: [pack])
        #expect(prefixedGlobalSplit.map(\.action.id) == ["rex.client.pane.split.right"])

        // Safari is frontmost: paletteOnly Settings never leaks into Global Context even with "rex" prefix
        let globalPaletteOnly = store.matchingActions(
            query: "rex ligatures",
            frontmostBundleID: "com.apple.Safari",
            isGlobalContext: true,
            packs: [pack])
        #expect(globalPaletteOnly.isEmpty)

        // Rex IS frontmost (App Scope): typing "ligatures" DOES find paletteOnly Setting!
        let frontmostPaletteOnly = store.matchingActions(
            query: "ligatures",
            frontmostBundleID: "com.superlogical.rex",
            isGlobalContext: false,
            packs: [pack])
        #expect(frontmostPaletteOnly.map(\.action.id) == ["rex.client.settings.theme"])
    }

    @Test("Enabled dynamic actions always outrank disabled ones")
    @MainActor
    func enabledActionsRankAboveDisabled() {
        let store = DoraxDynamicActionStore(persistToDisk: false)
        let pack = makeRexPack()
        store.setActions([
            DoraxDynamicAction(
                id: "rex.client.session.next",
                title: "Next Session",
                visibility: .contextual,
                enabled: false,
                disabledReason: "Only 1 session open",
                runArgv: ["rex", "do", "session.next"]),
            DoraxDynamicAction(
                id: "rex.client.session.new",
                title: "New Session",
                visibility: .global,
                enabled: true,
                runArgv: ["rex", "do", "session.new"]),
        ], forPackID: pack.id)

        let matches = store.matchingActions(
            query: "session",
            frontmostBundleID: "com.superlogical.rex",
            isGlobalContext: false,
            packs: [pack])
        #expect(matches.count == 2)
        #expect(matches[0].action.id == "rex.client.session.new")
        #expect(matches[1].action.id == "rex.client.session.next")
        #expect(matches[1].statusBadge == "Only 1 session open")
    }

    @Test("Strict argv validator allows declared cli_tools and blocks undeclared or shell-injected binaries")
    func strictArgvValidation() {
        let pack = makeRexPack()

        let allowed = DoraxDynamicActionStore.validateArgv(
            ["/Users/test/.local/bin/rex", "do", "antigravity"],
            in: pack,
            isExecutable: { _ in true })
        if case .success(let spec) = allowed {
            #expect(spec.executable == "/Users/test/.local/bin/rex")
            #expect(spec.arguments == ["do", "antigravity"])
        } else {
            Issue.record("Expected declared rex binary to be allowed")
        }

        let blockedBinary = DoraxDynamicActionStore.validateArgv(["rm", "-rf", "/"], in: pack)
        if case .failure(let err) = blockedBinary {
            #expect(err.kind == .blocked)
        } else {
            Issue.record("Expected undeclared binary to be blocked")
        }

        let blockedInjection = DoraxDynamicActionStore.validateArgv(["rex;whoami"], in: pack)
        if case .failure(let err) = blockedInjection {
            #expect(err.kind == .blocked)
        } else {
            Issue.record("Expected shell metacharacters in executable to be blocked")
        }
    }

    @Test("Parameterized dynamic action synthesizes typed DoraxFormField inputs")
    @MainActor
    func transientFormCommandSynthesis() {
        let pack = makeRexPack()
        let action = DoraxDynamicAction(
            id: "rex.client.pane.split",
            title: "Split Pane",
            args: [
                DoraxDynamicActionArg(
                    id: "direction",
                    title: "Direction",
                    type: "select",
                    required: true,
                    options: ["left", "right", "up", "down"]),
                DoraxDynamicActionArg(
                    id: "index",
                    title: "Index",
                    type: "integer",
                    required: false),
            ],
            runArgv: ["rex", "do", "pane.split"])
        let bound = DoraxBoundDynamicAction(
            pack: pack, action: action, sectionTitle: "Rex", isContextual: true, score: 500)

        #expect(action.hasRequiredArgs == true)
        let formCmd = DoraxDynamicActionStore.transientFormCommand(for: bound)
        #expect(formCmd.mode == .form)
        #expect(formCmd.id == "dyn-form-rex.client.pane.split")
        #expect(formCmd.formFields?.count == 2)
        #expect(formCmd.formFields?[0].type == "select")
        #expect(formCmd.formFields?[0].options == ["left", "right", "up", "down"])
        #expect(formCmd.formFields?[1].type == "number")
    }

    // MARK: - 2. Shadow Menu Deduplication

    @Test("Shadowed menu paths remove duplicate raw AX menus while keeping unshadowed items")
    func shadowMenuDeduplication() {
        let items = [
            makeMenuItem(title: "Split Pane Right", path: ["Pane", "Split Pane Right"]),
            makeMenuItem(title: "New Tab", path: ["Rex", "File", "New Tab"]),
            makeMenuItem(title: "Settings…", path: ["Rex", "Settings…"]),
            makeMenuItem(title: "Export Transcript…", path: ["File", "Export Transcript…"]),
        ]
        let shadowed: Set<String> = [
            "Pane > Split Pane Right",
            "File ▸ New Tab",
            "Rex > Settings",
        ]

        let remaining = FrontmostMenuMatcher.excludingShadowedPaths(items, shadowedPaths: shadowed)
        #expect(remaining.map(\.title) == ["Export Transcript…"])
    }

    // MARK: - 3. Intelligent Available vs. Grayed-Out Menu Engine

    @Test("MenuAvailabilityEvaluator handles closed apps, pack preconditions, live AX probe, and selection guards")
    func menuAvailabilityEvaluatorSignals() {
        let pack = makeRexPack()
        let rules = pack.metadata.menuPreconditions ?? []

        // Closed app -> needsLaunch
        let closedCtx = MenuAvailabilityContext(
            bundleID: "com.superlogical.rex", appName: "Rex",
            isAppRunning: false, hasSelection: false, hasOpenWindow: false, isEditableFocus: false)
        let newTab = makeMenuItem(title: "New Tab", path: ["File", "New Tab"], isEnabled: true, hasLiveAvailability: false)
        #expect(MenuAvailabilityEvaluator.evaluate(item: newTab, context: closedCtx) == .needsLaunch(appName: "Rex"))

        // Running with 0 open windows + pack rule -> unavailable("No open Rex window")
        let noWindowCtx = MenuAvailabilityContext(
            bundleID: "com.superlogical.rex", appName: "Rex",
            isAppRunning: true, hasSelection: false, hasOpenWindow: false, isEditableFocus: false)
        let splitMenu = makeMenuItem(title: "Split Pane Right", path: ["Pane", "Split Pane Right"], isEnabled: true)
        #expect(
            MenuAvailabilityEvaluator.evaluate(item: splitMenu, context: noWindowCtx, packPreconditions: rules)
                == .unavailable(reason: "No open Rex window"))

        // Cached "Copy" without selection -> unavailable("Needs selection"); with selection -> runnable
        let noSelCtx = MenuAvailabilityContext(
            bundleID: "com.apple.TextEdit", appName: "TextEdit",
            isAppRunning: true, hasSelection: false, hasOpenWindow: true, isEditableFocus: true)
        let copyCached = makeMenuItem(title: "Copy", path: ["Edit", "Copy"], isEnabled: true, hasLiveAvailability: false)
        #expect(
            MenuAvailabilityEvaluator.evaluate(item: copyCached, context: noSelCtx)
                == .unavailable(reason: "Needs selection"))

        var withSelCtx = noSelCtx
        withSelCtx.hasSelection = true
        #expect(
            MenuAvailabilityEvaluator.evaluate(item: copyCached, context: withSelCtx).isRunnableNow == true)

        // Targeted live AX probe overrides stale cached enabled=true
        #expect(
            MenuAvailabilityEvaluator.evaluate(item: copyCached, context: withSelCtx, liveProbeEnabled: false)
                == .unavailable(reason: "Unavailable now"))
        #expect(
            MenuAvailabilityEvaluator.evaluate(item: copyCached, context: withSelCtx, liveProbeEnabled: true)
                == .available)
    }

    @Test("partitionByAvailability keeps runnable rows ahead of unavailable rows while preserving relative order")
    func partitionByAvailabilityPreservesOrder() {
        let rows = [
            ("Cut", ActionAvailability.unavailable(reason: "Needs selection")),
            ("New Tab", ActionAvailability.available),
            ("Copy", ActionAvailability.unavailable(reason: "Needs selection")),
            ("Open File", ActionAvailability.available),
        ]
        let ordered = MenuAvailabilityEvaluator.partitionByAvailability(rows) { $0.1 }
        #expect(ordered.map(\.0) == ["New Tab", "Open File", "Cut", "Copy"])
    }

    // MARK: - 4. First-Party Packs/Rex.doraxpack Validation & Offline Fixture Test

    @Test("Packs/Rex.doraxpack loads cleanly, validates with zero errors, and runs catalog.py on offline fixtures")
    @MainActor
    func rexPackLoadsValidatesAndRunsOfflineFixtures() throws {
        let packsDir = try #require(FirstPartyPacks.resolvePacksDirectory())
        let rexFolder = packsDir.appendingPathComponent("Rex.doraxpack", isDirectory: true)
        let pack = try DoraxPackV2Loader.load(from: rexFolder)

        #expect(pack.id == "rex")
        #expect(pack.metadata.isV3 == true)
        #expect(pack.metadata.actionCatalogs?.count == 1)
        #expect((pack.metadata.menuPreconditions ?? []).isEmpty == false)

        let diagnostics = DoraxPackV3Validator.validate(pack)
        let errors = diagnostics.filter { $0.severity == .error }
        #expect(errors.isEmpty, "Unexpected validation errors: \(errors)")

        // Run catalog.py against deterministic offline JSON fixtures
        let fixtureDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("dorax-rex-fixture-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: fixtureDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: fixtureDir) }

        try """
        {"actions":[
          {"name":"antigravity","kind":"lua","title":"Open Antigravity Tab","category":"Agents","keywords":"agy antigravity","source":"init.lua:58"}
        ]}
        """.write(to: fixtureDir.appendingPathComponent("server_actions.json"), atomically: true, encoding: .utf8)

        try """
        {"clients":[{"client_id":"client:test-app","info":{"kind":"app","name":"Rex"}}]}
        """.write(to: fixtureDir.appendingPathComponent("clients.json"), atomically: true, encoding: .utf8)

        try """
        {"sessions":[{"session_id":"session:s1","label":"crisp-moor"}]}
        """.write(to: fixtureDir.appendingPathComponent("sessions.json"), atomically: true, encoding: .utf8)

        try """
        {"actions":[
          {"name":"pane.split.right","kind":"client","title":"Split Pane Right","category":"Pane","keywords":"split right"},
          {"name":"session.next","kind":"client","title":"Next Session","category":"Session","keywords":"next"},
          {"name":"client.settings.theme","kind":"client","title":"Theme Accent","category":"Settings","keywords":"theme"}
        ]}
        """.write(to: fixtureDir.appendingPathComponent("client_actions.json"), atomically: true, encoding: .utf8)

        let catalogScript = rexFolder.appendingPathComponent("commands/catalog.py").path
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        proc.arguments = [catalogScript]
        var env = ProcessInfo.processInfo.environment
        env["DORAX_REX_FIXTURE_DIR"] = fixtureDir.path
        proc.environment = env
        let pipe = Pipe()
        proc.standardOutput = pipe
        try proc.run()
        proc.waitUntilExit()
        #expect(proc.terminationStatus == 0)

        let outData = pipe.fileHandleForReading.readDataToEndOfFile()
        let outText = String(decoding: outData, as: UTF8.self)
        let parsed = try #require(DoraxDynamicActionStore.parseCatalogJSON(outText))

        let agy = try #require(parsed.first { $0.id == "rex.lua.antigravity" })
        #expect(agy.title == "Open Antigravity Tab")
        #expect(agy.visibility == .global)
        #expect(agy.runArgv == ["rex", "do", "-s", "session:s1", "antigravity"])

        let sess = try #require(parsed.first { $0.id == "rex.session.session:s1" })
        #expect(sess.title == "Switch to Session: crisp-moor")
        #expect(sess.visibility == .global)

        let split = try #require(parsed.first { $0.id == "rex.client.pane.split.right" })
        #expect(split.visibility == .contextual)
        #expect(split.shadowsMenuPaths.contains("Pane > Split Pane Right"))

        let nextSess = try #require(parsed.first { $0.id == "rex.client.session.next" })
        #expect(nextSess.enabled == false)
        #expect(nextSess.disabledReason == "Only 1 session open")

        let setting = try #require(parsed.first { $0.id == "rex.client.client.settings.theme" })
        #expect(setting.visibility == .paletteOnly)
    }

    @Test("Per-action visibility overrides promote contextual commands to Global and hiding removes them")
    @MainActor
    func visibilityOverrideAndHiding() {
        let store = DoraxDynamicActionStore(persistToDisk: false)
        let pack = makeRexPack()
        let splitRight = DoraxDynamicAction(
            id: "rex.client.pane.split.right",
            title: "Split Pane Right",
            category: "Pane",
            keywords: ["split", "right"],
            visibility: .contextual,
            enabled: true,
            shadowsMenuPaths: ["Pane > Split Pane Right"],
            runArgv: ["rex", "do", "pane.split.right"])
        store.setActions([splitRight], forPackID: pack.id)
        #expect(store.shadowedMenuPaths(for: pack.metadata.bundleId ?? "", packs: [pack]) == ["pane > split pane right"])

        // Initially contextual: does NOT match bare "split" when Safari is frontmost
        #expect(store.matchingActions(
            query: "split", frontmostBundleID: "com.apple.Safari",
            isGlobalContext: true, packs: [pack]).isEmpty)

        // Promote to Global from Settings -> now appears in bare Global Context!
        store.setVisibilityOverride(.global, for: splitRight.id, packID: pack.id)
        #expect(store.effectiveVisibility(for: splitRight, packID: pack.id) == .global)
        let promoted = store.matchingActions(
            query: "split", frontmostBundleID: "com.apple.Safari",
            isGlobalContext: true, packs: [pack])
        #expect(promoted.map(\.action.id) == [splitRight.id])

        // Per-bundle Settings inspector lookup sees the action
        #expect(store.actions(forBundleID: "com.superlogical.rex", packs: [pack]).count == 1)

        // Hide action -> suppressed from both Global Context and App Scope
        store.setActionHidden(true, for: splitRight.id, packID: pack.id)
        #expect(store.shadowedMenuPaths(for: pack.metadata.bundleId ?? "", packs: [pack]).isEmpty)
        #expect(store.matchingActions(
            query: "split", frontmostBundleID: "com.superlogical.rex",
            isGlobalContext: false, packs: [pack]).isEmpty)
        #expect(store.matchingActions(
            query: "split", frontmostBundleID: "com.apple.Safari",
            isGlobalContext: true, packs: [pack]).isEmpty)
        store.setActionHidden(false, for: splitRight.id, packID: pack.id)
        #expect(store.shadowedMenuPaths(for: pack.metadata.bundleId ?? "", packs: [pack]) == ["pane > split pane right"])
    }

    @Test("Catalog refresh replaces successful empty results and preserves the last good catalog on failure")
    @MainActor
    func catalogRefreshLifecycle() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("dorax-catalog-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let actionJSON = "[{\"id\":\"rex.test\",\"title\":\"Test Action\",\"visibility\":\"global\",\"enabled\":true}]"
        try writeCatalog(actionJSON, to: root)
        let metadata = DoraxPackMetadata(
            formatVersion: 2, schemaVersion: 3, id: "rex", name: "Rex", version: "3.0.0",
            icon: "terminal.fill", description: "Rex", bundleId: "com.superlogical.rex",
            scope: DoraxPackScope(surfaces: ["global", "appPet"], apps: ["com.superlogical.rex"], domains: []),
            actionCatalogs: [DoraxPackActionCatalog(id: "test", script: "commands/catalog.sh")])
        let pack = DoraxPackV2(
            metadata: metadata, agentInstructions: nil, modes: [], skills: [], scripts: [],
            pageScripts: [], folderURL: root)
        let expected = [DoraxDynamicAction(
            id: "rex.test", title: "Test Action", visibility: .global, enabled: true)]
        let store = DoraxDynamicActionStore(persistToDisk: false)

        store.refreshIfNeeded(pack: pack, force: true)
        await waitForCatalog(store, packID: pack.id, expected: expected)

        try "#!/bin/sh\nprintf '%s' '[]'\n"
            .write(to: root.appendingPathComponent("commands/catalog.sh"), atomically: true, encoding: .utf8)
        store.refreshIfNeeded(pack: pack, force: true)
        await waitForCatalog(store, packID: pack.id, expected: [])

        try "#!/bin/sh\nexit 1\n"
            .write(to: root.appendingPathComponent("commands/catalog.sh"), atomically: true, encoding: .utf8)
        let failureStore = DoraxDynamicActionStore(persistToDisk: false)
        failureStore.setActions(expected, forPackID: pack.id, fetchedAt: .distantPast)
        failureStore.refreshIfNeeded(pack: pack)
        try? await Task.sleep(for: .milliseconds(100))
        failureStore.refreshIfNeeded(pack: pack)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(failureStore.actions(forPackID: pack.id) == expected)
    }

    @Test("Failed stale refreshes are throttled without changing the last-good catalog")
    @MainActor
    func failedRefreshDoesNotTightLoop() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("dorax-failed-refresh-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let attempts = root.appendingPathComponent("attempts")
        try "#!/bin/sh\nprintf x >> \"$DORAX_PACK_DIR/attempts\"\nexit 1\n"
            .write(to: root.appendingPathComponent("catalog.sh"), atomically: true, encoding: .utf8)
        let metadata = DoraxPackMetadata(
            formatVersion: 2, schemaVersion: 3, id: "rex-failure", name: "Rex", version: "3.0.0",
            icon: "terminal.fill", description: "Rex", bundleId: "com.superlogical.rex",
            scope: DoraxPackScope(surfaces: ["global", "appPet"], apps: ["com.superlogical.rex"], domains: []),
            actionCatalogs: [DoraxPackActionCatalog(id: "test", script: "catalog.sh")])
        let pack = DoraxPackV2(
            metadata: metadata, agentInstructions: nil, modes: [], skills: [], scripts: [],
            pageScripts: [], folderURL: root)
        let expected = [DoraxDynamicAction(id: "last-good", title: "Last Good")]
        let store = DoraxDynamicActionStore(persistToDisk: false)
        store.setActions(expected, forPackID: pack.id, fetchedAt: .distantPast)

        store.refreshIfNeeded(pack: pack)
        await waitForFile(attempts)
        store.refreshIfNeeded(pack: pack)
        try? await Task.sleep(for: .milliseconds(100))

        #expect(String(decoding: try Data(contentsOf: attempts), as: UTF8.self) == "x")
        #expect(store.actions(forPackID: pack.id) == expected)
    }

    @Test("Successful empty catalog is persisted and remains empty after reload")
    @MainActor
    func emptyCatalogPersistsAcrossReload() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("dorax-empty-catalog-\(UUID().uuidString)", isDirectory: true)
        let cache = root.appendingPathComponent("cache", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try writeCatalog("[]", to: root)
        let metadata = DoraxPackMetadata(
            formatVersion: 2, schemaVersion: 3, id: "rex-empty", name: "Rex", version: "3.0.0",
            icon: "terminal.fill", description: "Rex", bundleId: "com.superlogical.rex",
            scope: DoraxPackScope(surfaces: ["global", "appPet"], apps: ["com.superlogical.rex"], domains: []),
            actionCatalogs: [DoraxPackActionCatalog(id: "test", script: "commands/catalog.sh")])
        let pack = DoraxPackV2(
            metadata: metadata, agentInstructions: nil, modes: [], skills: [], scripts: [],
            pageScripts: [], folderURL: root)
        let store = DoraxDynamicActionStore(cacheDirectory: cache, persistToDisk: true)
        store.setActions([DoraxDynamicAction(id: "stale", title: "Stale")], forPackID: pack.id)
        store.refreshIfNeeded(pack: pack, force: true)
        await waitForCatalog(store, packID: pack.id, expected: [])
        #expect(FileManager.default.fileExists(atPath: cache.appendingPathComponent("\(pack.id).json").path))
        let reloaded = DoraxDynamicActionStore(cacheDirectory: cache, persistToDisk: true)
        #expect(reloaded.actions(forPackID: pack.id).isEmpty)
    }
}
