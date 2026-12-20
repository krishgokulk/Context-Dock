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

    @Test func selectionOutputPresentationRoundTripsThroughStudio() {
        var records: [UUID: UserSelectionExtensionItem] = [:]
        let model = ExtensionStudioModel(persistCommand: { _ in }, persistSelection: { records[$0.id] = $0 })
        model.target = .selectionExtension
        model.name = "Copy Fixture"
        model.selectionExecKind = .bash
        model.selectionOutputPresentation = .copyToClipboard
        model.scriptOrPrompt = "printf 'ok'"
        #expect(model.saveCurrent())
        let saved = records.values.first
        #expect(saved?.outputPresentation == .copyToClipboard)

        #expect(model.discardDraft())
        #expect(model.selectionOutputPresentation == .showInSheet)

        if let saved {
            model.open(selection: saved)
            #expect(model.selectionOutputPresentation == .copyToClipboard)
            #expect(!model.hasUnsavedChanges)
            model.selectionOutputPresentation = .showInSheet
            #expect(model.hasUnsavedChanges)
            #expect(model.saveCurrent())
            #expect(records[saved.id]?.outputPresentation == .showInSheet)
        }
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

    @Test func anInFlightOperationPreventsDiscardOrOpeningAnotherItem() {
        let model = ExtensionStudioModel(persistCommand: { _ in }, persistSelection: { _ in })
        model.name = "In-flight draft"
        model.isSynthesizingV3 = true
        #expect(!model.discardDraft())
        model.open(command: SystemCommand(name: "Other", icon: "star", keywords: [], scriptType: "bash", script: "echo other"))
        #expect(model.name == "In-flight draft")
        #expect(model.isSynthesizingV3)
        model.isSynthesizingV3 = false
        #expect(model.discardDraft())
    }

    @Test func generatedPackCannotMarkUnappliedManifestEditsAsSaved() {
        let model = ExtensionStudioModel(persistCommand: { _ in }, persistSelection: { _ in })
        let folder = URL(fileURLWithPath: "/tmp/dorax-unused-session-fixture")
        let metadata = DoraxPackMetadata(formatVersion: 3, id: "session-fixture", name: "Fixture")
        let pack = DoraxPackV2(metadata: metadata, agentInstructions: nil, modes: [], skills: [], scripts: [], pageScripts: [], folderURL: folder)
        let review = DoraxPackV3ReviewSummary(packID: metadata.id, packName: metadata.name, targetLabel: "Fixture", domains: [], contextFieldsRead: [], networkHosts: [], hookSummaries: [], diagnostics: [], dryRunOutput: nil, dryRunError: nil, stagedFolderURL: folder)
        model.target = .appPlugin
        model.v3Synthesis = DoraxPackV3SynthesisResult(pack: pack, review: review, packJSONText: "reviewed manifest")
        model.pluginCreator.text = "edited manifest"
        #expect(!model.canSaveCurrent)
        #expect(!model.saveCurrent())
        #expect(model.statusIsError)
        #expect(model.hasUnsavedChanges)
        #expect(model.pluginCreator.text == "edited manifest")
    }

    @Test func hostHandoffPreservesSelectionFixtureAndBusySaveIsRefused() {
        let model = ExtensionStudioModel(persistCommand: { _ in }, persistSelection: { _ in })
        let fixture = URL(fileURLWithPath: "/tmp/dorax-selection-fixture.txt")
        #expect(model.configure(initialTarget: .selectionExtension, contextFile: fixture))
        model.name = "Fixture"
        model.scriptOrPrompt = "Summarize {text}"
        #expect(model.configure(initialTarget: .selectionExtension))
        #expect(model.previewContextFileURL == fixture)
        model.target = .appPlugin
        model.isSynthesizingV3 = true
        #expect(!model.canSaveManifest)
        #expect(!model.saveManifest())
        #expect(model.previewContextFileURL == fixture)
    }

    @Test func renamingPinnedCapabilityPreservesAppScopeOrderAndPersistence() throws {
        let suite = "dorax.studio-pins.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let pins = NotchPinStore(userDefaultsSuite: suite)
        pins.toggle("first", for: "fixture.one")
        pins.toggle("old", for: "fixture.one")
        pins.toggle("last", for: "fixture.one")
        pins.toggle("old", for: "fixture.two")
        pins.toggle("new", for: "fixture.two")
        pins.replaceCapabilityID("old", with: "new")
        #expect(pins.pinnedIDs(for: "fixture.one") == ["first", "new", "last"])
        #expect(pins.pinnedIDs(for: "fixture.two") == ["new"])
        #expect(Set(pins.pins.keys) == ["fixture.one", "fixture.two"])
        #expect(NotchPinStore(userDefaultsSuite: suite).pins == pins.pins)
    }
}
