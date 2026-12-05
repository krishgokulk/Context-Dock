// Context-Dock
//
// The Plugin Creator: a manifest as text on the left, what it draws on the right, in every
// host it declares. A mode of the General Chat window rather than a window of its own — spec
// §12, and decision 67a1106d.
//
// The editing rule that matters: every keystroke makes JSON briefly invalid, so the preview
// keeps drawing the LAST manifest that parsed. Blanking it on each character makes the editor
// flicker and tells the author nothing about what they are building.

import Combine
import SwiftUI

@MainActor
final class PluginCreatorModel: ObservableObject {
    @Published var text: String { didSet { reparse() } }

    /// What the text says right now, or nil while it does not parse.
    @Published private(set) var manifest: PluginManifest?
    /// What the preview draws: the newest text that parsed, so it survives mid-edit.
    @Published private(set) var previewManifest: PluginManifest?
    @Published private(set) var diagnostics: [PluginDiagnostic] = []
    /// The plugin this was opened on, when it was opened on one.
    private(set) var editingID: String?
    private var savedText: String
    var hasUnsavedChanges: Bool { text != savedText }
    @Published private(set) var saveError: String?

    /// The AI half. A description goes to the engine; what comes back replaces the text —
    /// the editor is the one place the manifest lives, so the model writes where the person
    /// writes and the preview follows either.
    @Published var request = ""
    @Published var selectedTargetBundleID: String = ""
    @Published var openAPISpecText: String = ""
    @Published private(set) var lastIntrospection: AppIntrospectionReport?
    @Published private(set) var isDrafting = false
    /// The model's one line about what it built, shown until the next draft or edit.
    @Published private(set) var note: String?
    @Published private(set) var draftError: String?

    /// 4-Stage Agentic AI Pack Builder (Task U8a): staged result awaiting owner review
    /// before `AgenticAIPackBuilder.approveAndInstall(_:)` atomically binds it.
    @Published private(set) var isBuildingPack = false
    @Published private(set) var pendingPackResult: PackSynthesisResult?
    @Published private(set) var packBuildError: String?
    @Published private(set) var packInstallStatus: String?

    /// Injected so a test can drive the round without a provider; the pane passes the live one.
    var makeEngine: (() -> PluginAuthoringEngine)?
    /// Optional sdef XML override for offline unit testing of AI Pack Synthesis introspection.
    var sdefXMLOverrideForTesting: String?
    /// Injectable seams for offline testing of the 4-Stage Agentic AI Pack Builder UI flow.
    var buildPackOverride: ((_ bundleID: String, _ appName: String) async -> PackSynthesisResult)?
    var approveAndInstallOverride: ((_ result: PackSynthesisResult) throws -> StorePackBindResult)?

    /// Run test: the plugin's DATA script, run for real, and what it returned drawn in the
    /// preview in place of `sample`. Data only — actions stay refused here, because routing
    /// them through the approval centre is the PluginToolset work, and a second approval
    /// sheet in the meantime is the thing worth not building. Its own runtime, so a test run
    /// never warms or pollutes the one the strip is ticking.
    let runtime = PluginRuntime()
    @Published private(set) var isRunning = false

    private var runtimeChanges: AnyCancellable?

    init(text: String, editingID: String? = nil) {
        self.text = text
        self.savedText = text
        self.editingID = editingID
        reparse()
        // The runtime's states are what `live` and `runStatus` read; a change there is a
        // change here, or the preview would keep the sample after the script returned.
        runtimeChanges = runtime.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
    }

    /// Puts a manifest in the editor, pretty-printed the way Save reads it back.
    func open(_ manifest: PluginManifest?) {
        note = nil
        draftError = nil
        saveError = nil
        request = ""; selectedTargetBundleID = ""; openAPISpecText = ""
        editingID = manifest?.id
        defer { savedText = text }
        guard let manifest else {
            text = PluginCreatorPane.starter
            return
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        text = (try? encoder.encode(manifest)).flatMap { String(data: $0, encoding: .utf8) }
            ?? PluginCreatorPane.starter
    }

    func runTest() async {
        guard let manifest = previewManifest, manifest.data != nil, !isRunning else { return }
        isRunning = true
        defer { isRunning = false }
        await runtime.refresh(manifest, host: .panel, inputs: PluginInputs())
    }

    /// What the last Run test returned for the manifest being previewed, if it ran clean.
    var live: PluginBinding? {
        guard let manifest = previewManifest, manifest.data != nil,
            case .ready(let binding) = runtime.state(
                for: manifest, host: .panel, inputs: PluginInputs())
        else { return nil }
        return binding
    }

    /// The Run test line: what the preview is drawing from, or why the script failed.
    var runStatus: (text: String, failed: Bool)? {
        guard let manifest = previewManifest else { return nil }
        guard manifest.data != nil else { return nil }
        switch runtime.state(for: manifest, host: .panel, inputs: PluginInputs()) {
        case .ready: return ("Showing what the script returned", false)
        case .failed(let diagnostic): return (diagnostic.message, true)
        case .loading: return ("Sample data. Run test to see what the script returns.", false)
        }
    }

    /// Describe → draft. A non-empty editor is what the description edits; the starter is
    /// treated as empty, so "a pomodoro timer" is a plugin and not a change to "My Plugin".
    func draft() async {
        let request = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !request.isEmpty, !isDrafting else { return }
        let engine = makeEngine?() ?? PluginAuthoringEngine.live(
            provider: AppSettings.shared.selectedAIProvider)
        let current = text == PluginCreatorPane.starter ? nil : text
        isDrafting = true
        draftError = nil
        defer { isDrafting = false }

        // AI Pack Synthesis: combine local app introspection (`sdef` + live menu tree)
        // and OpenAPI / UTCP specification parsing before invoking the AI provider.
        let resolvedApp = AIPackIntrospector.resolveTargetApp(
            from: request,
            explicitBundleID: selectedTargetBundleID.isEmpty ? nil : selectedTargetBundleID)
        let hasOpenAPISpec = !openAPISpecText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if let resolvedApp {
            lastIntrospection = await AIPackIntrospector.introspect(
                bundleID: resolvedApp.bundleID,
                appName: resolvedApp.appName,
                sdefXMLOverride: sdefXMLOverrideForTesting,
                openAPISpecText: openAPISpecText)
        } else if hasOpenAPISpec {
            lastIntrospection = await AIPackIntrospector.introspect(
                bundleID: "global",
                appName: "Global",
                sdefXMLOverride: sdefXMLOverrideForTesting,
                openAPISpecText: openAPISpecText)
        } else {
            lastIntrospection = nil
        }

        do {
            let draft = try await engine.draft(
                request,
                current: current,
                introspection: lastIntrospection)
            var finalText = draft.text
            if var decoded = draft.manifest, let introspection = lastIntrospection {
                var didEnrich = false
                if decoded.targetApp == nil, introspection.bundleID != "global" {
                    decoded.targetApp = PluginTargetApp(
                        bundleId: introspection.bundleID,
                        name: introspection.appName)
                    didEnrich = true
                }
                if (decoded.utcpEndpoints ?? []).isEmpty, !introspection.openAPITools.isEmpty {
                    let endpoints = AIPackIntrospector.synthesizeUTCPEndpoints(
                        from: introspection.openAPITools,
                        baseURL: introspection.openAPIBaseURL)
                    if !endpoints.isEmpty {
                        decoded.utcpEndpoints = endpoints
                        didEnrich = true
                    }
                }
                if didEnrich {
                    let encoder = JSONEncoder()
                    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                    if let encoded = try? encoder.encode(decoded),
                       let str = String(data: encoded, encoding: .utf8) {
                        finalText = str
                    }
                }
            }
            text = finalText
            note = draft.note.isEmpty ? nil : draft.note
            self.request = ""
        } catch {
            draftError = error.localizedDescription
        }
    }

    /// The same prompt the engine sends, for a person to paste into any other AI; what
    /// comes back pastes into this editor and validates the same.
    func promptForAnotherAI() -> String {
        let request = request.trimmingCharacters(in: .whitespacesAndNewlines)
        return PluginAuthoringPrompt.exportable(
            request: request.isEmpty ? "<describe the plugin here>" : request,
            introspection: lastIntrospection)
    }

    convenience init(editing manifest: PluginManifest) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let text = (try? encoder.encode(manifest)).flatMap { String(data: $0, encoding: .utf8) }
            ?? "{}"
        self.init(text: text, editingID: manifest.id)
    }

    /// A warning never blocks a save — "this binding is not in your sample" is advice, and an
    /// editor that refuses to save while a plugin is half-written is an editor nobody uses.
    /// An error does: saving one would install a plugin that cannot work.
    var canSave: Bool {
        manifest != nil && !diagnostics.contains { $0.severity == .error }
    }

    var errors: [PluginDiagnostic] { diagnostics.filter { $0.severity == .error } }
    var warnings: [PluginDiagnostic] { diagnostics.filter { $0.severity == .warning } }

    private func reparse() {
        guard let data = text.data(using: .utf8) else { return }
        do {
            let decoded = try JSONDecoder().decode(PluginManifest.self, from: data)
            manifest = decoded
            previewManifest = decoded
            diagnostics = PluginSchema.validate(decoded)
        } catch {
            manifest = nil
            diagnostics = [PluginDiagnostic(
                severity: .error, path: "manifest",
                message: "not valid JSON yet — \(shortReason(error))")]
        }
    }

    /// Decoding errors are long and structural; the first line is the part an author can act
    /// on, and the rest is a coding path nobody reads while typing.
    private func shortReason(_ error: Error) -> String {
        if let decoding = error as? DecodingError {
            switch decoding {
            case .dataCorrupted(let context): return context.debugDescription
            case .keyNotFound(let key, _): return "missing key \"\(key.stringValue)\""
            case .typeMismatch(_, let context): return context.debugDescription
            case .valueNotFound(_, let context): return context.debugDescription
            @unknown default: return error.localizedDescription
            }
        }
        return error.localizedDescription
    }

    @discardableResult
    func save() throws -> Bool {
        saveError = nil
        guard let manifest, canSave else { return false }
        do {
        try PluginInstaller.install(
            [manifest], into: PluginInstaller.userRoot,
            packID: PluginEssentials.packID, packName: PluginEssentials.packName)
        PluginRegistry.shared.reload()
        if manifest.targetApp != nil || manifest.hasPackPayload {
            _ = try StorePackInstaller.install(manifest, into: nil)
        }
        savedText = text
        return true
        } catch {
            saveError = "Save failed: \(error.localizedDescription)"
            throw error
        }
    }

    // MARK: - 4-Stage Agentic AI Pack Builder (Task U8a)

    /// Runs `AgenticAIPackBuilder.build(bundleID:appName:)` for the selected target app (or
    /// an app named in `request`) and stages the resulting `OwnerReviewCard` for approval.
    func buildPack() async {
        guard !isBuildingPack else { return }
        packBuildError = nil
        packInstallStatus = nil

        let explicit = selectedTargetBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolved: (bundleID: String, appName: String)? = {
            if let match = AIPackIntrospector.resolveTargetApp(
                from: request,
                explicitBundleID: explicit.isEmpty ? nil : explicit
            ) {
                return match
            }
            if !explicit.isEmpty {
                let name = AppAdapterManager.shared.adapters
                    .first { $0.bundleId == explicit }?.appName
                    ?? explicit.components(separatedBy: ".").last
                    ?? explicit
                return (explicit, name)
            }
            return nil
        }()

        guard let target = resolved else {
            packBuildError = "Select a target app or mention an app name to build a pack."
            return
        }

        isBuildingPack = true
        defer { isBuildingPack = false }

        let result: PackSynthesisResult
        if let override = buildPackOverride {
            result = await override(target.bundleID, target.appName)
        } else {
            result = await AgenticAIPackBuilder.build(
                bundleID: target.bundleID,
                appName: target.appName)
        }

        pendingPackResult = result
        let manifest = result.pack.toPluginManifest()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(manifest),
           let encoded = String(data: data, encoding: .utf8) {
            text = encoded
        }
        note = "Staged \(result.pack.name) with \(result.reviewCard.capabilities.count) capabilities. Review & approve to install."
    }

    /// Approves the staged pack and atomically binds it via `AgenticAIPackBuilder.approveAndInstall(_:)`.
    @discardableResult
    func approvePendingPack() throws -> StorePackBindResult? {
        guard let pending = pendingPackResult else { return nil }
        packBuildError = nil
        do {
            let bindResult: StorePackBindResult
            if let override = approveAndInstallOverride {
                bindResult = try override(pending)
            } else {
                bindResult = try AgenticAIPackBuilder.approveAndInstall(pending)
            }
            pendingPackResult = nil
            PluginRegistry.shared.reload()
            packInstallStatus = "Installed \(pending.pack.name) (\(bindResult.registeredCapabilityIDs.count) capabilities bound)."
            return bindResult
        } catch {
            packBuildError = error.localizedDescription
            throw error
        }
    }

    func dismissPendingPack() {
        pendingPackResult = nil
        packBuildError = nil
    }
}
