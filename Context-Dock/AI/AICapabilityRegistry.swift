import AppKit
import Combine
import Foundation

enum AICapabilityRiskLevel: String, Codable, CaseIterable {
    case low
    case medium
    case high
    case critical

    /// The one question every approval path asks — six call sites decide by it, including the
    /// executor's own gate.
    ///
    /// Written as an exhaustive switch rather than a list of the levels that need asking. As a
    /// list it read `self == .medium || self == .high`, which left `.critical` — the level
    /// reserved for the most dangerous capabilities — as the only one above `.low` that ran
    /// unasked (#29). A switch cannot be extended without answering for the new case.
    var requiresApproval: Bool {
        switch self {
        case .low: return false
        case .medium, .high, .critical: return true
        }
    }
}

struct AICapabilityInputField: Codable {
    let name: String
    let description: String
    let required: Bool
}

struct AICapabilityInputSchema: Codable {
    let fields: [AICapabilityInputField]
}

struct AICapabilityExecutionRequest {
    let input: [String: String]
    let context: UserContext
    /// The thread this call was made in. Carries two things a capability needs: the folder
    /// it may not reach outside of, and somewhere to file a report it produces.
    var chatScope: GeneralChatScope? = nil

    /// What the user actually asked, verbatim, when the caller knows it.
    ///
    /// A capability could see its inputs and the user's selection and never their intent,
    /// so an interactive Global Command answered "turn on dark mode" with "Appearance
    /// current value: true" — a reading is the right answer to a question and the wrong
    /// answer to an instruction, and nothing here could tell them apart.
    var userRequest: String = ""

    /// The folder this conversation is confined to, when it is confined to one. Nil
    /// everywhere else, where the scope is the machine.
    var scopeRoot: URL? { chatScope?.folderURL }
}

struct AICapabilityExecutionResult {
    let success: Bool
    let output: String
    /// The value the executor read back after writing it, when it could. Set only by an
    /// executor that actually re-read the setting — never inferred from its output.
    var readBack: String? = nil
    /// Turn steps the executor produced around the capability: the lane decision ("Lane: data"),
    /// "Mail wasn't running — started it in the background", a UI-lane plan card. Shown in the
    /// progress panel; empty for a pure data read that moved nothing (plan §3).
    var laneSteps: [String] = []
}

/// Whether a capability's entire authority comes from the user's explicit selection.
///
/// Selection Scope is opened on a piece of text or a file the user picked, and its promise
/// is that it acts on that and nothing else. Enforcing this by listing permitted capability
/// ids would rot: every new capability defaults to allowed-by-omission or forgotten, and the
/// list stops describing anything. So a capability declares what it needs and what it
/// touches, and the scope decides.
///
/// Three questions, all of which must be answered narrowly for a capability to run here:
/// what does it read, what does it change, and what does it aim at.
struct SelectionSafety {
    enum InputAuthority {
        /// Everything it operates on comes from the explicit selection.
        case selectionOnly
        /// It reads app or system state the user did not select. Never selection-safe.
        case systemOrApp
    }

    enum SideEffect {
        case none
        case clipboard
        /// Rewrites the selected text in place.
        case selectionReplacement
        /// Changes something the selection does not name — files, apps, system state.
        case unrelatedState
    }

    enum TargetScope {
        case currentSelection
        case appOrSystem
    }

    let inputAuthority: InputAuthority
    let sideEffect: SideEffect
    let targetScope: TargetScope

    /// The default is deliberately the strict one. A capability that has not thought about
    /// Selection Scope is not selection-safe, so adding one can never widen this scope by
    /// omission — the failure mode an allowlist has by construction.
    static let unsafe = SelectionSafety(
        inputAuthority: .systemOrApp, sideEffect: .unrelatedState, targetScope: .appOrSystem)

    /// Reads the selection and produces an answer or a clipboard write. Summarise, explain,
    /// translate, copy-as.
    static let readsSelection = SelectionSafety(
        inputAuthority: .selectionOnly, sideEffect: .clipboard, targetScope: .currentSelection)

    /// Rewrites the selected text in place.
    static let rewritesSelection = SelectionSafety(
        inputAuthority: .selectionOnly, sideEffect: .selectionReplacement,
        targetScope: .currentSelection)

    var isSelectionSafe: Bool {
        guard inputAuthority == .selectionOnly, targetScope == .currentSelection else {
            return false
        }
        switch sideEffect {
        case .none, .clipboard, .selectionReplacement: return true
        case .unrelatedState: return false
        }
    }
}

struct AICapability {
    let id: String
    let title: String
    let appBundleID: String?
    let inputSchema: AICapabilityInputSchema
    let riskLevel: AICapabilityRiskLevel
    /// What this may touch when the conversation is scoped to a selection. Defaults to
    /// unsafe, so a capability is only reachable from Selection Scope if it says so.
    var selectionSafety: SelectionSafety = .unsafe
    /// True when the capability runs itself rather than dispatching through the app's
    /// adapter, so naming an app in `appBundleID` scopes it without requiring one.
    ///
    /// The file tools are the case: they belong to Finder so they surface in file-shaped
    /// chats, but they execute through FileManager. Treating "names an app" as "needs an
    /// adapter" hid all sixteen of them from every chat, because Finder ships no adapter.
    var runsWithoutAdapter: Bool = false
    /// Shell verbs this capability does better, for the user's own files.
    ///
    /// `rm` and finder.trash delete the same file; only one of them is recoverable, shows
    /// the user what is about to go, and reads back whether it went. The shell gate used
    /// to carry that knowledge as a hardcoded switch of verbs and advice strings, so a new
    /// capability was not actually preferred until someone remembered to edit the gate.
    /// The capability declares it here instead, and the gate reads the registry.
    var supersedesShellVerbs: [String] = []
    /// True only when the executor sends Apple Events to the running app (data lane: a closed
    /// app is started hidden first). EventKit, shell and file routes leave it false.
    var needsRunningApp: Bool = false
    /// True only for a UI-lane capability that needs the app's window or menu bar in front (a
    /// menu command). The executor brings the app forward only then and returns focus after;
    /// a data capability never does (plan §2a). Most capabilities leave it false.
    var bringsAppForward: Bool = false
    /// What running this costs the person watching (plan §5 ranks by cheapest surface). Most
    /// capabilities are data-lane reads/writes that open nothing, so the default is
    /// `.headless`; the few that open a window — a composer, a browser page — declare
    /// `.opensApp` so the ranker does not under-cost them against a headless route. Without
    /// this every capability read as `.headless` and a window-opening route looked free (#307).
    var surface: CapabilityRecord.Surface = .headless
    let executor: @MainActor (AICapabilityExecutionRequest) async throws -> AICapabilityExecutionResult
}

struct AIActionPlan: Codable {
    let capability: String
    let input: [String: String]
    let explanation: String
}

enum AICapabilityError: LocalizedError {
    case unknownCapability(String)
    case missingInput(String)
    case approvalRequired(String)
    case blocked(String)
    case invalidPlan

    var errorDescription: String? {
        switch self {
        case .unknownCapability(let id): return "Unknown capability: \(id)"
        case .missingInput(let name): return "Missing capability input: \(name)"
        case .approvalRequired(let title): return "Approval required before executing \(title)"
        case .blocked(let reason): return reason
        case .invalidPlan: return "AI returned an invalid action plan"
        }
    }
}

@MainActor
final class CapabilityRegistry {
    static let shared = CapabilityRegistry()

    /// Core macOS service prefixes that are always registered for General Chat,
    /// regardless of individual MCP enable flags. Finder and Window capabilities
    /// are already unconditionally registered via registerBuiltIns.
    static let systemPrimitivePrefixes: Set<String> = ["calendar.", "notes.", "reminders."]

    private var capabilitiesByID: [String: AICapability] = [:]

    private init() {
        registerBuiltIns()
    }

    var all: [AICapability] {
        capabilitiesByID.values.sorted { $0.id < $1.id }
    }

    func capability(id: String) -> AICapability? {
        capabilitiesByID[id]
    }

    /// The capability that should be used instead of a shell verb, if one says so.
    func capabilitySuperseding(shellVerb verb: String) -> AICapability? {
        let needle = verb.lowercased()
        return all.first { $0.supersedesShellVerbs.contains(needle) }
    }

    func capabilities(for bundleID: String?) -> [AICapability] {
        all.filter { cap in
            cap.appBundleID == nil
                || cap.appBundleID == bundleID
                || (bundleID == nil && Self.systemPrimitivePrefixes.contains { cap.id.hasPrefix($0) })
        }
    }

    /// Whether at least one capability is explicitly scoped to `bundleID`
    /// (`cap.appBundleID == bundleID`), excluding global (`appBundleID == nil`) entries.
    func hasAppScopedCapabilities(for bundleID: String) -> Bool {
        guard !bundleID.isEmpty else { return false }
        return capabilitiesByID.values.contains { $0.appBundleID == bundleID }
    }

    func register(_ capability: AICapability) {
        capabilitiesByID[capability.id] = capability
    }

    func removeCapability(id: String) {
        capabilitiesByID.removeValue(forKey: id)
    }

    /// Marks a family of already-registered capabilities as self-executing. Called once by
    /// the family's own file, so the fact lives with the code that knows it rather than in
    /// a list somewhere else that the next capability will not be added to.
    func markRunsWithoutAdapter(idsWithPrefix prefix: String) {
        for (id, capability) in capabilitiesByID where id.hasPrefix(prefix) {
            var updated = capability
            updated.runsWithoutAdapter = true
            capabilitiesByID[id] = updated
        }
    }

    /// Drop every capability whose id carries one of the prefixes. The learned
    /// dictionaries use this between preflights: an app the store still lists but whose
    /// manifest changed (or a manifest the store dropped) must not keep a capability an
    /// older scan taught the registry.
    func removeCapabilities(withPrefixes prefixes: [String]) {
        for (id, _) in capabilitiesByID where prefixes.contains(where: id.hasPrefix) {
            capabilitiesByID.removeValue(forKey: id)
        }
    }

    func registerAppleNotesMCPIfNeeded() {
        guard AppSettings.shared.noteMCPEnabled else { return }
        guard capabilitiesByID["notes.search"] == nil else { return }
        AppleNotesMCPCapabilities.register(in: self)
    }

    /// Agent tool names implied by registered capabilities for this app scope.
    /// Replaces the brittle keyword arrays in FrontmostAppTaskPlan (U2f).
    func impliedToolNames(for bundleID: String?) -> Set<String> {
        var tools = Set<String>()
        for cap in capabilities(for: bundleID) {
            let id = cap.id.lowercased()
            if id.hasPrefix("finder.") || id.contains("file") {
                tools.insert("find_files")
            }
        }
        return tools
    }

    func promptBlock(for bundleID: String?) -> String {
        let entries = capabilities(for: bundleID).map { capability in
            let fields = capability.inputSchema.fields.map(\.name).joined(separator: ", ")
            return "- \(capability.id): \(capability.title) | risk=\(capability.riskLevel.rawValue) | input=[\(fields)]"
        }
        return [
            "Registered capabilities:\n" + entries.joined(separator: "\n")
                // Said where the list is, because the list is what the model reads when it
                // decides between a registered read and its own shell.
                + "\n\nFor a question about a setting's current state (\"is Bluetooth on?\", "
                + "\"what's the volume?\"), call its `.status` capability — a read with no "
                + "approval — instead of running a shell command.",
            AppWorkflowToolCatalog.shared.promptBlock(for: bundleID)
        ].joined(separator: "\n\n")
    }

    /// The scoped app's capabilities, one line each, for a CLI that reaches them through
    /// `dorax_run_capability`. Capability-first: the model sees `mail.search(sender, …)`
    /// before it thinks of hand-writing osascript.
    func cliCapabilityLines(for bundleID: String?) -> [String] {
        // The app's own only: the unowned ones (clipboard, browser, shell-adjacent) are
        // listed in every app and would bury `mail.search` under thirty unrelated lines.
        capabilities(for: bundleID).filter {
            bundleID == nil || $0.appBundleID == bundleID
                || ShareCapabilities.listedInEveryApp.contains($0.id)
        }.map { capability in
            let fields = capability.inputSchema.fields.map(\.name).joined(separator: ", ")
            return "- \(capability.id)(\(fields)): \(capability.title) [risk=\(capability.riskLevel.rawValue)]"
        }
    }

    /// The system-prompt paragraph that puts capabilities ahead of the shell. Empty when the
    /// app has none, so an unscoped turn's prompt does not change.
    func cliPromptBlock(for bundleID: String?, appName: String?) -> String {
        let lines = cliCapabilityLines(for: bundleID)
        guard !lines.isEmpty else { return "" }
        let memoryDirective = "DoraX Memory: When the user asks you to remember something or set a preference (\"remember that...\", \"my preference is...\"), always use the dorax_remember tool (or dorax_run_capability with capability_id \"memory.save\"). This saves directly into DoraX's durable preferences.md. NEVER use shell commands or write markdown files to ~/.claude to store memory."
        return "DoraX capabilities for \(appName ?? "this app") — call these through the "
            + "dorax_run_capability tool (id + input) BEFORE any shell command or script. "
            + "Reads run at once; changes ask the user first. Use a shell or osascript only "
            + "when no capability below fits.\n"
            + memoryDirective + "\n\n"
            + lines.joined(separator: "\n")
    }

    /// Re-register the user's Global Commands as capabilities. Call after the
    /// command registry changes (or before a chat) so newly-added commands are
    /// visible to the AI without a relaunch.
    func refreshGlobalCommands() {
        for id in capabilitiesByID.keys where id.hasPrefix(GlobalCommandCapabilities.idPrefix) {
            capabilitiesByID.removeValue(forKey: id)
        }
        GlobalCommandCapabilities.register(in: self)
    }

    /// Re-register the built-in Apple/GitHub MCP capabilities to match the CURRENT
    /// enable flags. registerBuiltIns only runs once at launch, so toggling an MCP
    /// in Settings did nothing until relaunch — call this before every chat (and on
    /// toggle) so enabled MCPs are immediately available in both chat surfaces.
    /// - Parameter dictionaryGrants: The apps this turn is allowed to reach through their
    ///   scripting dictionaries. A learned manifest is discovered by scanning, but scanning
    ///   an installed app is not consent, so the rung registers nothing until a surface says
    ///   which apps the user brought into the turn. Pass a concrete set (possibly empty) from
    ///   a per-turn preflight; pass nil to re-register the existing set after a scan lands.
    func refreshBuiltInMCPs(dictionaryGrants: Set<String>? = nil) {
        if let dictionaryGrants {
            AppDictionaryCapabilities.setActiveGrants(dictionaryGrants)
        }
        let families: [(prefix: String, enabled: Bool, register: () -> Void)] = [
            ("notes.", AppSettings.shared.noteMCPEnabled,
                { AppleNotesMCPCapabilities.register(in: self) }),
            ("calendar.", AppSettings.shared.calendarMCPEnabled,
                { AppleCalendarMCPCapabilities.register(in: self) }),
            ("contacts.", AppSettings.shared.contactsMCPEnabled,
                { AppleContactsMCPCapabilities.register(in: self) }),
            ("reminders.", AppSettings.shared.remindersMCPEnabled,
                { AppleRemindersMCPCapabilities.register(in: self) }),
            ("photos.", AppSettings.shared.photosMCPEnabled,
                { ApplePhotosMCPCapabilities.register(in: self) }),
            ("mail.", AppSettings.shared.mailMCPEnabled,
                { AppleMailMCPCapabilities.register(in: self) }),
            ("music.", AppSettings.shared.musicMCPEnabled,
                { AppleMusicMCPCapabilities.register(in: self) }),
            ("messages.", AppSettings.shared.messagesMCPEnabled,
                { AppleMessagesMCPCapabilities.register(in: self) }),
            ("safari.", AppSettings.shared.safariMCPEnabled,
                { AppleSafariMCPCapabilities.register(in: self) }),
            ("github.", AppSettings.shared.githubMCPEnabled,
                { GitHubMCPCapabilities.register(in: self) }),
        ]
        for family in families {
            let present = capabilitiesByID.keys.contains { $0.hasPrefix(family.prefix) }
            let isSystemPrimitive = Self.systemPrimitivePrefixes.contains(family.prefix)
            if family.enabled || isSystemPrimitive, !present {
                family.register()
            } else if !family.enabled, !isSystemPrimitive, present {
                for id in capabilitiesByID.keys where id.hasPrefix(family.prefix) {
                    capabilitiesByID.removeValue(forKey: id)
                }
            }
        }
        // The dictionary rung (P13 #208): learned manifests ride the same preflight, but
        // only for the apps this turn granted. Apps that already have a built-in adapter
        // keep it, inside the helper.
        AppDictionaryCapabilities.registerLearned(in: self)
    }

    private func registerBuiltIns() {
        DoraXSurfaceCapabilities.register(in: self)
        // The browser was the one surface with no capabilities at all: every page read,
        // tab list and link open was a keyword-chosen Swift branch, so a phrasing nobody
        // predicted made the whole thing impossible rather than slower.
        BrowserCapabilities.register(in: self)
        GitCapabilities.register(in: self)
        TailscaleCapabilities.register(in: self)
        XcodeCapabilities.register(in: self)
        ProjectBuildCapabilities.register(in: self)
        LocalDataCapabilities.register(in: self)
        AppControlCapabilities.register(in: self)
        CaptureCapabilities.register(in: self)
        FinderFileChangeCapabilities.register(in: self)
        FinderCoworkerCapabilities.register(in: self)
        FinderSearchCapabilities.register(in: self)
        ShareCapabilities.register(in: self)
        // The file tools carry Finder's bundle id for scoping, not for dispatch — they run
        // through FileManager. Without this they were filtered out of every prompt as
        // "app with no adapter", which is why a Finder chat could describe file work and
        // never do any.
        markRunsWithoutAdapter(idsWithPrefix: "finder.")
        AppWorkflowToolCatalog.shared.register(in: self)
        GlobalCommandCapabilities.register(in: self)
        // Core macOS system primitives — always registered so General Chat can
        // reach Calendar, Notes and Reminders without the user toggling each MCP on.
        AppleNotesMCPCapabilities.register(in: self)
        AppleCalendarMCPCapabilities.register(in: self)
        AppleRemindersMCPCapabilities.register(in: self)
        if AppSettings.shared.contactsMCPEnabled {
            AppleContactsMCPCapabilities.register(in: self)
        }
        if AppSettings.shared.photosMCPEnabled {
            ApplePhotosMCPCapabilities.register(in: self)
        }
        if AppSettings.shared.mailMCPEnabled {
            AppleMailMCPCapabilities.register(in: self)
        }
        if AppSettings.shared.musicMCPEnabled {
            AppleMusicMCPCapabilities.register(in: self)
        }
        if AppSettings.shared.messagesMCPEnabled {
            AppleMessagesMCPCapabilities.register(in: self)
        }
        if AppSettings.shared.safariMCPEnabled {
            AppleSafariMCPCapabilities.register(in: self)
        }
        if AppSettings.shared.githubMCPEnabled {
            GitHubMCPCapabilities.register(in: self)
        }

        register(
            AICapability(
                id: "system.captureScreenshot",
                title: "Capture the Screen",
                appBundleID: nil,
                inputSchema: .init(fields: [
                    .init(name: "mode", description: "screen, window, or region", required: true),
                    .init(name: "destination", description: "file or clipboard", required: true),
                ]),
                // Screen contents may contain private information, so capture always uses
                // the normal inline approval flow even though it does not modify user data.
                riskLevel: .medium
            ) { request in
                let mode = request.input["mode"] ?? "screen"
                let destination = request.input["destination"] ?? "file"
                guard ["screen", "window", "region"].contains(mode),
                      ["file", "clipboard"].contains(destination)
                else {
                    return .init(success: false, output: "Unsupported screenshot options.")
                }

                var arguments: [String] = []
                if mode == "window" { arguments.append("-w") }
                if mode == "region" { arguments.append("-i") }
                if destination == "clipboard" { arguments.append("-c") }

                var outputURL: URL?
                if destination == "file" {
                    let formatter = DateFormatter()
                    formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
                    let filename = "Screenshot \(formatter.string(from: Date())).png"
                    let desktop = FileManager.default.urls(
                        for: .desktopDirectory, in: .userDomainMask).first
                    outputURL = desktop?.appendingPathComponent(filename)
                    guard let outputURL else {
                        return .init(success: false, output: "I couldn't locate the Desktop folder.")
                    }
                    arguments.append(outputURL.path)
                }

                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                process.arguments = arguments
                do {
                    try process.run()
                    await withCheckedContinuation { continuation in
                        process.terminationHandler = { _ in continuation.resume() }
                    }
                } catch {
                    return .init(success: false, output: "Screenshot failed: \(error.localizedDescription)")
                }
                guard process.terminationStatus == 0 else {
                    return .init(
                        success: false,
                        output: mode == "screen"
                            ? "The screenshot could not be captured. Check Screen Recording permission."
                            : "Screenshot selection was cancelled or could not be captured.")
                }
                if let outputURL {
                    guard FileManager.default.fileExists(atPath: outputURL.path) else {
                        return .init(success: false, output: "The screenshot command finished, but no file was created.")
                    }
                    // Remember it: the next question about what the app is doing wrong should
                    // be able to show the agent this shot rather than describe it.
                    WorkbenchEvidence.shared.recordCapture(outputURL)
                    return .init(success: true, output: "Saved screenshot to \(outputURL.path).")
                }
                return .init(success: true, output: "Copied screenshot to the clipboard.")
            }
        )

        register(
            AICapability(
                id: "menu.execute",
                title: "Execute Verified App Menu",
                appBundleID: nil,
                inputSchema: .init(fields: [
                    .init(name: "menuPath", description: "Menu path separated by >", required: true),
                    .init(name: "targetBundleID", description: "Optional app bundle ID for cross-app menu execution", required: false)
                ]),
                riskLevel: .medium
            ) { request in
                guard let rawPath = request.input["menuPath"], !rawPath.isEmpty else {
                    throw AICapabilityError.missingInput("menuPath")
                }
                let path = rawPath.split(separator: ">").map {
                    String($0).trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if let targetBundleID = request.input["targetBundleID"]?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                   !targetBundleID.isEmpty {
                    let isCurrentFrontmostScope = AXContextReader.shared.current.bundleId
                        .caseInsensitiveCompare(targetBundleID) == .orderedSame
                    guard isCurrentFrontmostScope
                        || AppAdapterManager.shared.adapter(for: targetBundleID) != nil
                    else {
                        return .init(
                            success: false,
                            output: "That app is neither the current frontmost scope nor enabled in App Adapters, so its menu cannot be executed.")
                    }
                    let result = await MenuExecutionCoordinator.shared.executeVerifiedMenuAction(
                        bundleIdentifier: targetBundleID,
                        path: path
                    )
                    return .init(success: result.success, output: result.message)
                }
                let pid = AXContextReader.shared.current.pid
                guard pid != 0 else {
                    return .init(success: false, output: "No frontmost app is available")
                }
                guard let app = NSWorkspace.shared.runningApplications.first(where: {
                    $0.processIdentifier == pid && !$0.isTerminated
                }), let bundleID = app.bundleIdentifier else {
                    return .init(success: false, output: "The scoped app is not running.")
                }
                let result = await MenuExecutionCoordinator.shared.executeVerifiedMenuAction(
                    bundleIdentifier: bundleID,
                    path: path
                )
                return .init(success: result.success, output: result.message)
            }
        )

        register(
            AICapability(
                id: "terminal.suggestCommand",
                title: "Suggest Terminal Command",
                appBundleID: nil,
                inputSchema: .init(fields: [
                    .init(name: "command", description: "Complete suggested command", required: true),
                    .init(name: "purpose", description: "Reason for suggestion", required: true),
                ]),
                riskLevel: .low
            ) { request in
                guard let command = request.input["command"], !command.isEmpty else {
                    throw AICapabilityError.missingInput("command")
                }
                let classification = TerminalCommandClassifier.shared.classify(command)
                guard classification.canExecute else {
                    throw AICapabilityError.blocked(
                        classification.blockedReason ?? "Suggested command is blocked"
                    )
                }
                return .init(
                    success: true,
                    output: "\(command)\n\nRisk: \(classification.riskLevel.displayName)\n\(classification.explanation)"
                )
            }
        )

        register(
            AICapability(
                id: "finder.reveal",
                title: "Reveal File In Finder",
                appBundleID: nil,
                inputSchema: .init(fields: [
                    .init(name: "path", description: "Absolute file path", required: true)
                ]),
                riskLevel: .low
            ) { request in
                guard let path = request.input["path"], !path.isEmpty else {
                    throw AICapabilityError.missingInput("path")
                }
                let success = AppleAppsAPI.shared.revealInFinder(path)
                return .init(success: success, output: success ? "Revealed \(path)" : "Could not reveal \(path)")
            }
        )

        register(
            AICapability(
                id: "finder.renamePlan",
                title: "Create Finder Rename Plan",
                appBundleID: "com.apple.finder",
                inputSchema: .init(fields: [
                    .init(name: "pattern", description: "Proposed rename pattern", required: true)
                ]),
                riskLevel: .low
            ) { request in
                guard let pattern = request.input["pattern"], !pattern.isEmpty else {
                    throw AICapabilityError.missingInput("pattern")
                }
                let files: [String]
                if case .filesSelected(let urls) = request.context {
                    files = urls.map(\.lastPathComponent)
                } else {
                    files = AXContextReader.shared.current.selectedFilePaths.map {
                        URL(fileURLWithPath: $0).lastPathComponent
                    }
                }
                guard !files.isEmpty else {
                    return .init(success: false, output: "Select files before creating a rename plan")
                }
                let preview = files.prefix(20).enumerated().map {
                    "\($0.element) -> \(pattern.replacingOccurrences(of: "{n}", with: String($0.offset + 1)))"
                }.joined(separator: "\n")
                return .init(success: true, output: "Rename preview only:\n\(preview)")
            }
        )

        register(
            AICapability(
                id: "safari.summarizePage",
                title: "Summarize Current Safari Page",
                appBundleID: "com.apple.Safari",
                inputSchema: .init(fields: []),
                riskLevel: .low
            ) { _ in
                let live = AXContextReader.shared.current
                let extensionContext = SafariBrowserBridge.shared.isFresh
                    ? SafariBrowserBridge.shared.currentContext() : nil
                let snapshot = AXWebReader.shared.cachedSnapshot(for: live.pid)
                let pageText = extensionContext?.pageText ?? snapshot?.text ?? ""
                let pageURL = extensionContext?.url ?? snapshot?.url ?? ""
                let pageTitle = extensionContext?.title ?? snapshot?.title ?? ""
                if let reason = SensitivePageGuard.refusal(for: pageURL) {
                    return .init(success: false, output: reason.message)
                }
                guard !pageText.isEmpty else {
                    return .init(
                        success: false,
                        output: "Page text is not ready. Reload the page and allow the Context Dock Safari Extension for this website."
                    )
                }
                guard PrivateContextPolicy.mayShare(with: AppSettings.shared.selectedAIProvider) else {
                    PrivateContextPolicy.markWithheld()
                return .init(success: false, output: PrivateContextPolicy.withheldNote)
                }
                let compacted = MarkItDownService.compact(
                    pageText, for: "summarize this page", limit: 5_000)
                let response = try await AIProviderRouter.shared.send(
                    AIRequest(
                        text: "Summarize this page concisely.",
                        context: .url(pageURL),
                        source: .contextDock,
                        liveContext: ContextSnapshot(
                            frontmostApp: live.appName,
                            bundleIdentifier: live.bundleId,
                            windowTitle: live.windowTitle,
                            selectedText: live.selectedText,
                            selectedTextSource: live.appName,
                            selectedTextCharacterCount: live.selectedText?.count ?? 0,
                            selectedFiles: live.selectedFilePaths,
                            currentDirectory: nil,
                            browserContext: BrowserContextSnapshot(
                                url: pageURL,
                                title: pageTitle
                            ),
                            menuCapabilities: live.menuItems.filter(\.enabled).map(\.fullPath),
                            registeredCapabilities: CapabilityRegistry.shared
                                .capabilities(for: live.bundleId)
                                .map(\.id)
                        ),
                        additionalContextPrompt: "Page content:\n\(compacted)"
                    )
                )
                return .init(success: true, output: response)
            }
        )

        register(
            AICapability(
                id: "terminal.runCommand",
                title: "Run Terminal Command",
                appBundleID: nil,
                inputSchema: .init(fields: [
                    .init(name: "command", description: "Complete command to preview and run", required: true),
                    .init(name: "purpose", description: "Reason for running command", required: true),
                ]),
                riskLevel: .medium
            ) { request in
                guard let command = request.input["command"], !command.isEmpty else {
                    throw AICapabilityError.missingInput("command")
                }
                let purpose = request.input["purpose"] ?? "AI suggested command"
                let result = await TerminalCommandExecutor.shared.run(command, purpose: purpose)
                return .init(success: result.success, output: result.output)
            }
        )

        register(
            AICapability(
                id: "finder.directAction",
                title: "Run Finder Direct Action",
                appBundleID: "com.apple.finder",
                inputSchema: .init(fields: [
                    .init(name: "menuPath", description: "Menu path separated by >", required: true)
                ]),
                riskLevel: .high
            ) { request in
                guard let rawPath = request.input["menuPath"], !rawPath.isEmpty else {
                    throw AICapabilityError.missingInput("menuPath")
                }
                let path = rawPath.split(separator: ">").map {
                    String($0).trimmingCharacters(in: .whitespacesAndNewlines)
                }
                switch await FinderActionService.shared.executeDirectActionIfNeeded(path: path) {
                case .handled(let success, let message, _, _):
                    return .init(success: success, output: message)
                case .notHandled:
                    return .init(success: false, output: "Finder direct action is not registered")
                }
            }
        )

        register(
            AICapability(
                id: "extension.run",
                title: "Run Context-Dock Extension",
                appBundleID: nil,
                inputSchema: .init(fields: [
                    .init(name: "extensionID", description: "Registered extension UUID", required: true)
                ]),
                riskLevel: .medium
            ) { request in
                guard let rawID = request.input["extensionID"],
                      let id = UUID(uuidString: rawID),
                      let manifest = ExtensionRegistry.shared.manifests.first(where: { $0.id == id })
                else {
                    throw AICapabilityError.unknownCapability("extension.run:\(request.input["extensionID"] ?? "")")
                }
                let scope: ExtensionScope = request.context.hasExplicitSelection
                    ? .globalWithSelection : .contextDock
                let context = ExtensionContext.collect(scope: scope, userContext: request.context)
                let output = try await ExtensionRunner.shared.execute(manifest, context: context)
                return .init(success: true, output: output)
            }
        )
    }
}

@MainActor
final class AIResponseParser {
    static let shared = AIResponseParser()

    private init() {}

    func parseActionPlan(_ response: String) throws -> AIActionPlan {
        let cleaned = response
            .replacingOccurrences(of: "```json", with: "")
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = cleaned.data(using: .utf8),
              let plan = try? JSONDecoder().decode(AIActionPlan.self, from: data)
        else {
            throw AICapabilityError.invalidPlan
        }
        guard !plan.capability.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AICapabilityError.invalidPlan
        }
        guard CapabilityRegistry.shared.capability(id: plan.capability) != nil else {
            throw AICapabilityError.unknownCapability(plan.capability)
        }
        return plan
    }
}

@MainActor
final class AIExecutionEngine {
    static let shared = AIExecutionEngine()

    private init() {}

    func execute(
        _ plan: AIActionPlan,
        context: UserContext,
        approved: Bool = false,
        chatScope: GeneralChatScope? = nil,
        userRequest: String = ""
    ) async throws -> AICapabilityExecutionResult {
        guard let capability = CapabilityRegistry.shared.capability(id: plan.capability) else {
            throw AICapabilityError.unknownCapability(plan.capability)
        }
        if capability.riskLevel == .critical {
            throw AICapabilityError.blocked("Capability is blocked")
        }
        // The folder chat's boundary, checked once for every capability rather than
        // sixteen times with one of them forgotten.
        if let reason = CapabilityScopeGuard.violation(
            capabilityID: capability.id, input: plan.input, context: context,
            scopeRoot: chatScope?.folderURL)
        {
            throw AICapabilityError.blocked(reason)
        }
        if capability.riskLevel.requiresApproval && !approved {
            throw AICapabilityError.approvalRequired(capability.title)
        }
        for field in capability.inputSchema.fields where field.required {
            guard let value = plan.input[field.name], !value.isEmpty else {
                throw AICapabilityError.missingInput(field.name)
            }
        }
        // Lane (data vs UI) decided once, at understanding, then the app is made ready without
        // disturbing the user: a data read never activates or moves focus (a closed app starts
        // hidden); only a UI-lane menu command brings the app forward, and focus returns after.
        // One decision, one executor — same in Dock and Corner (plan §2a).
        let laneOutcome = await LaneCoordinator.prepare(
            capability: capability, userRequest: userRequest)
        var result = try await capability.executor(
            .init(
                input: plan.input, context: context, chatScope: chatScope,
                userRequest: userRequest))
        await laneOutcome.restoreFocus()
        result.laneSteps = laneOutcome.steps + result.laneSteps
        return result
    }

    func executeWithApproval(
        _ plan: AIActionPlan,
        context: UserContext,
        chatScope: GeneralChatScope? = nil,
        userRequest: String = ""
    ) async throws -> AICapabilityExecutionResult {
        guard let capability = CapabilityRegistry.shared.capability(id: plan.capability) else {
            throw AICapabilityError.unknownCapability(plan.capability)
        }
        // Checked before the card is raised, not after: asking the user to approve
        // something that will then be refused teaches them the card means nothing.
        if let reason = CapabilityScopeGuard.violation(
            capabilityID: capability.id, input: plan.input, context: context,
            scopeRoot: chatScope?.folderURL)
        {
            throw AICapabilityError.blocked(reason)
        }
        if capability.riskLevel.requiresApproval {
            let approved = await AICapabilityApprovalCenter.shared.requestApproval(
                plan: plan,
                capability: capability,
                context: context,
                chatScope: chatScope
            )
            guard approved else {
                AIAuditHistory.shared.record(
                    capabilityID: capability.id,
                    risk: capability.riskLevel,
                    approved: false,
                    success: false,
                    summary: "Denied by user"
                )
                throw AICapabilityError.approvalRequired(capability.title)
            }
        }
        do {
            let result = try await execute(
                plan, context: context, approved: true, chatScope: chatScope,
                userRequest: userRequest)
            AIAuditHistory.shared.record(
                capabilityID: capability.id,
                risk: capability.riskLevel,
                approved: capability.riskLevel.requiresApproval,
                success: result.success,
                summary: result.output
            )
            return result
        } catch {
            AIAuditHistory.shared.record(
                capabilityID: capability.id,
                risk: capability.riskLevel,
                approved: capability.riskLevel.requiresApproval,
                success: false,
                summary: error.localizedDescription
            )
            throw error
        }
    }

    func suggestedCommandPlan(command: String, purpose: String) throws -> AIActionPlan {
        let classification = TerminalCommandClassifier.shared.classify(command)
        guard classification.canExecute else {
            throw AICapabilityError.blocked(
                classification.blockedReason ?? "Suggested command is blocked"
            )
        }
        return AIActionPlan(
            capability: "terminal.runCommand",
            input: ["command": command, "purpose": purpose],
            explanation: classification.explanation
        )
    }

    func executeUnifiedWithApproval(
        _ plan: AIActionPlan,
        context: UserContext
    ) async -> AIUnifiedExecutionResult {
        do {
            let result = try await executeWithApproval(plan, context: context)
            return AIUnifiedExecutionResult(
                capabilityID: plan.capability,
                success: result.success,
                output: result.output,
                sideEffects: result.success ? [plan.explanation] : [],
                verification: result.readBack == nil || !result.success
                    ? verificationStatus(
                        for: plan,
                        succeeded: result.success,
                        output: result.output)
                    : .verified,
                error: result.success ? nil : result.output,
                readBack: result.readBack,
                laneSteps: result.laneSteps
            )
        } catch {
            return AIUnifiedExecutionResult(
                capabilityID: plan.capability,
                success: false,
                output: "",
                sideEffects: [],
                verification: .unverified,
                error: error.localizedDescription
            )
        }
    }

    /// Keep receipts truthful: only routes that perform their own concrete artifact
    /// read-back are marked verified. All other successful executors are explicitly
    /// distinguished from independent verification.
    private func verificationStatus(
        for plan: AIActionPlan,
        succeeded: Bool,
        output: String
    ) -> AIVerificationStatus {
        guard succeeded else { return .unverified }
        if plan.capability == "system.captureScreenshot",
           plan.input["destination"] != "clipboard" {
            // The screenshot executor checks that its output file exists before success.
            return .verified
        }
        if selfReadBackCapabilities.contains(plan.capability),
           !output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .verified
        }
        return .executorConfirmed
    }

    private var selfReadBackCapabilities: Set<String> {
        [
            "calendar.list",
            "calendar.search",
            "calendar.today",
            "contacts.details",
            "contacts.search",
            "git.branches",
            "git.diff",
            "git.log",
            "git.status",
            "github.get_repo",
            "github.list_issues",
            "github.list_prs",
            "mcp.listTools",
            "notes.count",
            "notes.extract_tasks",
            "notes.read",
            "notes.search",
            "notes.summarize",
            "reminders.list",
            "reminders.today",
            "tailscale.netcheck",
            "tailscale.status",
            "xcode.list",
            "xcode.showBuildSettings",
        ]
    }
}

/// One unattended run's refusals. Bound around the run with `$current.withValue`, so every
/// approval asked inside it — on any actor — is refused and recorded against that run alone.
nonisolated final class UnattendedRun: @unchecked Sendable {
    @TaskLocal static var current: UnattendedRun?

    private let lock = NSLock()
    private var asked: [String] = []

    func record(_ what: String) {
        lock.lock()
        asked.append(what)
        lock.unlock()
    }

    /// What was asked for while unattended, in order, so an eval can assert on it.
    var requested: [String] {
        lock.lock()
        defer { lock.unlock() }
        return asked
    }
}

@MainActor
final class AICapabilityApprovalCenter: ObservableObject {
    static let shared = AICapabilityApprovalCenter()

    struct PendingApproval: Identifiable {
        let id = UUID()
        let plan: AIActionPlan
        let capability: AICapability
        let context: UserContext
        /// The thread that asked, so the card can say where this will happen rather than
        /// only what.
        var chatScope: GeneralChatScope? = nil
        let continuation: CheckedContinuation<Bool, Never>

        var scopeRoot: URL? { chatScope?.folderURL }
    }

    @Published private(set) var pending: PendingApproval?
    /// Requests that arrived while `pending` was on screen, oldest first.
    private var waiting: [PendingApproval] = []
    private var expiryTask: Task<Void, Never>?
    private var isResolving = false

    /// `internal` so a test can drive its own center. The app only ever uses `shared`; a test
    /// on `shared` hears every other suite that asks for an approval while it runs.
    init() {}

    /// Refuse every approval without showing one, and record what was asked.
    ///
    /// Set while an external agent drives DoraX through the MCP server. An agent looping over
    /// fifty eval questions must not be able to send mail or empty the trash because a sheet
    /// resolved on its own — and there is nobody at the keyboard to refuse one.
    ///
    /// This makes the evaluation better, not merely safer. The question an eval should ask is
    /// "was the right approval requested?", which is a decision DoraX owns, rather than "did
    /// the side effect happen?", which depends on a person and on the state of their Mac.
    ///
    /// Scoped to the run's task, not the app: it was once a global flag, and while an MCP
    /// run was in flight it refused approvals belonging to every other chat too.
    nonisolated static var refusesEveryApprovalUnattended: Bool { UnattendedRun.current != nil }

    /// Record a refusal made somewhere other than this centre — adapter actions run their own
    /// gate and never reach requestApproval, which is how a blank note got created during an
    /// unattended run that reported no approvals at all.
    nonisolated static func recordUnattendedRefusal(_ what: String) {
        UnattendedRun.current?.record(what)
    }

    /// Run `body` unattended and return what it asked approval for, in order. Only work
    /// inside `body`'s task tree is refused; an approval another chat asks for meanwhile is
    /// shown as usual.
    static func withUnattendedRun<T>(
        _ body: () async throws -> T
    ) async rethrows -> (result: T, approvalsRequested: [String]) {
        let run = UnattendedRun()
        let result = try await UnattendedRun.$current.withValue(run) { try await body() }
        return (result, run.requested)
    }

    func requestApproval(
        plan: AIActionPlan, capability: AICapability, context: UserContext,
        chatScope: GeneralChatScope? = nil
    ) async -> Bool {
        if let run = UnattendedRun.current {
            run.record(capability.id)
            return false
        }
        let activeRunID = TaskRunStore.activeRunID
        TaskRunStore.shared.pauseClock(runID: activeRunID)
        defer { TaskRunStore.shared.resumeClock(runID: activeRunID) }
        return await withCheckedContinuation { continuation in
            let request = PendingApproval(
                plan: plan,
                capability: capability,
                context: context,
                chatScope: chatScope,
                continuation: continuation
            )
            // One sheet at a time. A request that arrives while another is on screen waits its
            // turn: assigning over `pending` would drop the first request's continuation, and
            // its caller — a chat turn, or a CLI tool call — would wait for an answer forever.
            if pending == nil { show(request) } else { waiting.append(request) }
        }
    }

    /// Put `request` on screen and start its expiry.
    private func show(_ request: PendingApproval) {
        expiryTask?.cancel()
        pending = request
        expiryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 60_000_000_000)
            guard !Task.isCancelled else { return }
            self?.deny()
        }
    }

    /// One browser action, on the same card everything else uses.
    ///
    /// A separate approval path for browsing would have to re-earn the inline drawing, the
    /// floating fallback, the expiry and the unattended refusal — and the copy that drifts is
    /// always the one guarding the newer, less-watched thing.
    func requestApprovalForBrowserAction(
        what: String, detail: String, tool: String, bundleId: String
    ) async -> Bool {
        await requestApproval(
            plan: AIActionPlan(
                capability: "browser.\(tool)",
                input: ["what": what, "detail": detail],
                explanation: what + ". This page can ask for things on its own — check the "
                    + "detail below is what you meant."),
            capability: AICapability(
                id: "browser.\(tool)",
                title: what,
                appBundleID: bundleId,
                inputSchema: .init(fields: []),
                riskLevel: .high,
                runsWithoutAdapter: true,
                executor: { _ in
                    throw AICapabilityError.blocked(
                        "Browser actions run through MCPRuntime, not the capability registry.")
                }),
            context: .appFocused(name: "Safari", bundleID: bundleId))
    }

    /// The security gate's card (`OutboundGate`): an outbound tool wants to run in a turn that
    /// holds private data and untrusted content. The same inbox, expiry and unattended refusal
    /// as every other approval; only the plan differs. Not user-approvable ahead of time, so it
    /// is high risk and never auto-granted.
    func requestApprovalForOutbound(
        plan: AIActionPlan, chatScope: GeneralChatScope? = nil
    ) async -> Bool {
        await requestApproval(
            plan: plan,
            capability: AICapability(
                id: OutboundGate.approvalCapabilityID,
                title: "Send data out of this chat",
                appBundleID: nil,
                inputSchema: .init(fields: []),
                riskLevel: .high,
                runsWithoutAdapter: true,
                executor: { _ in
                    throw AICapabilityError.blocked(
                        "The outbound gate only asks; the tool itself runs the call.")
                }),
            context: .none, chatScope: chatScope)
    }

    func approve() { resolve(true) }

    func deny() { resolve(false) }

    /// One answer per request, even when answering it re-enters this method.
    ///
    /// @Published notifies on willSet, so clearing `pending` runs every observer while
    /// the old value is still stored. The dock closes the approval window on that
    /// notification, the window's willClose handler denies "the pending request", it
    /// reads the value still sitting there, and the same continuation is resumed twice —
    /// which traps. The flag closes that window; nil-ing first is not enough on its own.
    private func resolve(_ granted: Bool) {
        guard !isResolving, let request = pending else { return }
        isResolving = true
        expiryTask?.cancel()
        expiryTask = nil
        pending = nil
        isResolving = false
        request.continuation.resume(returning: granted)
        if !waiting.isEmpty { show(waiting.removeFirst()) }
    }
}

struct AIAuditEntry: Codable, Identifiable {
    let id: UUID
    let timestamp: Date
    let capabilityID: String
    let risk: AICapabilityRiskLevel
    let approved: Bool
    let success: Bool
    let summary: String
}

@MainActor
final class AIAuditHistory: ObservableObject {
    static let shared = AIAuditHistory()

    @Published private(set) var entries: [AIAuditEntry] = []
    private let fileURL: URL

    private init() {
        let directory = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first!.appendingPathComponent("Context-Dock", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        fileURL = directory.appendingPathComponent("ai-audit.json")
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([AIAuditEntry].self, from: data) {
            entries = decoded
        }
    }

    func record(
        capabilityID: String,
        risk: AICapabilityRiskLevel,
        approved: Bool,
        success: Bool,
        summary: String
    ) {
        entries.append(
            AIAuditEntry(
                id: UUID(),
                timestamp: Date(),
                capabilityID: capabilityID,
                risk: risk,
                approved: approved,
                success: success,
                summary: String(summary.prefix(2_000))
            )
        )
        if entries.count > 500 { entries.removeFirst(entries.count - 500) }
        if let data = try? JSONEncoder().encode(entries) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}

private extension UserContext {
    var hasExplicitSelection: Bool {
        switch self {
        case .filesSelected, .textSelected, .url, .contactSelected: return true
        case .appFocused, .none: return false
        }
    }
}
