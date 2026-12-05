import Foundation
import Testing
@testable import Context_Dock

@MainActor
struct ExtensionStudioSessionTests {
    @Test func repeatedCommandSaveUpdatesOneRecordAndPreservesIdentity() {
        var records: [UUID: SystemCommand] = [:]
        let model = ExtensionStudioModel(persistCommand: { records[$0.id] = $0 }, persistSelection: { _ in })
        model.name = "Fixture"
        model.scriptOrPrompt = "echo fixture"
        #expect(model.saveCurrent())
        let id = records.keys.first
        model.name = "Edited fixture"
        #expect(model.saveCurrent())
        #expect(records.count == 1)
        #expect(records.keys.first == id)
        #expect(records.values.first?.name == "Edited fixture")
    }

    @Test func repeatedSelectionSaveUpdatesOneRecord() {
        var records: [UUID: UserSelectionExtensionItem] = [:]
        let model = ExtensionStudioModel(persistCommand: { _ in }, persistSelection: { records[$0.id] = $0 })
        model.target = .selectionExtension
        model.name = "Selection fixture"
        model.scriptOrPrompt = "Summarize {text}"
        #expect(model.saveCurrent())
        model.scriptOrPrompt = "Translate {text}"
        #expect(model.saveCurrent())
        #expect(records.count == 1)
        #expect(records.values.first?.body == "Translate {text}")
    }

    @Test func failedSaveKeepsDraftAndReportsError() {
        let model = ExtensionStudioModel(persistCommand: { _ in throw CocoaError(.fileWriteNoPermission) }, persistSelection: { _ in })
        model.name = "Keep this draft"
        model.scriptOrPrompt = "echo fixture"
        #expect(!model.saveCurrent())
        #expect(model.statusIsError)
        #expect(model.statusMessage?.contains("Save failed") == true)
        #expect(model.name == "Keep this draft")
        #expect(model.hasUnsavedChanges)
    }

    @Test(arguments: [ExtensionStudioPackMode.upgradeExisting, .importRaycast])
    func incompletePackModesCannotSaveTheLegacyManifest(mode: ExtensionStudioPackMode) {
        let model = ExtensionStudioModel(persistCommand: { _ in }, persistSelection: { _ in })
        model.target = .appPlugin
        model.packStudioMode = mode
        #expect(!model.canSaveCurrent)
        #expect(!model.saveCurrent())
        #expect(model.statusIsError)
        #expect(model.pluginCreator.text == PluginCreatorPane.starter)
    }

    @Test func configuringAnotherIntentPreservesUnsavedDraft() {
        let model = ExtensionStudioModel(persistCommand: { _ in }, persistSelection: { _ in })
        model.name = "Unfinished"
        model.scriptOrPrompt = "echo fixture"
        #expect(!model.configure(initialTarget: .selectionExtension))
        #expect(model.target == .globalCommand)
        #expect(model.name == "Unfinished")
        model.discardDraft()
        #expect(model.configure(initialTarget: .selectionExtension))
        #expect(model.target == .selectionExtension)
        #expect(model.name.isEmpty)
    }

    @Test func openingAnExistingCommandKeepsItsMetadataAndID() {
        var records: [SystemCommand] = []
        let model = ExtensionStudioModel(persistCommand: { records.append($0) }, persistSelection: { _ in })
        let command = SystemCommand(name: "Fixture", icon: "star", keywords: ["fixture"], scriptType: "bash", script: "echo old", undoScript: "echo undo")
        model.open(command: command)
        model.scriptOrPrompt = "echo edited"
        #expect(model.saveCurrent())
        #expect(records.first?.id == command.id)
        #expect(records.first?.undoScript == "echo undo")
        #expect(records.first?.script == "echo edited")
    }

    @Test func selectionPersistenceFailureDoesNotPublishAnInMemorySuccess() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data("not a directory".utf8).write(to: root)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = UserSelectionExtensionStore(storageURL: root.appendingPathComponent("items.json"))
        let item = UserSelectionExtensionItem(name: "Fixture", icon: "star", description: "Fixture", fileExtensions: [], executionKind: .bash, body: "echo fixture")
        #expect(throws: (any Error).self) { try store.install(item) }
        #expect(store.items.isEmpty)
    }

    @Test func reentrantSaveCannotDuplicatePersistence() {
        var model: ExtensionStudioModel!
        var saves = 0
        model = ExtensionStudioModel(persistCommand: { _ in
            saves += 1
            #expect(!model.saveCurrent())
        }, persistSelection: { _ in })
        model.name = "Fixture"
        model.scriptOrPrompt = "echo fixture"
        #expect(model.saveCurrent())
        #expect(saves == 1)
    }

    @Test func shortcutSearchFindsKeyEquivalentsAndNames() {
        #expect(ShortcutSettingsSearch.matches("command r", in: "Refresh Context Menus ⌘R"))
        #expect(ShortcutSettingsSearch.matches("⌘R", in: "Refresh Context Menus ⌘R"))
        #expect(!ShortcutSettingsSearch.matches("option r", in: "Refresh Context Menus ⌘R"))
        #expect(ShortcutSettingsSearch.conflicts([("First", "⌘R"), ("Second", "⌘R"), ("Unset", "Not Set")]) == ["⌘R: First, Second"])
    }
}
