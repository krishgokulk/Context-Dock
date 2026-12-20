// ExtensionStudioBoardCard.swift
// Context-Dock
//
// Unified In-Sheet AI Extension, Global Command, App Plugin (.doraxpack v2), and
// Dynamic Notch Action Studio (`provider:studio`).
//
// Runs 100% inside the 680 × 440 Launcher Result Sheet (zero separate windows), reusing:
// - `SystemCommandsRegistry.shared` for Global Commands, Live List Extensions (`provider:custom`),
//   and Quicklinks
// - `UserSelectionExtensionStore.shared` for custom Selection Scope file/text extensions whose
//   output displays right inside the Result Sheet (just like `Extract Text`)
// - `PluginCreatorModel` + `AgenticAIPackBuilder` + `StorePackInstaller.installV2` for per-app
//   and global `.doraxpack` v2 packs
// - `NotchPinStore.shared` + `PluginNotchView` for Dynamic Island Notch quick actions & wings

import AppKit
import Combine
import Foundation
import SwiftUI

// MARK: - User Selection Scope Extension Store

struct UserSelectionExtensionItem: Codable, Identifiable, Equatable {
    enum ExecutionKind: String, Codable, CaseIterable, Identifiable {
        case aiPrompt = "aiPrompt"
        case bash = "bash"
        case python = "python"
        case applescript = "applescript"

        var id: String { rawValue }
        var label: String {
            switch self {
            case .aiPrompt: return "AI Prompt"
            case .bash: return "Shell (zsh/bash)"
            case .python: return "Python 3"
            case .applescript: return "AppleScript"
            }
        }
    }

    enum OutputPresentation: String, Codable, CaseIterable, Identifiable {
        case showInSheet = "sheet"
        case copyToClipboard = "copy"

        var id: String { rawValue }
        var label: String {
            switch self {
            case .showInSheet: return "Show Output in Result Sheet"
            case .copyToClipboard: return "Copy Result to Clipboard"
            }
        }
    }

    struct ExecutionResult: Sendable {
        let output: String
        let succeeded: Bool
    }

    var id: UUID = UUID()
    var name: String
    var icon: String
    var description: String
    var fileExtensions: [String]   // Empty = all files/text; e.g. ["pdf", "txt"]
    var executionKind: ExecutionKind
    var body: String               // Prompt template or script ($CD_FILE, $CD_TEXT, $CD_QUERY)
    var outputPresentation: OutputPresentation = .showInSheet
    var isEnabled: Bool = true

    static let rowIDPrefix = "user-sel-ext:"
    var actionRowID: String { Self.rowIDPrefix + id.uuidString }
}

private final class UserSelectionProcessBox: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?

    func set(_ process: Process) {
        lock.lock(); defer { lock.unlock() }
        self.process = process
    }

    func clear() {
        lock.lock(); defer { lock.unlock() }
        process = nil
    }

    func terminate() {
        lock.lock(); defer { lock.unlock() }
        if process?.isRunning == true { process?.terminate() }
    }
}

@MainActor
final class UserSelectionExtensionStore: ObservableObject {
    static let shared = UserSelectionExtensionStore()

    @Published private(set) var items: [UserSelectionExtensionItem] = []

    private let storageURL: URL

    init(storageURL: URL? = nil) {
        if let storageURL { self.storageURL = storageURL }
        else {
            self.storageURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
                .appendingPathComponent("Context-Dock/selection/user-selection-extensions.json")
        }
        load()
    }

    func install(_ item: UserSelectionExtensionItem) throws {
        var updated = items
        if let index = updated.firstIndex(where: { $0.id == item.id }) { updated[index] = item }
        else { updated.insert(item, at: 0) }
        let data = try JSONEncoder().encode(updated)
        try FileManager.default.createDirectory(at: storageURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: storageURL, options: .atomic)
        items = updated
    }

    func load() {
        guard let data = try? Data(contentsOf: storageURL),
            let decoded = try? JSONDecoder().decode([UserSelectionExtensionItem].self, from: data)
        else { return }
        items = decoded
    }

    func save() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: storageURL, options: .atomic)
    }

    func add(_ item: UserSelectionExtensionItem) {
        items.insert(item, at: 0)
        save()
    }

    func remove(id: UUID) {
        items.removeAll { $0.id == id }
        save()
    }

    func item(forRowID rowID: String) -> UserSelectionExtensionItem? {
        guard rowID.hasPrefix(UserSelectionExtensionItem.rowIDPrefix) else { return nil }
        let rawUUID = String(rowID.dropFirst(UserSelectionExtensionItem.rowIDPrefix.count))
        guard let uuid = UUID(uuidString: rawUUID) else { return nil }
        return items.first { $0.id == uuid && $0.isEnabled }
    }

    func matchingRows(for snapshot: SelectionSnapshot, query: String) -> [SelectionActionRow] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let selectedExts = Set(snapshot.filePaths.map { URL(fileURLWithPath: $0).pathExtension.lowercased() })
        return items.compactMap { item in
            guard item.isEnabled else { return nil }
            if !item.fileExtensions.isEmpty {
                let allowed = Set(item.fileExtensions.map { $0.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ". ")) })
                if !allowed.isEmpty && selectedExts.isDisjoint(with: allowed) { return nil }
            }
            if !q.isEmpty {
                let hay = "\(item.name) \(item.description)".lowercased()
                guard hay.contains(q) else { return nil }
            }
            return SelectionActionRow(
                id: item.actionRowID,
                title: item.name,
                icon: item.icon.isEmpty ? "bolt.horizontal.circle" : item.icon,
                badge: "User Extension",
                accentColorName: "purple",
                kind: .perform,
                approval: item.executionKind == .aiPrompt
                    ? nil : "run \(item.executionKind.label.lowercased())"
            )
        }
    }

    func execute(
        _ item: UserSelectionExtensionItem,
        fileURL: URL?,
        selectedText: String,
        query: String
    ) async -> String {
        (await executeResult(item, fileURL: fileURL, selectedText: selectedText, query: query)).output
    }

    func executeResult(
        _ item: UserSelectionExtensionItem,
        fileURL: URL?,
        selectedText: String,
        query: String
    ) async -> UserSelectionExtensionItem.ExecutionResult {
        let fileText = fileURL.map { LocalFileTextExtractor.extractText(from: $0) } ?? selectedText
        switch item.executionKind {
        case .aiPrompt:
            let expanded = item.body
                .replacingOccurrences(of: "{file}", with: fileURL?.path ?? "")
                .replacingOccurrences(of: "{selection}", with: String(fileText.prefix(12_000)))
                .replacingOccurrences(of: "{text}", with: String(fileText.prefix(12_000)))
                .replacingOccurrences(of: "{query}", with: query)
            let promptText = expanded.contains(fileText.prefix(80)) || fileText.isEmpty
                ? expanded
                : "\(expanded)\n\n---\nContent:\n\(String(fileText.prefix(12_000)))"
            do {
                let output = try await PanelAssistant.ask(
                    promptText,
                    title: item.name,
                    subtitle: item.description,
                    extraPrompt: "Return clean, direct output ready to read or copy.",
                    history: [],
                    provider: AppSettings.shared.selectedAIProvider
                )
                return UserSelectionExtensionItem.ExecutionResult(output: output, succeeded: !output.isEmpty)
            } catch {
                return UserSelectionExtensionItem.ExecutionResult(output: "AI error: \(error.localizedDescription)", succeeded: false)
            }

        case .bash, .python, .applescript:
            let processBox = UserSelectionProcessBox()
            return await withTaskCancellationHandler(operation: {
                await Task.detached(priority: .userInitiated) {
                let process = Process()
                var env = ProcessInfo.processInfo.environment
                env["CD_FILE"] = fileURL?.path ?? ""
                env["CD_TEXT"] = String(fileText.prefix(32_000))
                env["CD_SELECTION"] = String(fileText.prefix(32_000))
                env["CD_QUERY"] = query
                process.environment = env

                switch item.executionKind {
                case .bash:
                    process.executableURL = URL(fileURLWithPath: "/bin/zsh")
                    process.arguments = ["-lc", item.body]
                case .python:
                    process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
                    process.arguments = ["-c", item.body]
                case .applescript:
                    process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                    process.arguments = ["-e", item.body]
                case .aiPrompt:
                    break
                }

                let out = Pipe()
                let err = Pipe()
                process.standardOutput = out
                process.standardError = err
                process.standardInput = FileHandle.nullDevice
                do {
                    processBox.set(process)
                    try process.run()
                    process.waitUntilExit()
                    processBox.clear()
                    let outStr = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                    let errStr = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                    let combined = outStr.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !combined.isEmpty {
                        return UserSelectionExtensionItem.ExecutionResult(output: combined, succeeded: process.terminationStatus == 0)
                    }
                    let errTrimmed = errStr.trimmingCharacters(in: .whitespacesAndNewlines)
                    return UserSelectionExtensionItem.ExecutionResult(
                        output: errTrimmed.isEmpty ? "(Completed with no output)" : errTrimmed,
                        succeeded: process.terminationStatus == 0)
                } catch {
                    processBox.clear()
                    return UserSelectionExtensionItem.ExecutionResult(output: "Execution error: \(error.localizedDescription)", succeeded: false)
                }
                }.value
            }, onCancel: {
                processBox.terminate()
            })
        }
    }
}

// MARK: - Studio Target & State

enum ExtensionStudioTarget: String, CaseIterable, Identifiable {
    case globalCommand = "global"
    case selectionExtension = "selection"
    case appPlugin = "appPlugin"
    case notchAction = "notch"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .globalCommand: return "Global Command"
        case .selectionExtension: return "Selection Action"
        case .appPlugin: return "App Plugin"
        case .notchAction: return "Notch Action"
        }
    }

    var symbol: String {
        switch self {
        case .globalCommand: return "command.square.fill"
        case .selectionExtension: return "sparkles.rectangle.stack"
        case .appPlugin: return "shippingbox.fill"
        case .notchAction: return "menubar.dock.rectangle"
        }
    }
}

enum ExtensionStudioPackMode: String, CaseIterable, Identifiable {
    case createNew = "create"
    case upgradeExisting = "upgrade"
    case importRaycast = "raycast"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .createNew: return "Create"
        case .upgradeExisting: return "Upgrade AI"
        case .importRaycast: return "Import Raycast"
        }
    }

    var symbol: String {
        switch self {
        case .createNew: return "plus.square"
        case .upgradeExisting: return "wand.and.stars"
        case .importRaycast: return "square.and.arrow.down"
        }
    }
}

// MARK: - Unified In-Sheet Studio View (`680 × 440`)

struct ExtensionStudioBoardCard: View {
    var prompt: AppChatPromptModel?
    @ObservedObject var studio = ExtensionStudioModel.shared
    @ObservedObject private var pluginCreator = ExtensionStudioModel.shared.pluginCreator
    @ObservedObject private var notchPins = NotchPinStore.shared
    @ObservedObject private var adapterManager = AppAdapterManager.shared
    @ObservedObject private var v3Registry = DoraxPackV3Registry.shared
    @ObservedObject private var commandRecords = SystemCommandsRegistryObserver.shared
    @ObservedObject private var selectionRecords = UserSelectionExtensionStore.shared
    @Environment(\.sharesOneCard) private var sharesOneCard

    var onCloseOverride: (() -> Void)? = nil

    private var isWindowHosted: Bool { prompt == nil }

    private func replaceDraft(_ action: () -> Void) {
        guard !studio.isBusy, !studio.isSaving else { return }
        if studio.hasUnsavedChanges {
            let alert = NSAlert()
            alert.messageText = "Discard the current Studio draft?"
            alert.informativeText = "Keep editing to preserve your work, or discard it before opening another item."
            alert.addButton(withTitle: "Keep Editing")
            alert.addButton(withTitle: "Discard Draft")
            guard alert.runModal() == .alertSecondButtonReturn else { return }
        }
        action()
    }

    private func closeStudio() {
        if studio.hasUnsavedChanges {
            let alert = NSAlert()
            alert.messageText = "Keep your Studio draft?"
            alert.informativeText = "You can reopen this draft in the launcher or the Creator window."
            alert.addButton(withTitle: "Keep Draft and Close")
            alert.addButton(withTitle: "Keep Editing")
            alert.addButton(withTitle: "Discard and Close")
            switch alert.runModal() {
            case .alertFirstButtonReturn: break
            case .alertThirdButtonReturn: guard studio.discardDraft() else { return }
            default: return
            }
        }
        if let onCloseOverride { onCloseOverride() }
        else { _ = prompt?.leaveScopeForGlobal() }
    }

    private var draftMenu: some View {
        let _ = commandRecords.revision
        return Menu("Draft") {
            Button("New Draft") { replaceDraft { studio.discardDraft() } }
            Menu("Edit Command") {
                ForEach(SystemCommandsRegistry.shared.commands) { command in
                    Button(command.name) { replaceDraft { studio.open(command: command) } }
                }
            }
            Menu("Edit Selection Action") {
                ForEach(selectionRecords.items) { item in
                    Button(item.name) { replaceDraft { studio.open(selection: item) } }
                }
            }
            Menu("Upgrade Pack") {
                ForEach(v3Registry.packs) { pack in
                    Button(pack.name) {
                        replaceDraft {
                            studio.discardDraft()
                            studio.configure(initialTarget: .appPlugin, upgradePackID: pack.id, packStudioMode: .upgradeExisting)
                        }
                    }
                }
            }
        }
        .controlSize(.small)
    }


    private func generateFromWindow() {
        let request = studio.windowQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !request.isEmpty, !studio.isGeneratingAI else { return }
        studio.windowQuery = ""
        Task { await studio.generateWithAI(prompt: request) }
    }

    private var activeAppBundleID: String {
        if !studio.targetBundleID.isEmpty { return studio.targetBundleID }
        return AppDelegate.shared?.previousFrontmostApp?.bundleIdentifier ?? "com.apple.finder"
    }

    private var activeBrowserApp: NSRunningApplication? {
        if !studio.targetBundleID.isEmpty,
           let matched = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == studio.targetBundleID && !$0.isTerminated })
        {
            return matched
        }
        return AppDelegate.shared?.previousFrontmostApp
    }

    private var activeFrontmostContextLabel: String {
        if let url = DoraxContextBridge.activeBrowserURL(for: activeBrowserApp) {
            let host = DoraxPackScope.normalizedHost(from: url)
            if !host.isEmpty { return host }
        }
        return AppDelegate.shared?.previousFrontmostApp?.localizedName ?? "Frontmost App"
    }

    var body: some View {
        VStack(spacing: 0) {
            if isWindowHosted {
                HStack(spacing: 12) {
                    Picker("Extension type", selection: $studio.target) {
                        ForEach(ExtensionStudioTarget.allCases) { target in
                            Text(target.title).tag(target)
                        }
                    }
                    .disabled(studio.isBusy || studio.isSaving)
                    TextField("Describe what to build", text: $studio.windowQuery)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(generateFromWindow)
                    Button("Generate", action: generateFromWindow)
                        .disabled(studio.isGeneratingAI || studio.windowQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(14)
            }
            // Split Two-Column Body: Left = Authoring Form, Right = Live Preview / Notch Pins / Dry Run
            // (Mode switching lives in the unified top bar right-end dropdown & `→` on empty input.)
            HStack(alignment: .top, spacing: 0) {
                leftEditorColumn
                    .frame(width: 356)
                    .disabled(studio.isBusy || studio.isSaving)
                Rectangle().fill(Color.white.opacity(0.08)).frame(width: 1)
                rightPreviewColumn
                    .frame(maxWidth: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            studioFooter
        }
        .frame(width: isWindowHosted ? nil : 680, height: isWindowHosted ? nil : 440, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .background {
            if sharesOneCard {
                Rectangle().fill(Color.white.opacity(0.10)).frame(height: 1)
                    .frame(maxHeight: .infinity, alignment: .top)
            } else {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Color(nsColor: .windowBackgroundColor).opacity(0.75))
                    .background(GlassBackground(cornerRadius: 22, isDark: nil))
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.35), radius: 20, y: 10)
            }
        }
        .onAppear {
            guard let prompt else { return }
            syncHeaderBar()
            ScopedListKeyBridge.shared.stepHeaderMode = { delta in
                guard !studio.isBusy else { return false }
                let all = ExtensionStudioTarget.allCases
                guard let idx = all.firstIndex(of: studio.target) else { return false }
                if delta > 0 {
                    let next = all[(idx + 1) % all.count]
                    withAnimation(FluidMotion.selectionGlide) {
                        studio.target = next
                    }
                    syncHeaderBar()
                    return true
                } else {
                    guard idx > 0 else { return false }
                    let prev = all[idx - 1]
                    withAnimation(FluidMotion.selectionGlide) {
                        studio.target = prev
                    }
                    syncHeaderBar()
                    return true
                }
            }
            ScopedListKeyBridge.shared.run = {
                let typed = prompt.query.trimmingCharacters(in: .whitespacesAndNewlines)
                if !typed.isEmpty {
                    let req = typed
                    prompt.query = ""
                    Task { await studio.generateWithAI(prompt: req) }
                    return true
                }
                return studio.saveCurrent()
            }
        }
        .onChange(of: pluginCreator.text) { _, text in
            if let synthesis = studio.v3Synthesis, text != synthesis.packJSONText {
                studio.statusIsError = true
                studio.statusMessage = "Manifest changed. Regenerate and review before installing; your edits are preserved."
            }
        }
        .onChange(of: studio.target) { _, _ in syncHeaderBar() }
        .onChange(of: studio.isGeneratingAI) { _, _ in syncHeaderBar() }
        .onDisappear {
            guard !isWindowHosted else { return }
            ScopedListKeyBridge.shared.run = nil
            ScopedListKeyBridge.shared.stepHeaderMode = nil
            ExtensionHeaderBarState.shared.reset(ifMatching: "studio")
        }
    }

    private func syncHeaderBar() {
        guard let prompt else { return }
        ExtensionHeaderBarState.shared.update(
            id: "studio",
            title: "Create Extension",
            icon: "wand.and.stars",
            filterOptions: ExtensionStudioTarget.allCases.map(\.title),
            selectedFilter: studio.target.title,
            isRefreshing: studio.isGeneratingAI,
            placeholder: "Describe what to build (↵)",
            onBack: { closeStudio() },
            onSelectFilter: { chosen in
                guard !studio.isBusy else { return }
                if let match = ExtensionStudioTarget.allCases.first(where: { $0.title == chosen }) {
                    withAnimation(FluidMotion.selectionGlide) {
                        studio.target = match
                    }
                    syncHeaderBar()
                }
            })
    }

    // MARK: Left Column — Editor

    @ViewBuilder
    private var leftEditorColumn: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    draftMenu
                    Spacer()
                    if studio.hasUnsavedChanges { Text("Unsaved draft").font(.caption).foregroundStyle(.secondary) }
                }
                if studio.target == .appPlugin {
                    // Phase 1 & 2 Sub-Mode Bar: Create | Upgrade AI | Import Raycast
                    HStack(spacing: 5) {
                        ForEach(ExtensionStudioPackMode.allCases) { mode in
                            Button {
                                studio.packStudioMode = mode
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: mode.symbol)
                                        .font(.system(size: 9.5, weight: .semibold))
                                    Text(mode.title)
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .lineLimit(1)
                                        .fixedSize(horizontal: true, vertical: false)
                                }
                                .foregroundStyle(studio.packStudioMode == mode ? Color.accentColor : .secondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .frame(maxWidth: .infinity)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(studio.packStudioMode == mode ? Color.accentColor.opacity(0.18) : Color.white.opacity(0.05))
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    switch studio.packStudioMode {
                    case .createNew:
                        HStack(spacing: 6) {
                            Text("Target")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Picker("", selection: $studio.targetBundleID) {
                                Text("Frontmost").tag("")
                                if !studio.targetBundleID.isEmpty,
                                   !adapterManager.adapters.contains(where: { $0.bundleId == studio.targetBundleID })
                                {
                                    Text(AppDelegate.shared?.previousFrontmostApp?.localizedName ?? studio.targetBundleID)
                                        .tag(studio.targetBundleID)
                                }
                                ForEach(adapterManager.adapters.filter { !$0.bundleId.isEmpty }, id: \.bundleId) { a in
                                    Text(a.appName.isEmpty ? a.bundleId : a.appName).tag(a.bundleId)
                                }
                            }
                            .labelsHidden()
                            .controlSize(.small)
                            .frame(maxWidth: 100)
                            .onChange(of: studio.targetBundleID) { _, bid in
                                studio.pluginCreator.selectedTargetBundleID = bid
                            }
                            Spacer(minLength: 4)
                            Button {
                                guard !studio.isBusy else { return }
                                studio.isSynthesizingV3 = true
                                Task {
                                    let activeURL = DoraxContextBridge.activeBrowserURL(for: activeBrowserApp)
                                    let res = await DoraxPackV3Builder.buildForTarget(
                                        bundleID: activeAppBundleID,
                                        appName: activeFrontmostContextLabel,
                                        activeURL: activeURL,
                                        template: nil)
                                    studio.v3Synthesis = res
                                    pluginCreator.text = res.packJSONText
                                    studio.isSynthesizingV3 = false
                                }
                            } label: {
                                Label(
                                    studio.isSynthesizingV3 ? "Building v3…" : "Create for \(activeFrontmostContextLabel)",
                                    systemImage: "wand.and.stars"
                                )
                                .font(.system(size: 10.5, weight: .semibold))
                                .lineLimit(1)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }

                        // Starter Templates Strip (.doraxpack v3)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(DoraxPackV3Template.allCases) { tpl in
                                    Button {
                                        studio.selectedV3Template = tpl
                                        guard !studio.isBusy else { return }
                                        studio.isSynthesizingV3 = true
                                        Task {
                                            let activeURL = DoraxContextBridge.activeBrowserURL(for: activeBrowserApp)
                                            let res = await DoraxPackV3Builder.buildForTarget(
                                                bundleID: activeAppBundleID,
                                                appName: activeFrontmostContextLabel,
                                                activeURL: activeURL,
                                                template: tpl)
                                            studio.v3Synthesis = res
                                            pluginCreator.text = res.packJSONText
                                            studio.isSynthesizingV3 = false
                                        }
                                    } label: {
                                        Label(tpl.title, systemImage: tpl.icon)
                                            .font(.system(size: 10, weight: .medium))
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 4)
                                            .background(
                                                RoundedRectangle(cornerRadius: 6)
                                                    .fill(studio.selectedV3Template == tpl ? Color.accentColor.opacity(0.2) : Color.white.opacity(0.06))
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        Text("pack.json (.doraxpack v3)")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                        TextEditor(text: $pluginCreator.text)
                            .font(.system(size: 11, design: .monospaced))
                            .scrollContentBackground(.hidden)
                            .padding(8)
                            .frame(height: 156)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Color.black.opacity(0.22))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.09), lineWidth: 1)
                            )

                    case .upgradeExisting:
                        UpgradePackStudioLeftView(
                            studio: studio,
                            v3Registry: v3Registry,
                            upgradePatch: $studio.upgradePatch,
                            isProposingUpgrade: $studio.isProposingUpgrade)

                    case .importRaycast:
                        ImportRaycastStudioLeftView(
                            studio: studio,
                            v3Registry: v3Registry,
                            raycastImportResult: $studio.raycastImportResult,
                            isImportingRaycast: $studio.isImportingRaycast)
                    }
                } else {
                    if studio.target == .globalCommand {
                        Button {
                            withAnimation(FluidMotion.selectionGlide) {
                                studio.target = .appPlugin
                                studio.packStudioMode = .importRaycast
                                studio.raycastScopeMode = .globalOnly
                                studio.raycastMergeTargetPackID = ""
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "square.and.arrow.down")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(Color.accentColor)
                                Text("Import Raycast Extension or Script")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.primary.opacity(0.92))
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                Image(systemName: "arrow.right")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Color.primary.opacity(0.06))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.09), lineWidth: 0.75)
                            )
                        }
                        .buttonStyle(.plain)
                    }

                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Icon")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.secondary)
                            HStack(spacing: 6) {
                                SpotlightCommandBadgeIcon(
                                    symbol: studio.icon.isEmpty ? "sparkles" : studio.icon,
                                    size: 28
                                )
                                TextField("sparkles", text: $studio.icon)
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .padding(.horizontal, 8)
                                    .frame(width: 90, height: 28)
                                    .background(Color.black.opacity(0.20), in: RoundedRectangle(cornerRadius: 7))
                            }
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Name")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.secondary)
                            TextField("Short command title", text: $studio.name)
                                .textFieldStyle(.plain)
                                .font(.system(size: 12.5, weight: .medium))
                                .padding(.horizontal, 8)
                                .frame(height: 28)
                                .background(Color.black.opacity(0.20), in: RoundedRectangle(cornerRadius: 7))
                        }
                    }

                    if studio.target == .selectionExtension {
                        HStack(spacing: 8) {
                            Picker("Runner", selection: $studio.selectionExecKind) {
                                ForEach(UserSelectionExtensionItem.ExecutionKind.allCases) { k in
                                    Text(k.label).tag(k)
                                }
                            }
                            .controlSize(.small)
                            TextField("Exts (blank=all, or pdf,txt)", text: $studio.fileFilterText)
                                .textFieldStyle(.plain)
                                .font(.system(size: 11.5))
                                .padding(.horizontal, 8)
                                .frame(height: 26)
                                .background(Color.black.opacity(0.20), in: RoundedRectangle(cornerRadius: 6))
                        }
                        Picker("Output", selection: $studio.selectionOutputPresentation) {
                            ForEach(UserSelectionExtensionItem.OutputPresentation.allCases) { mode in
                                Text(mode.label).tag(mode)
                            }
                        }
                        .controlSize(.small)
                    } else {
                        HStack(spacing: 8) {
                            Picker("Type", selection: $studio.globalCommandMode) {
                                Text("Shell Script").tag("bash")
                                Text("Live List (JSON)").tag("list")
                                Text("AI Command").tag("aiPrompt")
                                Text("Quicklink URL").tag("url")
                            }
                            .controlSize(.small)
                            TextField("Keywords / Alias", text: $studio.keywordsText)
                                .textFieldStyle(.plain)
                                .font(.system(size: 11.5))
                                .padding(.horizontal, 8)
                                .frame(height: 26)
                                .background(Color.black.opacity(0.20), in: RoundedRectangle(cornerRadius: 6))
                        }
                    }

                    Text(editorLabel)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)

                    TextEditor(text: $studio.scriptOrPrompt)
                        .font(.system(size: 11.5, design: .monospaced))
                        .scrollContentBackground(.hidden)
                        .padding(8)
                        .frame(height: 168)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.black.opacity(0.22))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.09), lineWidth: 1)
                        )

                    if studio.target == .notchAction {
                        Label("Pinned automatically to Dynamic Notch for \(activeFrontmostContextLabel)", systemImage: "menubar.dock.rectangle")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.purple)
                    } else {
                        Toggle("Also pin to Dynamic Island Notch for frontmost app", isOn: $studio.pinToNotchOnSave)
                            .toggleStyle(.checkbox)
                            .font(.system(size: 11.5))
                    }
                }
            }
            .padding(14)
        }
    }

    private var editorLabel: String {
        if studio.target == .selectionExtension {
            let outputHint = studio.selectionOutputPresentation == .copyToClipboard
                ? "Successful output copies to clipboard"
                : "Output opens in Result Sheet"
            return studio.selectionExecKind == .aiPrompt
                ? "AI Prompt (uses {selection}, {file}, {query}) — \(outputHint)"
                : "Script (uses $CD_FILE, $CD_TEXT, $CD_QUERY) — \(outputHint)"
        }
        switch studio.globalCommandMode {
        case "url": return "Quicklink URL (use {query} for search terms)"
        case "list": return "Rows Script — print {\"id\":\"...\",\"title\":\"...\",\"badge\":\"...\"} per line"
        case "aiPrompt": return "AI Prompt Template (uses $CD_QUERY, $CD_TEXT)"
        default: return "Shell Command (uses $CD_QUERY)"
        }
    }

    // MARK: Right Column — Live Preview, Notch Pin Manager & Test Runner

    @ViewBuilder
    private var rightPreviewColumn: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 10) {
                if let msg = studio.statusMessage {
                    HStack(alignment: .top, spacing: 7) {
                        Image(systemName: studio.statusIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(studio.statusIsError ? .orange : .green)
                            .padding(.top, 1)
                        Text(msg)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(studio.statusIsError ? Color.orange : Color.green)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        (studio.statusIsError ? Color.orange : Color.green).opacity(0.12),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder((studio.statusIsError ? Color.orange : Color.green).opacity(0.22), lineWidth: 0.75)
                    )
                }

                if studio.target == .notchAction {
                    notchPinManagerCard
                }

                if studio.target == .appPlugin, studio.packStudioMode == .upgradeExisting, let patch = studio.upgradePatch {
                    UpgradePatchReviewCardView(
                        patch: patch,
                        studio: studio,
                        v3Registry: v3Registry,
                        upgradePatch: $studio.upgradePatch)
                } else if studio.target == .appPlugin, studio.packStudioMode == .importRaycast, let imported = studio.raycastImportResult {
                    RaycastImportReviewCardView(
                        imported: imported,
                        studio: studio,
                        v3Registry: v3Registry,
                        raycastImportResult: $studio.raycastImportResult,
                        onInstalledTryCommand: { packID, cmdID in
                            if let p = v3Registry.pack(id: packID),
                               let cmd = p.metadata.commands?.first(where: { $0.id == cmdID })
                            {
                                prompt?.scopeIntoV3Command(
                                    DoraxBoundCommand(pack: p, command: cmd, sectionTitle: p.name, isContextual: false))
                            }
                        })
                } else if studio.target == .appPlugin, studio.packStudioMode == .upgradeExisting,
                          let activePack = v3Registry.pack(id: studio.selectedUpgradePackID) ?? v3Registry.packs.first
                {
                    VStack(alignment: .leading, spacing: 6) {
                        Label(activePack.name, systemImage: activePack.metadata.icon)
                            .font(.system(size: 13, weight: .semibold))
                        Text(activePack.metadata.description)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                        HStack(spacing: 8) {
                            Text("v\(activePack.metadata.version)")
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Color.white.opacity(0.08), in: Capsule())
                            Text("\((activePack.metadata.commands ?? []).count) commands")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                        Text("Describe what to add or change on the left, then click Propose Upgrade with AI.")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
                } else if studio.target == .appPlugin, studio.packStudioMode == .importRaycast {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Raycast Import Ready", systemImage: "square.and.arrow.down")
                            .font(.system(size: 13, weight: .semibold))
                        Text("Supports # @raycast.* script commands (.sh, .py, .applescript), local Raycast extension folders (package.json), and Raycast Store / GitHub URLs.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
                } else if studio.target == .appPlugin, let syn = studio.v3Synthesis {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Label(syn.review.packName, systemImage: syn.pack.metadata.icon)
                                .font(.system(size: 13, weight: .semibold))
                            Spacer()
                            Text("v3 · \(syn.review.targetLabel)")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.secondary)
                        }

                        // 1. Schema & Diagnostic Check
                        let errs = syn.review.diagnostics.filter { $0.severity == .error }
                        HStack(spacing: 6) {
                            Image(systemName: errs.isEmpty ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(errs.isEmpty ? .green : .orange)
                            Text(errs.isEmpty
                                ? "Schema & Diagnostics: 0 errors"
                                : "\(errs.count) diagnostic error(s)")
                                .font(.system(size: 11, weight: .medium))
                        }

                        // 2. Permission & Hook Review Card
                        if !syn.review.contextFieldsRead.isEmpty || !syn.review.hookSummaries.isEmpty || !syn.review.domains.isEmpty {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Permissions & Hooks Review")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                if !syn.review.domains.isEmpty {
                                    Text("Domains: \(syn.review.domains.joined(separator: ", "))")
                                        .font(.system(size: 10.5))
                                }
                                if !syn.review.contextFieldsRead.isEmpty {
                                    Text("Context: \(syn.review.contextFieldsRead.joined(separator: ", "))")
                                        .font(.system(size: 10.5))
                                }
                                ForEach(syn.review.hookSummaries, id: \.self) { h in
                                    Text("Hook: \(h)").font(.system(size: 10.5)).foregroundStyle(.orange)
                                }
                            }
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.black.opacity(0.18), in: RoundedRectangle(cornerRadius: 8))
                        }

                        // 3. Read-Only Live Dry Run Preview
                        if let dry = syn.review.dryRunOutput {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Live Dry-Run Preview (\(dry.items.count) items)")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                ForEach(dry.items.prefix(3)) { item in
                                    HStack(spacing: 6) {
                                        Image(systemName: item.icon ?? "sparkles").font(.system(size: 10))
                                        Text(item.title).font(.system(size: 11)).lineLimit(1)
                                        Spacer()
                                    }
                                }
                                if let detail = dry.detail, dry.items.isEmpty {
                                    Text(String(detail.markdown.prefix(160)))
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .lineLimit(3)
                                }
                            }
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                        }

                        // 4. One-Click Install
                        HStack(spacing: 8) {
                            Button("Install Pack (.doraxpack v3)") { _ = studio.saveCurrent() }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(!studio.canSaveCurrent || studio.isSaving)

                            Button("Dismiss") { studio.v3Synthesis = nil }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }
                    }
                    .padding(10)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
                } else if studio.target == .appPlugin, let pending = studio.pluginCreator.pendingPackResult {
                    OwnerReviewCardView(
                        card: pending.reviewCard,
                        errorMessage: studio.pluginCreator.packBuildError,
                        onApprove: {
                            _ = try? studio.pluginCreator.approvePendingPack()
                            studio.statusMessage = studio.pluginCreator.packInstallStatus
                        },
                        onDismiss: {
                            studio.pluginCreator.dismissPendingPack()
                        }
                    )
                } else if studio.target == .appPlugin, let manifest = studio.pluginCreator.previewManifest {
                    VStack(alignment: .leading, spacing: 6) {
                        Label(manifest.name, systemImage: manifest.icon)
                            .font(.system(size: 13, weight: .semibold))
                        Text(manifest.description)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                        if !manifest.declaredPresentations.isEmpty {
                            PluginPreviewHarness(manifest: manifest, live: studio.pluginCreator.live)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
                } else {
                    // Live Result Row Preview
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Live Result Sheet Preview")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                        HStack(spacing: 10) {
                            SpotlightCommandBadgeIcon(
                                symbol: studio.icon.isEmpty ? "sparkles" : studio.icon,
                                size: 32
                            )
                            VStack(alignment: .leading, spacing: 1) {
                                Text(studio.name.isEmpty ? "Untitled Extension" : studio.name)
                                    .font(.system(size: 13, weight: .semibold))
                                    .lineLimit(1)
                                Text(studio.target.title)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "return")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                        .padding(10)
                        .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
                    }
                }

                // Dry-Run Output Box
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Dry-Run Output")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button {
                            Task { await studio.runDryTest() }
                        } label: {
                            Label(studio.isTesting ? "Running…" : "Test Run", systemImage: "play.fill")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(studio.isTesting)
                    }
                    Text(studio.testOutput.isEmpty
                        ? "Click Test Run to verify output inside this sheet before saving."
                        : studio.testOutput)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(studio.testOutput.isEmpty ? .secondary : .primary)
                        .textSelection(.enabled)
                        .padding(8)
                        .frame(maxWidth: .infinity, minHeight: 90, alignment: .topLeading)
                        .background(Color.black.opacity(0.20), in: RoundedRectangle(cornerRadius: 8))
                }
            }
            .padding(14)
        }
    }

    private var notchPinManagerCard: some View {
        let bid = activeAppBundleID
        let caps = CapabilityRegistry.shared.capabilities(for: bid).prefix(10)
        let count = notchPins.pinnedIDs(for: bid).count
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("Dynamic Notch Quick Actions (\(count)/\(NotchPinStore.maxPinsPerApp))", systemImage: "menubar.dock.rectangle")
                    .font(.system(size: 11, weight: .semibold))
                Spacer()
                Text(bid.components(separatedBy: ".").last ?? bid)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(caps), id: \.id) { cap in
                let pinned = notchPins.isPinned(cap.id, for: bid)
                Button {
                    notchPins.toggle(cap.id, for: bid)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: pinned ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 12))
                            .foregroundStyle(pinned ? Color.accentColor : .secondary)
                        Text(cap.title)
                            .font(.system(size: 11.5, weight: .medium))
                            .lineLimit(1)
                        Spacer()
                    }
                    .padding(.vertical, 3)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: Footer

    private var studioFooter: some View {
        VStack(spacing: 0) {
            Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1)
            HStack(spacing: 8) {
                BoardFooter.pill {
                    Button {
                        closeStudio()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(.secondary)
                            Text("AI Extension & Plugin Studio")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                if !isWindowHosted {
                    Button("Open in Window") { GeneralChatWindowController.shared.showCreator() }
                        .buttonStyle(.borderless)
                        .font(.caption)
                }

                if let prompt, !prompt.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    BoardFooter.pill {
                        Button {
                            let req = prompt.query
                            prompt.query = ""
                            Task { await studio.generateWithAI(prompt: req) }
                        } label: {
                            BoardFooter.action("Generate with AI", keys: ["↩"])
                        }
                        .buttonStyle(.plain)
                    }
                }

                BoardFooter.pill {
                    Button {
                        _ = studio.saveCurrent()
                    } label: {
                        BoardFooter.action(primarySaveTitle, keys: ["⌘", "↩"])
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!studio.canSaveCurrent || studio.isSaving)
                }
            }
            .padding(.horizontal, 12)
            .frame(height: BoardFooter.height - 1)
        }
        .frame(height: BoardFooter.height)
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.55))
    }

    private var primarySaveTitle: String {
        if studio.target == .appPlugin {
            if studio.packStudioMode == .upgradeExisting, studio.upgradePatch != nil { return "Apply Upgrade" }
            if studio.packStudioMode == .importRaycast, let imp = studio.raycastImportResult {
                return imp.patch != nil ? "Merge & Install" : "Install Extension"
            }
            if studio.packStudioMode == .createNew, studio.v3Synthesis != nil { return "Install Pack (v3)" }
        }
        if studio.target == .notchAction { return "Save & Pin to Notch" }
        return "Save & Install"
    }


}
