// Context-DockTests/PluginMigrationTests.swift
// Nothing a user built may be lost in the move. Every built-in converts with zero errors;
// a representative of each legacy shape converts to the manifest the table in the plan
// describes; and keywords the user typed survive while the meta keywords do not.

import Foundation
import Testing

@testable import Context_Dock

@Suite("Plugin migration")
@MainActor
struct PluginMigrationTests {

    @Test("Every built-in Global Command converts with zero schema errors")
    func allBuiltInsConvert() {
        for command in SystemCommandsRegistry.defaults {
            let m = PluginMigration.manifest(from: command)
            let errors = PluginSchema.validate(m).filter { $0.severity == .error }
            #expect(errors.isEmpty, "\(command.name): \(errors.map(\.message))")
            #expect(m.name == command.name)
            #expect(m.icon == command.icon)
        }
    }

    @Test("Names become slugs")
    func slugs() {
        #expect(PluginMigration.slug("Wi-Fi") == "wi-fi")
        #expect(PluginMigration.slug("Restart...") == "restart")
        #expect(PluginMigration.slug("Top CPU") == "top-cpu")
        #expect(PluginMigration.slug("  Keep   Awake ") == "keep-awake")
    }

    @Test("A non-ASCII name transliterates to a schema-valid slug instead of failing rule 12")
    func nonASCIINameProducesSchemaValidId() {
        #expect(PluginMigration.slug("Café") == "cafe")
        for name in ["Café", "Déjà Vu", "Кафе", "日本語"] {
            let cmd = SystemCommand(name: name, icon: "gear", keywords: [], scriptType: "bash", script: "true")
            let m = PluginMigration.manifest(from: cmd)
            let errors = PluginSchema.validate(m).filter { $0.severity == .error }
            #expect(errors.isEmpty, "\(name) -> id \"\(m.id)\": \(errors.map(\.message))")
        }
    }

    @Test("Meta keywords are consumed; user keywords survive")
    func keywordsSurvive() throws {
        let cmd = try #require(SystemCommandsRegistry.defaults.first { $0.name == "Top Memory" })
        let m = PluginMigration.manifest(from: cmd)
        #expect(m.keywords.contains("ram"))
        #expect(!m.keywords.contains { $0.hasPrefix("provider:") || $0.hasPrefix("refresh:") })

        // `presets:` is deliberately NOT a meta-prefix (see the file header) — it carries
        // user-visible options nothing in the manifest yet represents, so it must stay in
        // `keywords` rather than silently disappear if `metaPrefixes` is ever tidied up.
        let appearance = try #require(SystemCommandsRegistry.defaults.first { $0.name == "Appearance" })
        let appearanceManifest = PluginMigration.manifest(from: appearance)
        #expect(appearanceManifest.keywords.contains { $0.hasPrefix("presets:") })
    }

    @Test("A provider:custom command becomes a jsonl list with its refresh, compare bindings, and open fallback")
    func customListBecomesList() throws {
        let cmd = try #require(SystemCommandsRegistry.defaults.first { $0.name == "Top Memory" })
        let m = PluginMigration.manifest(from: cmd)
        #expect(m.data?.format == .jsonl)
        #expect(m.data?.refresh[.panel] == 3)
        #expect(m.views.panel?.root.component == "list")
        #expect(m.views.panel?.root.props["filter"] == .string("local"))
        let row = try #require(m.views.panel?.root.nodeProps["row"])
        #expect(row.props["layout"] == .string("{{item.layout}}"))
        #expect(row.props["left"] == .string("{{item.left}}"))
        #expect(row.props["right"] == .string("{{item.right}}"))
        #expect(row.props["centerIcon"] == .string("{{item.centerIcon}}"))
        #expect(row.props["leftQuery"] == .string("{{item.leftQuery}}"))
        #expect(row.props["rightQuery"] == .string("{{item.rightQuery}}"))
        #expect(row.props["centerAction"] == .string("{{item.centerAction}}"))
        #expect(PluginSchema.validate(m).filter { $0.severity == .error }.isEmpty)
    }

    private func listRequests(_ command: SystemCommand, rows: [[String: String]]) throws
        -> (PluginManifest, [PluginActionRequest])
    {
        let manifest = PluginMigration.manifest(from: command)
        let m = try JSONDecoder().decode(PluginManifest.self, from: JSONEncoder().encode(manifest))
        #expect(PluginSchema.validate(m).filter { $0.severity == .error }.isEmpty)
        let list = try #require(m.views.panel?.root)
        let stdout = try rows.map { String(decoding: try JSONEncoder().encode($0), as: UTF8.self) }
            .joined(separator: "\n")
        let data = try PluginOutput.decode(stdout, format: .jsonl).get()
        let binding = PluginBinding(data: try #require(data.objectValue))
        let models = PluginListView.rowModels(for: list, binding: binding)
        let sink = RecordingActionSink()
        for model in models {
            #expect(model.actions.count == 1)
            PluginListView.perform(try #require(model.actions.first), sink: sink)
        }
        try #require(sink.requests.count == rows.count)
        return (m, sink.requests)
    }

    @Test("A migrated list opens only the selected existing path, preferring id then icon")
    func openSelectedRow() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = dir.appendingPathComponent("A.txt"), b = dir.appendingPathComponent("B #2.txt")
        try Data().write(to: a)
        try Data().write(to: b)
        let command = SystemCommand(name: "Paths", icon: "folder", keywords: ["provider:custom"],
                                    scriptType: "bash", script: "echo '{}'")
        let (m, requests) = try listRequests(command, rows: [
            ["title": "A", "id": a.path, "icon": b.path],
            ["title": "B", "id": "opaque", "icon": b.path, "action": "run"],
            ["title": "C", "id": "https://example.invalid", "icon": "folder"],
        ])
        let runtime = PluginRuntime()
        var opened: [URL] = []
        runtime.openFile = { opened.append($0); return true }
        let result = await runtime.run(requests[1], manifest: m, inputs: PluginInputs(), origin: .user)
        #expect(try result.get() == b.path)
        #expect(opened.map(\.path) == [b.path])
        for request in [requests[2], PluginActionRequest(name: "openRow", value: .string(a.path))] {
            let rejected = await runtime.run(request, manifest: m, inputs: PluginInputs(), origin: .user)
            #expect(throws: PluginRunFailure.self) { try rejected.get() }
        }
        let agent = await runtime.run(requests[0], manifest: m, inputs: PluginInputs(), origin: .agent)
        #expect(throws: PluginRunFailure.self) { try agent.get() }
        #expect(opened.count == 1)
        _ = await runtime.run(requests[0], manifest: m, inputs: PluginInputs(), origin: .user)
        #expect(opened.map(\.path) == [b.path, a.path])
    }

    @Test("An authored row script receives B's own id and title, never the open fallback")
    func runSelectedRow() async throws {
        let command = SystemCommand(name: "Rows", icon: "folder", keywords: ["provider:custom"],
                                    scriptType: "bash", script: "echo '{}'", undoScriptType: "bash",
                                    undoScript: #"printf '%s|%s' "$CD_ROW_ID" "$CD_ROW_TITLE""#)
        let (m, requests) = try listRequests(command, rows: [
            ["title": "A", "id": "one"], ["title": "B", "id": "two", "action": "openRow"], ["title": "C"],
        ])
        #expect(m.actions["openRow"] == nil)
        let result = await PluginRuntime().run(requests[1], manifest: m, inputs: PluginInputs(), origin: .user)
        #expect(try result.get() == "two|B")
        let noID = await PluginRuntime().run(requests[2], manifest: m, inputs: PluginInputs(), origin: .user)
        #expect(try noID.get() == "3|C")
    }

    @Test("Unsupported custom-list undo types never run or fall back", arguments: ["aiPrompt", "url", "file"])
    func customListUnsupportedUndoDropsAction(_ type: String) throws {
        let cmd = SystemCommand(
            name: "AI List", icon: "list.bullet", keywords: ["provider:custom"],
            scriptType: "bash", script: "echo '{}'",
            undoScriptType: type, undoScript: "Explain row")
        let m = PluginMigration.manifest(from: cmd)
        let row = try #require(m.views.panel?.root.nodeProps["row"])
        #expect(m.actions["rowAction"] == nil)
        #expect(m.actions["openRow"] == nil)
        #expect(row.props["actions"] == nil)
        #expect(PluginSchema.validate(m).filter { $0.severity == .error }.isEmpty)
    }

    @Test("query:live makes the list filter by query")
    func queryLive() throws {
        let cmd = try #require(SystemCommandsRegistry.defaults.first { $0.name == "Scratch Notes" })
        let m = PluginMigration.manifest(from: cmd)
        #expect(m.views.panel?.root.props["filter"] == .string("query"))
    }

    @Test("A native provider keeps its Swift panel and preserves interaction, valueScript, and script")
    func nativeProvider() throws {
        let cmd = try #require(SystemCommandsRegistry.defaults.first { $0.name == "Wi-Fi" })
        #expect(PluginMigration.nativeProvider(of: cmd) == "wifi")
        let m = PluginMigration.manifest(from: cmd)
        #expect(m.views.panel?.root.component == "native")
        #expect(m.views.panel?.root.props["provider"] == .string("wifi"))
        #expect(m.views.panel?.root.props["interaction"] == .string("toggle"))
        #expect(m.views.panel?.root.props["action"] == .string("set"))
        #expect(m.actions["set"] != nil)
        #expect(m.data?.format == .raw)
        #expect(PluginSchema.validate(m).filter { $0.severity == .error }.isEmpty)
    }

    @Test("A native provider without interaction or script stays minimal")
    func nativeProviderMinimal() {
        let cmd = SystemCommand(
            name: "Windows", icon: "macwindow", keywords: ["provider:windows"],
            scriptType: "bash", script: "")
        let m = PluginMigration.manifest(from: cmd)
        #expect(m.views.panel?.root.component == "native")
        #expect(m.views.panel?.root.props["provider"] == .string("windows"))
        #expect(m.views.panel?.root.props["interaction"] == nil)
        #expect(m.views.panel?.root.props["action"] == nil)
        #expect(m.data == nil)
        #expect(m.actions.isEmpty)
        #expect(m.primaryAction == nil)
        #expect(PluginSchema.validate(m).filter { $0.severity == .error }.isEmpty)
    }

    @Test("A native provider with a one-shot script preserves it as primaryAction")
    func nativeProviderOneShotScript() {
        let cmd = SystemCommand(
            name: "Processes", icon: "cpu", keywords: ["provider:processes"],
            scriptType: "bash", script: "open -a 'Activity Monitor'")
        let m = PluginMigration.manifest(from: cmd)
        #expect(m.views.panel?.root.props["provider"] == .string("processes"))
        #expect(m.primaryAction == "run")
        #expect(m.actions["run"]?.script == "open -a 'Activity Monitor'")
        #expect(PluginSchema.validate(m).filter { $0.severity == .error }.isEmpty)
    }

    @Test("A slider command becomes a slider panel and a small widget over a raw value script")
    func sliderCommand() throws {
        let cmd = try #require(SystemCommandsRegistry.defaults.first { $0.name == "Volume" })
        let m = PluginMigration.manifest(from: cmd)
        #expect(m.views.widget?.family == .small)
        #expect(m.views.widget?.root?.component == "slider")
        #expect(m.views.panel?.root.component == "slider")
        #expect(m.views.panel?.root.props["action"] == .string("set"))
        #expect(m.actions["set"] != nil)
        if !cmd.valueScript.isEmpty { #expect(m.data?.format == .raw) }
    }

    @Test("A slider or toggle with an aiPrompt script omits props.action instead of emitting a dangling ref")
    func sliderAndToggleAIPromptDropDanglingAction() {
        for interaction in ["slider", "toggle"] {
            let cmd = SystemCommand(
                name: "AI \(interaction)", icon: "sparkles", keywords: [],
                scriptType: "aiPrompt", script: "Adjust via AI",
                interaction: interaction, valueScript: "echo 1")
            let m = PluginMigration.manifest(from: cmd)
            #expect(m.actions["set"] == nil)
            #expect(m.views.panel?.root.props["action"] == nil)
            #expect(m.views.widget?.root?.props["action"] == nil)
            let errors = PluginSchema.validate(m).filter { $0.severity == .error }
            #expect(errors.isEmpty, "\(interaction): \(errors.map(\.message))")
        }
    }

    @Test("A one-shot command becomes a primaryAction; destructive ones carry medium risk")
    func oneShot() throws {
        let trash = try #require(SystemCommandsRegistry.defaults.first { $0.name == "Empty Trash" })
        let m = PluginMigration.manifest(from: trash)
        #expect(m.declaredPresentations.isEmpty)
        #expect(m.primaryAction == "run")
        #expect(m.actions["run"]?.risk == .medium)
        #expect(m.actions["run"]?.type == "applescript")
    }

    @Test("Undo becomes a second action the first one points at")
    func undoPreserved() {
        let cmd = SystemCommand(name: "Hide Desktop", icon: "eye.slash", keywords: ["desktop"],
                                scriptType: "bash", script: "defaults write com.apple.finder CreateDesktop false; killall Finder",
                                successTitle: "Desktop hidden", successMessage: "Icons are gone",
                                undoTitle: "Show Desktop", undoScriptType: "bash",
                                undoScript: "defaults write com.apple.finder CreateDesktop true; killall Finder")
        let m = PluginMigration.manifest(from: cmd)
        #expect(m.actions["run"]?.undo == "undo")
        #expect(m.actions["undo"]?.title == "Show Desktop")
        #expect(m.actions["run"]?.success?.title == "Desktop hidden")
    }

    @Test("URL and file commands become open actions")
    func urlBecomesOpen() {
        let cmd = SystemCommand(name: "Bluetooth Settings", icon: "gear", keywords: ["bt"],
                                scriptType: "url", script: "x-apple.systempreferences:com.apple.BluetoothSettings")
        let m = PluginMigration.manifest(from: cmd)
        #expect(m.actions["run"]?.type == "open")
        #expect(m.actions["run"]?.value == "x-apple.systempreferences:com.apple.BluetoothSettings")
    }

    @Test("A URL command with success and undo fields keeps both, not just the open action")
    func urlKeepsSuccessAndUndo() {
        let cmd = SystemCommand(name: "Toggle Focus Filter", icon: "moon.circle", keywords: ["focus"],
                                scriptType: "url", script: "x-apple.systempreferences:com.apple.Focus-Settings.extension",
                                successTitle: "Focus toggled", successMessage: "Filter applied",
                                undoTitle: "Revert Focus", undoScriptType: "bash",
                                undoScript: "shortcuts run \"Focus Off\"")
        let m = PluginMigration.manifest(from: cmd)
        #expect(m.actions["run"]?.type == "open")
        #expect(m.actions["run"]?.value == "x-apple.systempreferences:com.apple.Focus-Settings.extension")
        #expect(m.actions["run"]?.success?.title == "Focus toggled")
        #expect(m.actions["run"]?.success?.message == "Filter applied")
        #expect(m.actions["run"]?.undo == "undo")
        #expect(m.actions["undo"]?.script == "shortcuts run \"Focus Off\"")
        #expect(m.actions["undo"]?.title == "Revert Focus")
        #expect(PluginSchema.validate(m).filter { $0.severity == .error }.isEmpty)
    }

    @Test("An undoScriptType of url produces an open undo action, never a bash one")
    func undoURLBecomesOpenNotBash() {
        let cmd = SystemCommand(name: "Toggle Focus", icon: "moon", keywords: [],
                                scriptType: "bash", script: "echo on",
                                undoTitle: "Open Focus Settings", undoScriptType: "url",
                                undoScript: "x-apple.systempreferences:com.apple.Focus-Settings.extension")
        let m = PluginMigration.manifest(from: cmd)
        #expect(m.actions["undo"]?.type == "open")
        #expect(m.actions["undo"]?.value == "x-apple.systempreferences:com.apple.Focus-Settings.extension")
        #expect(m.actions["undo"]?.script == nil)
        #expect(m.actions["undo"]?.title == "Open Focus Settings")
        #expect(PluginSchema.validate(m).filter { $0.severity == .error }.isEmpty)
    }

    @Test("An aiPrompt command with an undo script keeps the undo action; no run action is invented")
    func aiPromptKeepsUndo() {
        let cmd = SystemCommand(name: "Summarize", icon: "sparkles", keywords: ["summarize"],
                                scriptType: "aiPrompt", script: "Summarize the current context.",
                                undoTitle: "Clear Summary", undoScriptType: "bash",
                                undoScript: "rm -f /tmp/context-dock-summary.txt")
        let m = PluginMigration.manifest(from: cmd)
        #expect(m.actions["undo"]?.script == "rm -f /tmp/context-dock-summary.txt")
        #expect(m.actions["undo"]?.title == "Clear Summary")
        #expect(m.primaryAction == nil)
        #expect(m.views.window?.root?.component == "ai")
        #expect(m.agent?.instructions == "Summarize the current context.")
        #expect(PluginSchema.validate(m).filter { $0.severity == .error }.isEmpty)
    }

    @Test("A Global Extension becomes a lines list; AI on makes it a window with an agent")
    func routeB() {
        let ext = UserGlobalExtension(name: "Branches", icon: "arrow.triangle.branch", keywords: ["git"],
                                      rowsScript: "git branch --format='%(refname:short) | %(upstream:short)'",
                                      rowActionScript: "git switch \"$CD_ROW_TITLE\"",
                                      aiEnabled: true, aiPrompt: "You help with git branches.")
        let m = PluginMigration.manifest(from: ext)
        #expect(m.id == "branches")
        #expect(m.data?.format == .lines)
        #expect(m.views.panel?.root.component == "list")
        #expect(m.actions["rowAction"]?.script == "git switch \"$CD_ROW_TITLE\"")
        #expect(m.views.window?.root?.flattened.contains { $0.component == "ai" } == true)
        #expect(m.agent?.instructions == "You help with git branches.")
        #expect(PluginSchema.validate(m).filter { $0.severity == .error }.isEmpty)
    }
    // MARK: The batch — every legacy item at once (what the Plugins page shows)

    @Test("Two commands with the same name get different ids")
    func batchUniquifiesIDs() {
        let commands = [
            SystemCommand(name: "Deploy", icon: "gear", keywords: [], scriptType: "bash", script: "a"),
            SystemCommand(name: "Deploy", icon: "gear", keywords: [], scriptType: "bash", script: "b"),
            SystemCommand(name: "Deploy", icon: "gear", keywords: [], scriptType: "bash", script: "c"),
        ]
        let ids = PluginMigration.migrateAll(commands: commands, extensions: []).map(\.manifest.id)
        #expect(ids == ["deploy", "deploy-2", "deploy-3"])
        #expect(Set(ids).count == ids.count)
    }

    @Test("A command and an extension of the same name do not collide")
    func batchUniquifiesAcrossBothSources() {
        let command = SystemCommand(name: "Branches", icon: "gear", keywords: [], scriptType: "bash", script: "a")
        let ext = UserGlobalExtension(name: "Branches", icon: "arrow.triangle.branch", keywords: [],
                                      rowsScript: "git branch", rowActionScript: "git switch x")
        let out = PluginMigration.migrateAll(commands: [command], extensions: [ext])
        #expect(out.map(\.manifest.id) == ["branches", "branches-2"])
        #expect(out.map(\.source) == [.globalCommand, .globalExtension])
    }

    @Test("Each migrated plugin carries the id it came from, so nothing is migrated twice")
    func batchRemembersItsOrigin() {
        let command = SystemCommand(name: "Deploy", icon: "gear", keywords: [], scriptType: "bash", script: "a")
        let out = PluginMigration.migrateAll(commands: [command], extensions: [])
        #expect(out.first?.legacyID == command.id.uuidString)
    }

    @Test("Nothing in, nothing out")
    func batchOfNothing() {
        #expect(PluginMigration.migrateAll(commands: [], extensions: []).isEmpty)
    }

    @Test("Every item the batch produces validates")
    func batchProducesValidManifests() {
        let commands = [
            SystemCommand(name: "Deploy", icon: "gear", keywords: [], scriptType: "bash", script: "a"),
            SystemCommand(name: "Deploy", icon: "gear", keywords: [], scriptType: "bash", script: "b"),
            SystemCommand(name: "Café", icon: "cup.and.saucer", keywords: [], scriptType: "bash", script: "c"),
        ]
        let ext = UserGlobalExtension(name: "Branches", icon: "arrow.triangle.branch", keywords: ["git"],
                                      rowsScript: "git branch", rowActionScript: "git switch x")
        for migrated in PluginMigration.migrateAll(commands: commands, extensions: [ext]) {
            let errors = PluginSchema.validate(migrated.manifest).filter { $0.severity == .error }
            #expect(errors.isEmpty, "\(migrated.manifest.id): \(errors.map(\.message))")
        }
    }
}
