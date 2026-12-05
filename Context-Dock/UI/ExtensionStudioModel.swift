import AppKit
import Combine
import SwiftUI

@MainActor
final class ExtensionStudioModel: ObservableObject {
    static let shared = ExtensionStudioModel()

    @Published var target: ExtensionStudioTarget = .globalCommand
    @Published var packStudioMode: ExtensionStudioPackMode = .createNew
    @Published var selectedUpgradePackID: String = ""
    @Published var upgradeInstruction: String = ""
    @Published var raycastSourceText: String = ""
    @Published var raycastMergeTargetPackID: String = ""
    @Published var raycastScopeMode: RaycastImportScopeMode = .globalOnly
    @Published var raycastTargetBundleID: String = ""
    @Published var raycastTargetDomain: String = ""
    @Published var name: String = ""
    @Published var icon: String = "sparkles"
    @Published var keywordsText: String = ""
    @Published var fileFilterText: String = ""   // e.g. "pdf, txt" for Selection Action
    @Published var globalCommandMode: String = "bash" // "bash" | "aiPrompt" | "url" | "list"
    @Published var selectionExecKind: UserSelectionExtensionItem.ExecutionKind = .aiPrompt
    @Published var scriptOrPrompt: String = ""
    @Published var targetBundleID: String = ""
    @Published var pinToNotchOnSave: Bool = false

    @Published var isGeneratingAI = false
    @Published var isTesting = false
    @Published var testOutput: String = ""
    @Published var statusMessage: String?
    @Published var statusIsError: Bool = false
    @Published var previewContextFileURL: URL?

    @Published var selectedV3Template: DoraxPackV3Template = .appCompanion
    @Published var v3Synthesis: DoraxPackV3SynthesisResult? = nil
    @Published var isSynthesizingV3: Bool = false
    @Published var upgradePatch: DoraxPackV3Patch? = nil
    @Published var isProposingUpgrade: Bool = false
    @Published var raycastImportResult: RaycastImportResult? = nil
    @Published var isImportingRaycast: Bool = false


    @Published private(set) var isSaving = false
    @Published var windowQuery = ""
    private var commandID = UUID()
    private var selectionID = UUID()
    private var originalCommand: SystemCommand?
    private var originalSelection: UserSelectionExtensionItem?
    private var cleanFingerprint = ""
    private let commandPersistence: ((SystemCommand) throws -> Void)?
    private let selectionPersistence: ((UserSelectionExtensionItem) throws -> Void)?

    init(
        persistCommand: ((SystemCommand) throws -> Void)? = nil,
        persistSelection: ((UserSelectionExtensionItem) throws -> Void)? = nil
    ) {
        commandPersistence = persistCommand
        selectionPersistence = persistSelection
        markSaved()
    }

    private var fingerprint: String {
        [target.rawValue, packStudioMode.rawValue, name, icon, keywordsText, fileFilterText,
         globalCommandMode, selectionExecKind.rawValue, scriptOrPrompt, targetBundleID,
         String(pinToNotchOnSave), pluginCreator.text, pluginCreator.request, windowQuery,
         selectedUpgradePackID, upgradeInstruction, raycastSourceText, raycastMergeTargetPackID,
         raycastTargetBundleID, raycastTargetDomain, raycastScopeMode.rawValue,
         v3Synthesis?.packJSONText ?? "", upgradePatch?.updatedPackJSON ?? "",
         raycastImportResult?.synthesis?.packJSONText ?? "",
         raycastImportResult?.patch?.updatedPackJSON ?? ""].joined(separator: "\u{0}")
    }

    var isBusy: Bool {
        isGeneratingAI || isSynthesizingV3 || isProposingUpgrade || isImportingRaycast
            || isTesting || pluginCreator.isDrafting || pluginCreator.isBuildingPack || pluginCreator.isRunning
    }

    var hasUnsavedChanges: Bool { fingerprint != cleanFingerprint }
    private func markSaved() { cleanFingerprint = fingerprint }
    func markManifestSaved() { markSaved() }

    var canSaveCurrent: Bool {
        guard !isBusy else { return false }
        if target == .appPlugin {
            switch packStudioMode {
            case .upgradeExisting:
                guard let patch = upgradePatch else { return false }
                return !patch.hasBlockingErrors && DoraxPackV3Registry.shared.pack(id: patch.packID) != nil
            case .importRaycast:
                guard let imported = raycastImportResult else { return false }
                if let patch = imported.patch {
                    return !patch.hasBlockingErrors && DoraxPackV3Registry.shared.pack(id: patch.packID) != nil
                }
                return imported.synthesis.map { !$0.review.hasBlockingErrors } ?? false
            case .createNew:
                if let synthesis = v3Synthesis {
                    return !synthesis.review.hasBlockingErrors && pluginCreator.text == synthesis.packJSONText
                }
                return canSaveManifest

            }
        }
        if target == .notchAction, name.isEmpty, pluginCreator.text != PluginCreatorPane.starter {
            return pluginCreator.canSave
        }
        return !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !scriptOrPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var canSaveManifest: Bool {
        guard target == .appPlugin, !pluginCreator.isDrafting, !pluginCreator.isBuildingPack else { return false }
        if let data = pluginCreator.text.data(using: .utf8),
           let meta = try? JSONDecoder().decode(DoraxPackMetadata.self, from: data), meta.isV3 {
            return DoraxPackV3Registry.shared.pack(id: meta.id) != nil
        }
        return pluginCreator.canSave
    }

    @discardableResult
    func saveManifest() -> Bool {
        guard !isSaving else { return false }
        guard canSaveManifest else { return fail("Fix the manifest diagnostics before saving.") }
        isSaving = true
        statusIsError = false
        defer { isSaving = false }
        let saved = saveDraft()
        if saved { markSaved() }
        else { statusIsError = true }
        return saved
    }

    @discardableResult
    private func fail(_ message: String) -> Bool {
        statusMessage = message
        statusIsError = true
        return false
    }

    @discardableResult
    func discardDraft() -> Bool {
        guard !isBusy, !isSaving else { return fail("Wait for the current operation before replacing this draft.") }
        target = .globalCommand
        packStudioMode = .createNew
        name = ""; icon = "sparkles"; keywordsText = ""; fileFilterText = ""
        globalCommandMode = "bash"; selectionExecKind = .aiPrompt; scriptOrPrompt = ""
        targetBundleID = ""; pinToNotchOnSave = false; windowQuery = ""
        raycastScopeMode = .globalOnly; selectedV3Template = .appCompanion
        selectedUpgradePackID = ""; upgradeInstruction = ""; raycastSourceText = ""
        raycastMergeTargetPackID = ""; raycastTargetBundleID = ""; raycastTargetDomain = ""
        previewContextFileURL = nil; statusMessage = nil; statusIsError = false; testOutput = ""
        v3Synthesis = nil; upgradePatch = nil; raycastImportResult = nil
        pluginCreator.open(nil)
        commandID = UUID(); selectionID = UUID()
        originalCommand = nil; originalSelection = nil
        markSaved()
        return true
    }

    func open(command: SystemCommand) {
        guard discardDraft() else { return }
        originalCommand = command
        commandID = command.id
        name = command.name; icon = command.icon; keywordsText = command.keywords.joined(separator: ", ")
        globalCommandMode = command.behavesAsPanel ? "list" : command.scriptType
        scriptOrPrompt = command.script
        markSaved()
    }

    func open(selection: UserSelectionExtensionItem) {
        guard discardDraft() else { return }
        target = .selectionExtension
        originalSelection = selection; selectionID = selection.id
        name = selection.name; icon = selection.icon; fileFilterText = selection.fileExtensions.joined(separator: ", ")
        selectionExecKind = selection.executionKind; scriptOrPrompt = selection.body
        markSaved()
    }

    let pluginCreator = PluginCreatorModel(text: PluginCreatorPane.starter)

    @discardableResult
    func configure(
        initialTarget: ExtensionStudioTarget,
        contextFile: URL? = nil,
        bundleID: String? = nil,
        upgradePackID: String? = nil,
        packStudioMode explicitMode: ExtensionStudioPackMode? = nil
    ) -> Bool {
        let changesIntent = initialTarget != target
            || (upgradePackID != nil && upgradePackID != selectedUpgradePackID)
            || (explicitMode != nil && explicitMode != packStudioMode)
            || (bundleID != nil && bundleID != targetBundleID)
            || (contextFile != nil && contextFile != previewContextFileURL)
        guard !changesIntent || (!isBusy && !isSaving) else {
            return fail("Wait for the current operation before opening another item.")
        }
        guard !hasUnsavedChanges || !changesIntent else {
            return fail("Your draft is still open. Keep editing it, or discard it before opening another item.")
        }
        let wasClean = !hasUnsavedChanges
        target = initialTarget
        previewContextFileURL = contextFile
        statusMessage = nil
        statusIsError = false
        if let upgradePackID, !upgradePackID.isEmpty {
            selectedUpgradePackID = upgradePackID
            packStudioMode = explicitMode ?? .upgradeExisting
        } else if let explicitMode {
            packStudioMode = explicitMode
        }
        if selectedUpgradePackID.isEmpty {
            selectedUpgradePackID = DoraxPackV3Registry.shared.packs.first?.id ?? "youtube"
        }
        if let contextFile, fileFilterText.isEmpty {
            let ext = contextFile.pathExtension.lowercased()
            if !ext.isEmpty { fileFilterText = ext }
        }
        if let bundleID, !bundleID.isEmpty, !bundleID.hasPrefix("syscmd://") {
            targetBundleID = bundleID
            pluginCreator.selectedTargetBundleID = bundleID
        }
        if wasClean { markSaved() }
        return true
    }

    /// Uses AI (`PanelAssistant` with automatic `DoraxAppleIntelligenceRunner` on-device fallback)
    /// to synthesize a complete command, selection extension, `.doraxpack` v2/v3 plugin, or Notch action.
    func generateWithAI(prompt rawPrompt: String) async {
        let description = rawPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !description.isEmpty, !isBusy else { return }
        isGeneratingAI = true
        statusMessage = nil
        statusIsError = false
        defer { isGeneratingAI = false }

        if target == .appPlugin || (target == .notchAction && !description.isEmpty && scriptOrPrompt.isEmpty && name.isEmpty) {
            pluginCreator.request = target == .notchAction
                ? "\(description). Include a compact Dynamic Island `notch` presentation (`wing` + `page`)."
                : description
            await pluginCreator.draft()
            if let manifest = pluginCreator.previewManifest {
                name = manifest.name
                icon = manifest.icon
                keywordsText = manifest.keywords.joined(separator: ", ")
                statusIsError = false
                statusMessage = "AI drafted \(manifest.name)"
                return
            }
        }

        let sysPrompt = """
        Generate a production-ready macOS launcher extension specification as strict JSON ONLY (no markdown fences, no commentary) with keys:
        {"name":"Short 2-4 Word Title","icon":"valid.sf.symbol","keywords":"word1, word2, word3","mode":"bash|list|aiPrompt|url","body":"complete working zsh/python3 script, URL with {query}, or AI prompt"}
        Rules:
        - "name" MUST be a concise 2-4 word title (e.g. "Screenshot Toolkit", "Port Killer"), NEVER the user's raw sentence.
        - "icon" MUST be a real macOS SF Symbol (e.g. "camera.viewfinder", "terminal", "sparkles", "globe", "folder.fill").
        - "body" MUST be a real, complete, working macOS script (using /usr/bin/python3, /usr/sbin/screencapture, osascript, curl, etc.) — NEVER a placeholder echo statement.
        - For Selection Scope tasks on files/text, use $CD_FILE, $CD_TEXT, $CD_QUERY in bash, or {selection} / {file} in aiPrompt.
        - For live list commands (mode="list"), print JSON lines: {"id":"...","title":"...","subtitle":"...","badge":"..."}.
        - For URL quicklinks (mode="url"), output e.g. https://github.com/search?q={query}.
        """
        do {
            let reply = try await PanelAssistant.ask(
                description,
                title: "DoraX Extension Studio",
                subtitle: "Synthesize macOS Global Command / Selection Extension",
                extraPrompt: sysPrompt,
                history: [],
                provider: AppSettings.shared.selectedAIProvider
            )
            applyAISynthesizedJSON(reply, fallbackRequest: description)
        } catch let primaryError {
            // Tier 2: Automatic On-Device Apple Intelligence fallback
            do {
                let localReply = try await DoraxAppleIntelligenceRunner.generateRaw(
                    systemInstruction: sysPrompt,
                    prompt: description
                )
                applyAISynthesizedJSON(localReply, fallbackRequest: description)
                statusIsError = false
                statusMessage = "Synthesized “\(name)” with On-Device Apple Intelligence (primary provider unavailable)"
            } catch {
                // Tier 3: Honest error — never overwrite editor with a fake green echo stub
                statusIsError = true
                statusMessage = "AI synthesis failed (\(primaryError.localizedDescription)). Check AI Provider in Settings or edit manually."
            }
        }
    }

    private func applyAISynthesizedJSON(_ raw: String, fallbackRequest: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let jsonSlice: String = {
            if let start = trimmed.firstIndex(of: "{"), let end = trimmed.lastIndex(of: "}") {
                return String(trimmed[start...end])
            }
            return trimmed
        }()
        if let data = jsonSlice.data(using: .utf8),
            let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        {
            if let n = obj["name"] as? String, !n.isEmpty { name = n }
            if let ic = obj["icon"] as? String, !ic.isEmpty { icon = ic }
            if let kw = obj["keywords"] as? String { keywordsText = kw }
            if let mode = obj["mode"] as? String {
                globalCommandMode = mode
                if mode == "aiPrompt" { selectionExecKind = .aiPrompt }
                else if mode == "bash" || mode == "list" { selectionExecKind = .bash }
            }
            if let body = obj["body"] as? String, !body.isEmpty {
                scriptOrPrompt = body
            }
            statusMessage = "✨ Synthesized “\(name)” with AI — review, test, or save!"
        } else {
            if name.isEmpty { name = String(fallbackRequest.prefix(28)).capitalized }
            scriptOrPrompt = trimmed
            statusMessage = "✨ Drafted script/prompt — ready to test or save"
        }
    }

    func runDryTest() async {
        guard !isBusy else { return }
        isTesting = true
        defer { isTesting = false }

        if target == .appPlugin {
            await pluginCreator.runTest()
            testOutput = pluginCreator.runStatus?.text ?? "Plugin validated."
            return
        }

        let tempItem = UserSelectionExtensionItem(
            name: name.isEmpty ? "Test" : name,
            icon: icon,
            description: name,
            fileExtensions: [],
            executionKind: target == .selectionExtension
                ? selectionExecKind
                : (globalCommandMode == "aiPrompt" ? .aiPrompt : .bash),
            body: scriptOrPrompt
        )
        testOutput = await UserSelectionExtensionStore.shared.execute(
            tempItem,
            fileURL: previewContextFileURL,
            selectedText: "Sample selection text for testing",
            query: "test"
        )
    }

    @discardableResult
    private func saveDraft() -> Bool {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        switch target {
        case .appPlugin:
            if let data = pluginCreator.text.data(using: .utf8),
               let v3Meta = try? JSONDecoder().decode(DoraxPackMetadata.self, from: data),
               v3Meta.isV3
            {
                guard let base = DoraxPackV3Registry.shared.pack(id: v3Meta.id) else {
                    return fail("Generate a complete v3 pack before installing. A manifest alone does not include its scripts.")
                }
                do {
                    let patch = DoraxPackV3Patch(
                        packID: base.id, packName: base.name, summary: "Edit pack metadata",
                        updatedPackJSON: pluginCreator.text, files: [], addedPermissions: [], addedHooks: [],
                        diagnostics: [], dryRunOutput: nil, dryRunError: nil, stagedFolderURL: base.folderURL)
                    let installed = try DoraxPackV3EditorService.shared.applyPatch(patch, to: base)
                    statusMessage = "Saved \(installed.name)"
                    return true
                } catch { return fail("Save failed: \(error.localizedDescription)") }
            }
            do {
                guard try pluginCreator.save() else { return fail("Fix manifest diagnostics before saving.") }
            } catch { return fail("Save failed: \(error.localizedDescription)") }
            do {
                let packName = pluginCreator.previewManifest?.name ?? (cleanName.isEmpty ? "App Plugin" : cleanName)
                if pinToNotchOnSave, let manifest = pluginCreator.previewManifest,
                    let capID = manifest.capabilities?.first?.id
                {
                    let bid = manifest.targetApp?.bundleId ?? targetBundleID
                    if !bid.isEmpty && !NotchPinStore.shared.isPinned(capID, for: bid) { NotchPinStore.shared.toggle(capID, for: bid) }
                }
                statusMessage = "✓ Installed \(packName)"
                DynamicNotchState.shared.publishTransientToast(
                    packID: "studio-plugin",
                    packName: packName,
                    title: "Installed \(packName)",
                    subtitle: "Ready in App Plugin & Global scopes",
                    icon: pluginCreator.previewManifest?.icon ?? "puzzlepiece.extension.fill",
                    tintHex: "#34D399",
                    durationSeconds: 3.0)
                return true
            }

        case .selectionExtension:
            guard !cleanName.isEmpty, !scriptOrPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                statusMessage = "Enter a name and prompt/script first"
                return false
            }
            let exts = fileFilterText
                .split(whereSeparator: { $0 == "," || $0 == " " })
                .map { String($0).replacingOccurrences(of: ".", with: "").lowercased() }
                .filter { !$0.isEmpty }
            let resolvedIcon = icon.isEmpty ? "sparkles" : icon
            var item = UserSelectionExtensionItem(
                id: selectionID,
                name: cleanName,
                icon: resolvedIcon,
                description: "Custom Selection Action",
                fileExtensions: exts,
                executionKind: selectionExecKind,
                body: scriptOrPrompt,
                outputPresentation: .showInSheet
            )
            item.isEnabled = originalSelection?.isEnabled ?? true
            item.outputPresentation = originalSelection?.outputPresentation ?? .showInSheet
            do {
                if let selectionPersistence { try selectionPersistence(item) }
                else { try UserSelectionExtensionStore.shared.install(item) }
            } catch { return fail("Save failed: \(error.localizedDescription)") }
            if selectionPersistence != nil {
                statusMessage = "Saved \(cleanName)"
                return true
            }
            statusMessage = "✓ Saved “\(cleanName)” to Selection Scope!"
            DynamicNotchState.shared.publishTransientToast(
                packID: "studio-selection",
                packName: "Selection Action",
                title: "Saved \(cleanName)",
                subtitle: "Available whenever text or files are selected",
                icon: resolvedIcon,
                tintHex: "#14B8A6",
                durationSeconds: 3.0)
            return true

        case .globalCommand, .notchAction:
            if target == .notchAction, pluginCreator.previewManifest != nil, cleanName.isEmpty {
                let ok: Bool
                do { ok = try pluginCreator.save() }
                catch { return fail("Save failed: \(error.localizedDescription)") }
                statusMessage = ok ? "✓ Installed Notch Plugin" : "Could not save Notch Plugin"
                if ok {
                    DynamicNotchState.shared.publishTransientToast(
                        packID: "studio-notch",
                        packName: "Notch Action",
                        title: "Installed Notch Plugin",
                        subtitle: "Pinned to Dynamic Notch",
                        icon: "menubar.dock.rectangle",
                        tintHex: "#8B5CF6",
                        durationSeconds: 3.0)
                }
                return ok
            }
            guard !cleanName.isEmpty, !scriptOrPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                statusMessage = "Enter a name and script/URL/prompt first"
                return false
            }
            var kws = keywordsText
                .split(whereSeparator: { $0 == "," })
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            if globalCommandMode == "list" && !kws.contains(where: { $0.hasPrefix("provider:") }) {
                kws.append("provider:custom")
                kws.append("query:live")
            }
            let scriptType: String = {
                switch globalCommandMode {
                case "url": return "url"
                case "aiPrompt": return "aiPrompt"
                case "applescript": return "applescript"
                default: return globalCommandMode == "list" ? "bash" : globalCommandMode
                }
            }()
            let resolvedIcon = icon.isEmpty ? "bolt.fill" : icon
            var cmd = originalCommand ?? SystemCommand(
                id: commandID,
                name: cleanName,
                icon: resolvedIcon,
                keywords: kws.isEmpty ? [cleanName.lowercased()] : kws,
                scriptType: scriptType,
                script: scriptOrPrompt,
                description: target == .notchAction ? "Notch & Global Action" : "Custom Global Command"
            )
            cmd.name = cleanName; cmd.icon = resolvedIcon; cmd.keywords = kws.isEmpty ? [cleanName.lowercased()] : kws
            cmd.scriptType = scriptType; cmd.script = scriptOrPrompt
            do {
                if let commandPersistence { try commandPersistence(cmd) }
                else { try SystemCommandsRegistry.shared.install(cmd) }
            } catch { return fail("Save failed: \(error.localizedDescription)") }
            if commandPersistence != nil {
                statusMessage = "Saved \(cleanName)"
                return true
            }
            SystemCommandsRegistryObserver.shared.reload()

            // Register in CapabilityRegistry so it can ALSO run directly from Dynamic Notch!
            let capID = "user.syscmd.\(cmd.id.uuidString)"
            let targetBid = target == .globalCommand || targetBundleID.isEmpty ? "global" : targetBundleID
            let capability = AICapability(
                id: capID,
                title: cleanName,
                appBundleID: targetBid == "global" ? nil : targetBid,
                inputSchema: AICapabilityInputSchema(fields: []),
                riskLevel: .low,
                runsWithoutAdapter: true,
                executor: { _ in
                    if scriptType == "url" {
                        let rawURL = cmd.script.replacingOccurrences(of: "{query}", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
                        if let u = URL(string: rawURL) {
                            await MainActor.run { NSWorkspace.shared.open(u) }
                        }
                        return AICapabilityExecutionResult(success: true, output: "Opened \(cleanName)")
                    } else if scriptType == "aiPrompt" {
                        let reply = (try? await PanelAssistant.ask(
                            cmd.script,
                            title: cleanName,
                            subtitle: "Notch Action",
                            extraPrompt: "Be concise.",
                            history: [],
                            provider: AppSettings.shared.selectedAIProvider
                        )) ?? "Completed \(cleanName)"
                        return AICapabilityExecutionResult(success: true, output: String(reply.prefix(240)))
                    } else {
                        let process = Process()
                        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
                        process.arguments = ["-lc", cmd.script]
                        process.standardInput = FileHandle.nullDevice
                        try? process.run()
                        return AICapabilityExecutionResult(success: true, output: "Ran \(cleanName)")
                    }
                }
            )
            CapabilityRegistry.shared.register(capability)
            CapabilityRegistry.shared.refreshGlobalCommands()
            NotificationCenter.default.post(name: .globalSearchIndexRebuildRequested, object: nil)

            if target == .notchAction || pinToNotchOnSave {
                let pinBundle = targetBundleID.isEmpty
                    ? (AppDelegate.shared?.previousFrontmostApp?.bundleIdentifier ?? "com.apple.finder")
                    : targetBundleID
                if !NotchPinStore.shared.isPinned(capID, for: pinBundle) {
                    NotchPinStore.shared.toggle(capID, for: pinBundle)
                }
            }
            statusMessage = target == .notchAction
                ? "✓ Saved & Pinned “\(cleanName)” to Dynamic Notch!"
                : "✓ Saved “\(cleanName)” to Global Commands!"
            DynamicNotchState.shared.publishTransientToast(
                packID: target == .notchAction ? "studio-notch" : "studio-global",
                packName: target == .notchAction ? "Notch Action" : "Global Command",
                title: "Saved \(cleanName)",
                subtitle: target == .notchAction ? "Pinned to Dynamic Notch" : "Ready in Global Search",
                icon: resolvedIcon,
                tintHex: target == .notchAction ? "#8B5CF6" : "#34D399",
                durationSeconds: 3.0)
            return true
        }
    }

    @discardableResult
    func saveCurrent() -> Bool {
        guard !isSaving else { return false }
        isSaving = true
        statusIsError = false
        defer { isSaving = false }
        guard canSaveCurrent else {
            if let synthesis = v3Synthesis, pluginCreator.text != synthesis.packJSONText {
                return fail("The manifest changed after generation. Regenerate and review the pack before installing; your edits are still here.")
            }
            return fail(target == .appPlugin && packStudioMode != .createNew
                ? "Generate and review the selected pack operation before saving."
                : "Enter a name and content, or fix the manifest diagnostics before saving.")
        }
        if target == .appPlugin {
            switch packStudioMode {
            case .upgradeExisting:
                if let patch = upgradePatch, let base = DoraxPackV3Registry.shared.pack(id: patch.packID) {
                    do {
                        let updated = try DoraxPackV3EditorService.shared.applyPatch(patch, to: base)
                        statusMessage = "✓ Upgraded \(updated.name) to v\(updated.metadata.version)"
                        DynamicNotchState.shared.publishTransientToast(
                            packID: updated.id,
                            packName: updated.name,
                            title: "Upgraded \(updated.name)",
                            subtitle: "v\(updated.metadata.version) active",
                            icon: updated.metadata.icon,
                            tintHex: updated.metadata.appearance?.tint ?? "#34D399",
                            durationSeconds: 3.0)
                        markSaved()
                        return true
                    } catch {
                        statusMessage = "Upgrade failed: \(error.localizedDescription)"
                        statusIsError = true
                        return false
                    }
                }
            case .importRaycast:
                if let imported = raycastImportResult {
                    if let patch = imported.patch, let base = DoraxPackV3Registry.shared.pack(id: patch.packID) {
                        do {
                            let merged = try DoraxPackV3EditorService.shared.applyPatch(patch, to: base)
                            statusMessage = "✓ Merged into \(merged.name)"
                            raycastMergeTargetPackID = ""
                            raycastSourceText = ""
                            DynamicNotchState.shared.publishTransientToast(
                                packID: merged.id,
                                packName: merged.name,
                                title: "Merged into \(merged.name)",
                                subtitle: "Ready in Global & App scopes",
                                icon: merged.metadata.icon,
                                tintHex: merged.metadata.appearance?.tint ?? "#34D399",
                                durationSeconds: 3.0)
                            markSaved()
                            return true
                        } catch {
                            statusMessage = "Merge failed: \(error.localizedDescription)"
                            statusIsError = true
                            return false
                        }
                    } else if let syn = imported.synthesis {
                        do {
                            let installed = try DoraxPackV3Builder.approveAndInstall(syn)
                            statusMessage = "✓ Installed \(installed.name) (.doraxpack v3)"
                            raycastMergeTargetPackID = ""
                            raycastSourceText = ""
                            DynamicNotchState.shared.publishTransientToast(
                                packID: installed.id,
                                packName: installed.name,
                                title: "Installed \(installed.name)",
                                subtitle: ".doraxpack v3 ready",
                                icon: installed.metadata.icon,
                                tintHex: installed.metadata.appearance?.tint ?? "#34D399",
                                durationSeconds: 3.0)
                            markSaved()
                            return true
                        } catch {
                            statusMessage = "Install failed: \(error.localizedDescription)"
                            statusIsError = true
                            return false
                        }
                    }
                }
            case .createNew:
                if let syn = v3Synthesis {
                    do {
                        let installed = try DoraxPackV3Builder.approveAndInstall(syn)
                        statusMessage = "✓ Installed \(installed.name) (.doraxpack v3)"
                        DynamicNotchState.shared.publishTransientToast(
                            packID: installed.id,
                            packName: installed.name,
                            title: "Installed \(installed.name)",
                            subtitle: ".doraxpack v3 ready",
                            icon: installed.metadata.icon,
                            tintHex: installed.metadata.appearance?.tint ?? "#34D399",
                            durationSeconds: 3.0)
                        markSaved()
                        return true
                    } catch {
                        statusMessage = "Install failed: \(error.localizedDescription)"
                        statusIsError = true
                        return false
                    }
                }
            }
        }
        if target == .appPlugin && packStudioMode != .createNew {
            return fail("The reviewed pack is no longer available. Generate the operation again.")
        }
        let saved = saveDraft()
        if saved { markSaved() }
        else { statusIsError = true }
        return saved
    }
}
