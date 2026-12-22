// Context-DockTests/CornerPluginBoardTests.swift
//
// Inventory D6 (owner 2026-09-28): a plugin opened from Global search opens its panel in the
// Corner's board, as a strip pin's card already did — not a window beside the Corner. A
// one-shot plugin still just runs.

import Foundation
import Testing

@testable import Context_Dock

@MainActor
private func document(_ id: String) -> GlobalSearchService.SearchDocument {
    GlobalSearchService.SearchDocument(
        id: "doc-\(id)", title: id, subtitle: "", bundleId: "", filePath: nil,
        normalizedTitle: id, titleWords: [id], acronym: String(id.prefix(1)), aliases: [],
        aliasWords: [], sourceKind: .cli, rankingBoost: 0, icon: nil, usageTrackingKey: id,
        action: .plugin(id: id))
}

/// A plugin with a panel (any declared view opens as one), or one with nothing to show.
private func manifest(_ id: String, panel: Bool) throws -> PluginManifest {
    PluginManifest(
        id: id, name: id.capitalized,
        views: panel ? PluginViews(window: PluginWindowView(root: nil)) : PluginViews())
}

@Suite("Corner plugin board")
@MainActor
struct CornerPluginBoardTests {
    @Test("Inline Return requires an explicit choice and never follows a changed row")
    func keyboardSelection() throws {
        let model = AppChatPromptModel(conversation: AppChatConversation())
        let command = SystemCommand(name: "Fixture", icon: "folder", keywords: ["provider:custom"],
                                    scriptType: "bash", script: "echo '{}'")
        let panel = PluginMigration.manifest(from: command)
        model.summonGlobalContext()
        #expect(model.pluginListKeys == nil)
        model.scopeIntoPlugin(panel)
        let keys = try #require(model.pluginListKeys)
        let list = try #require(panel.views.panel?.root)
        let items: [PluginValue] = ["A", "B"].map { .object(["title": .string($0)]) }
        let rows = PluginListView.rowModels(for: list, binding: PluginBinding(data: ["lines": .array(items)]))
        try #require(rows.count == 2)
        let sink = RecordingActionSink()
        keys.sink = sink
        keys.rows = rows
        keys.runSelected()
        keys.move(down: true)
        keys.move(down: true)
        #expect(keys.selected == 1)
        keys.runSelected()
        keys.runSelected()
        #expect(sink.requests.map(\.value) == [items[1]])
        keys.move(down: false)
        model.queryChanged()
        #expect(keys.selected == nil)
        keys.move(down: false)
        keys.rows = Array(rows.reversed())
        keys.runSelected()
        #expect(sink.requests.count == 1)
        model.summonGlobalContext()
        #expect(model.pluginListKeys == nil)
    }

    @Test("Live Global results keep a valid panel document and route it without running its action")
    func indexedPluginRouting() throws {
        let core = DockCore()
        let panel = try manifest("fixture", panel: true)
        let doc = GlobalSearchService.SearchDocument(plugin: panel, icon: nil)
        var installed = InstalledPlugin(manifest: panel, packID: "fixture", folder: URL(fileURLWithPath: "/tmp"),
                                        isEnabled: true, hasErrors: false)
        func results(_ item: InstalledPlugin?) -> [SearchResult] {
            core.searchResults(from: [doc, doc], query: "fixture", plugin: { _ in item })
        }
        #expect(results(nil).isEmpty)
        installed.isEnabled = false
        #expect(results(installed).isEmpty)
        installed.isEnabled = true
        installed.hasErrors = true
        #expect(results(installed).isEmpty)
        installed.hasErrors = false
        var scoped = panel
        scoped.targetApp = PluginTargetApp(bundleId: "example.app", name: "Example")
        #expect(results(InstalledPlugin(manifest: scoped, packID: "fixture", folder: installed.folder,
                                        isEnabled: true, hasErrors: false)).isEmpty)
        let other = GlobalSearchService.SearchDocument(
            id: "other", title: "Other", subtitle: "", bundleId: "", filePath: nil,
            normalizedTitle: "other", titleWords: ["other"], acronym: "o", aliases: [],
            aliasWords: [], sourceKind: .installed, rankingBoost: 0, icon: nil, usageTrackingKey: "other",
            action: .launchPath("/nonexistent/Other.app"))
        let mixed = core.searchResults(from: [other, doc], query: "fixture", plugin: { _ in installed })
        #expect(mixed.map(\.id) == [other.id, doc.id])
        let found = results(installed)
        try #require(found.count == 1)
        let pill = core.globalAppResultDockPill(found[0])
        #expect(pill.searchDocumentID == doc.id)
        let model = AppChatPromptModel(conversation: AppChatConversation())
        model.pluginManifestLookup = { $0 == panel.id ? panel : nil }
        model.searchDocumentLookup = { $0 == doc.id ? doc : nil }
        model.summonGlobalContext()
        model.rows = [.dock(pill)]
        #expect(model.moveMenuFocus(by: 1))
        #expect(model.runFocusedRow())
        #expect(model.scopedPlugin?.id == panel.id)
    }


    @Test("A panel plugin is stepped into; a one-shot is not")
    func whichPluginsStepIn() throws {
        let panel = try manifest("converter", panel: true)
        let oneShot = try manifest("sleeper", panel: false)  // no panel: never stepped into
        let lookup: (String) -> PluginManifest? = { id in [panel, oneShot].first { $0.id == id } }
        #expect(PluginLaunch.behaviour(for: panel) == .openPanel)
        #expect(AppChatPromptModel.panelPlugin(for: document("converter"), manifest: lookup)?.id == "converter")
        #expect(AppChatPromptModel.panelPlugin(for: document("sleeper"), manifest: lookup) == nil)
        #expect(AppChatPromptModel.panelPlugin(for: document("missing"), manifest: lookup) == nil)
    }

    @Test("↩ on a panel plugin from Global opens it in the board; Backspace leaves it")
    func opensInTheBoard() throws {
        let panel = try manifest("converter", panel: true)
        let model = AppChatPromptModel(conversation: AppChatConversation())
        model.pluginManifestLookup = { $0 == panel.id ? panel : nil }
        model.summonGlobalContext()
        model.rows = [.global(document("converter"))]
        #expect(model.moveMenuFocus(by: 1))
        #expect(model.runFocusedRow())
        #expect(model.scopedPlugin?.id == "converter")
        #expect(model.showsExtensionPanel)
        #expect(model.returnsToGlobalScope)

        #expect(model.applyEmptyBackspace())
        #expect(model.scopedPlugin == nil)
        #expect(model.isGlobalScope)
    }

    @Test("The Dock's own pill for a panel plugin opens it in the board too")
    func dockPillOpensInTheBoard() throws {
        let panel = try manifest("converter", panel: true)
        let doc = document("converter")
        let model = AppChatPromptModel(conversation: AppChatConversation())
        model.pluginManifestLookup = { $0 == panel.id ? panel : nil }
        model.searchDocumentLookup = { $0 == doc.id ? doc : nil }
        model.summonGlobalContext()
        var ran = false
        var pill = DockPill(id: "p", name: "Converter", icon: "app", badge: "", execute: { ran = true })
        pill.searchDocumentID = doc.id
        model.rows = [.dock(pill)]
        #expect(model.moveMenuFocus(by: 1))
        #expect(model.stepIntoFocusedRow())
        #expect(!ran)
        #expect(model.scopedPlugin?.id == "converter")
    }

    @Test("Stepping into an extension or back to Global puts the plugin away")
    func otherScopesClearIt() throws {
        let panel = try manifest("converter", panel: true)
        let model = AppChatPromptModel(conversation: AppChatConversation())
        model.scopeIntoPlugin(panel)
        #expect(model.scopedPlugin != nil)
        model.summonGlobalContext()
        #expect(model.scopedPlugin == nil)
    }
}
