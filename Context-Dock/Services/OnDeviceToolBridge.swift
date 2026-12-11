// OnDeviceToolBridge.swift
// Context-Dock
//
// Exposes AppAdapter actions as FoundationModels `Tool` conforming types so
// on-device Apple Intelligence can execute them directly during generation.
//
// Architecture:
//   AdapterActionTool  — wraps a single AdapterAction (menubar, script, URL, shortcut)
//   ShellCommandTool   — lets the model run arbitrary shell commands with AX context
//   ListAdaptersTool   — lets the model discover what actions are available for an app
//   OnDeviceToolSession — builds a LanguageModelSession with the right tools attached
//                         and runs a multi-turn tool loop, returning the final text.

#if canImport(FoundationModels)
import FoundationModels
import AppKit
import Foundation
import Vision
import CoreGraphics
import ScreenCaptureKit
import Contacts
import Synchronization

// MARK: - The outbound gate for one on-device turn (E1c)

/// FoundationModels calls these tools itself, not through the registry's `dispatch`, so the
/// outbound gate never saw them: an Apple Intelligence turn that read a hostile email could run
/// a shell command or start a message with nothing asked. Each outbound tool asks the gate
/// here, with the turn's taint, and each private read is recorded against the same turn —
/// the decision and the card are the registry's own, as on every other provider.
struct OnDeviceTurnGate: Sendable {
    let turn: AgentTurnToken

    /// Opens the turn's record: what the user typed, the prompt it starts with, and whether the
    /// scoped app's own content (a mailbox, a thread) is already in front of the model.
    static func begin(
        message: String, systemPrompt: String, bundleId: String,
        registry: AgentToolRegistry = .shared
    ) -> OnDeviceTurnGate {
        OnDeviceTurnGate(turn: registry.beginTurn(
            userText: TurnUserText.current ?? [message],
            promptBlocks: [systemPrompt, message],
            startsPrivate: OutboundGate.isPrivateDataApp(bundleID: bundleId),
            startsUntrusted: OutboundGate.isThirdPartyContentApp(bundleID: bundleId),
            query: message,
            surfaceReadsOnly: TurnToolBudget.current?.surfaceReadsOnly ?? false))
    }

    func end(registry: AgentToolRegistry = .shared) { registry.endTurn(turn) }

    /// nil when the call may go ahead; otherwise what to tell the model instead. Nothing ran.
    /// `toolName` and `arguments` are in the registry's vocabulary (`run_command`, ...).
    func check(
        toolName: String, arguments: [String: Any], registry: AgentToolRegistry = .shared
    ) async -> String? {
        guard let target = OutboundGate.target(
            toolName: toolName, arguments: arguments, lookups: registry.outboundLookups)
        else { return nil }
        return await registry.gateOutbound(
            target: target,
            what: AgentToolRegistry.outboundDescription(name: toolName, arguments: arguments),
            turn: turn, chatScope: nil)?.output
    }

    @MainActor
    func writeRefusal(
        toolName: String = "operate_app",
        arguments: [String: Any] = [:],
        registry: AgentToolRegistry = .shared
    ) -> String? {
        guard let state = registry.turnState(for: turn) else { return nil }
        return registry.readOnlyRefusal(
            toolName: toolName,
            arguments: arguments,
            turnEffect: state.effect,
            surfaceReadsOnly: state.surfaceReadsOnly
        )
    }

    @MainActor
    func authorizeCapabilityWrite(
        id: String,
        input: [String: String],
        registry: AgentToolRegistry = .shared
    ) async -> String? {
        if let refusal = writeRefusal(
            toolName: "run_capability", arguments: ["capability_id": id], registry: registry)
        {
            return refusal
        }
        if let held = await check(
            toolName: "run_capability",
            arguments: ["capability_id": id, "input": input],
            registry: registry)
        {
            return held
        }
        if AICapabilityApprovalCenter.refusesEveryApprovalUnattended {
            AICapabilityApprovalCenter.recordUnattendedRefusal("ondevice:\(id)")
            return "Unattended runs cannot approve changes."
        }
        if let capability = CapabilityRegistry.shared.capability(id: id),
            capability.riskLevel != .low
        {
            let plan = AIActionPlan(
                capability: id,
                input: input,
                explanation: "Requested by on-device assistant"
            )
            let approved = await AICapabilityApprovalCenter.shared.requestApproval(
                plan: plan, capability: capability, context: .none)
            if !approved {
                return "Cancelled by user."
            }
        }
        return nil
    }

    /// A read of the user's data finished. `untrusted`: other people wrote it (mail,
    /// messages, notes, whatever is on screen).
    func noteRead(untrusted: Bool, registry: AgentToolRegistry = .shared) {
        registry.taint.notePrivateRead(turn)
        if untrusted { registry.taint.noteUntrusted(turn) }
    }
}

// MARK: - AdapterActionTool

/// Captures the command results produced inside one Foundation Models tool session.
/// Apple Intelligence is allowed to finish a tool turn without generating prose; in
/// that case we still return the real CLI result instead of a vague "Done" response.
/// Not `fileprivate`: `CLIAdapterTool` takes it, and that tool's init is internal so a
/// test can drive the gate the tool enforces.
final class OnDeviceToolRunRecorder: Sendable {
    private let entries = Mutex<[(command: String, output: String, success: Bool)]>([])

    func record(command: String, output: String, success: Bool) {
        entries.withLock { $0.append((command, output, success)) }
    }

    var entryCount: Int {
        entries.withLock { $0.count }
    }

    func allReceipts() -> [DoraXActionReceipt] {
        let snapshot = entries.withLock { $0 }
        return snapshot.map {
            DoraXActionReceipt(command: $0.command, output: $0.output, success: $0.success)
        }
    }

    func fallbackResponse() -> String? {
        let snapshot = entries.withLock { $0 }
        guard !snapshot.isEmpty else { return nil }

        return snapshot.map { entry in
            let result = entry.output.trimmingCharacters(in: .whitespacesAndNewlines)
            let heading = entry.success ? "Command completed: \(entry.command)" : "Command failed: \(entry.command)"
            guard !result.isEmpty else { return heading }
            return "\(heading)\n\(String(result.prefix(4_000)))"
        }.joined(separator: "\n\n")
    }

    nonisolated static func looksLikeFailure(_ output: String) -> Bool {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        let failurePrefixes = [
            "Cancelled", "Error:", "Failed", "Permission", "Unattended runs cannot",
            "Did not run", "Not allowed", "Blocked", "Withheld — ",
        ]
        return failurePrefixes.contains { trimmed.hasPrefix($0) }
    }
}

@available(macOS 26.0, *)
private struct RecordingOnDeviceTool<Base: Tool>: Tool where Base.Output == String {
    let base: Base
    let recorder: OnDeviceToolRunRecorder

    var name: String { base.name }
    var description: String { base.description }
    var parameters: GenerationSchema { base.parameters }
    var includesSchemaInInstructions: Bool { base.includesSchemaInInstructions }

    func call(arguments: Base.Arguments) async throws -> String {
        let before = recorder.entryCount
        do {
            let output = try await base.call(arguments: arguments)
            if recorder.entryCount == before {
                recorder.record(
                    command: base.name,
                    output: output,
                    success: !OnDeviceToolRunRecorder.looksLikeFailure(output)
                )
            }
            return output
        } catch {
            if recorder.entryCount == before {
                recorder.record(
                    command: base.name,
                    output: error.localizedDescription,
                    success: false
                )
            }
            throw error
        }
    }
}

@available(macOS 26.0, *)
extension Tool where Output == String {
    fileprivate func recorded(in recorder: OnDeviceToolRunRecorder?) -> any Tool {
        guard let recorder else { return self }
        return RecordingOnDeviceTool(base: self, recorder: recorder)
    }
}

/// Wraps one AdapterAction as a FoundationModels Tool.
/// The model can call it by the action's id, and receives the execution output.
@available(macOS 26.0, *)
struct AdapterActionTool: Tool {

    let name: String
    let description: String

    // The underlying action + the bundle ID it belongs to
    private let action: AdapterAction
    private let bundleId: String
    private let axContext: AXContext
    private let gate: OnDeviceTurnGate?

    init(
        action: AdapterAction, bundleId: String, axContext: AXContext,
        gate: OnDeviceTurnGate? = nil
    ) {
        // Tool names must be identifier-safe (alphanumeric + underscore)
        self.name = action.id
            .replacingOccurrences(of: ".", with: "_")
            .replacingOccurrences(of: "-", with: "_")
            .replacingOccurrences(of: " ", with: "_")
        self.description = action.description.isEmpty ? action.name : action.description
        self.action = action
        self.bundleId = bundleId
        self.axContext = axContext
        self.gate = gate
    }

    // No parameters — adapter actions are fully self-contained.
    // The model decides WHICH action to call; the action knows what to do.
    @Generable
    struct Arguments {}

    func call(arguments: Arguments) async throws -> String {
        if let refusal = await gate?.writeRefusal(
            toolName: "run_adapter_action", arguments: ["action_id": action.id])
        {
            return "❌ \(action.name) did not run: \(refusal)"
        }
        if let held = await gate?.check(
            toolName: "run_adapter_action", arguments: ["action_id": action.id])
        {
            return "❌ \(action.name) did not run: \(held)"
        }
        let query = await MainActor.run { TurnUserText.current?.last ?? "" }
        let (success, output) = await AppAdapterManager.shared.execute(
            action,
            context: axContext,
            targetBundleId: bundleId,
            query: query
        )
        return success
            ? (output.isEmpty ? "✅ \(action.name) completed." : output)
            : "❌ \(action.name) failed: \(output)"
    }
}

// MARK: - ShellCommandTool

/// Lets the model run a shell command and receive stdout back.
/// Gated behind the same approval flow used for cloud AI tool calls.
@available(macOS 26.0, *)
struct ShellCommandTool: Tool {
    let name = "run_shell_command"
    let description = "Run a shell command on the user's Mac with the normal approval flow and return the output. Use for file operations, searching, git commands, and CLI tools."

    private let recorder: OnDeviceToolRunRecorder?
    private let allowedExecutable: String?
    private let gate: OnDeviceTurnGate?

    init(
        recorder: OnDeviceToolRunRecorder? = nil,
        allowedExecutable: String? = nil,
        gate: OnDeviceTurnGate? = nil
    ) {
        self.recorder = recorder
        self.allowedExecutable = allowedExecutable
        self.gate = gate
    }

    fileprivate init(
        axContext: AXContext,
        recorder: OnDeviceToolRunRecorder? = nil,
        allowedExecutable: String? = nil,
        gate: OnDeviceTurnGate? = nil
    ) {
        self.recorder = recorder
        self.allowedExecutable = allowedExecutable
        self.gate = gate
    }

    @Generable
    struct Arguments {
        @Guide(description: "The bash command to run. Keep it safe and non-destructive unless the user explicitly asked.")
        var command: String
    }

    func call(arguments: Arguments) async throws -> String {
        let command = arguments.command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !command.isEmpty else { return "❌ No shell command provided." }
        if let allowedExecutable,
            !Self.isCommand(command, forExecutable: allowedExecutable)
        {
            return "❌ This scope may only run \(allowedExecutable) commands. Do not substitute another CLI."
        }
        if let refusal = await MainActor.run(body: {
            gate?.writeRefusal(toolName: "run_command", arguments: ["command": command])
        }) {
            return "❌ Did not run: \(refusal)"
        }
        if let held = await gate?.check(toolName: "run_command", arguments: ["command": command]) {
            return "❌ Did not run: \(held)"
        }

        let (success, output, _) = await TerminalCommandExecutor.shared.run(
            command,
            purpose: "On-device AI shell command"
        )
        let trimmedOutput = output.trimmingCharacters(in: .whitespacesAndNewlines)
        await MainActor.run {
            recorder?.record(command: command, output: trimmedOutput, success: success)
        }
        if success {
            return trimmedOutput.isEmpty ? "✅ Command completed." : trimmedOutput
        }
        return trimmedOutput.isEmpty ? "❌ Command failed." : "❌ \(trimmedOutput)"
    }

    private static func isCommand(_ command: String, forExecutable executable: String) -> Bool {
        // A CLI scope deliberately has no shell escape hatch. Inspect the first command
        // segment so `mole …` is valid while `mo …`, `date`, pipes, and chained commands
        // are rejected before they can execute.
        guard !command.contains(";") && !command.contains("|") && !command.contains("&&")
            && !command.contains("||")
        else { return false }
        guard let first = command.split(whereSeparator: \.isWhitespace).first else { return false }
        let basename = (String(first) as NSString).lastPathComponent
        return basename.caseInsensitiveCompare(executable) == .orderedSame
    }
}

// MARK: - StartNotchTimerTool

/// Starts a countdown timer displayed natively in the Dynamic Notch (#188).
/// Use this for all timer, alarm, and countdown requests instead of run_shell_command.
@available(macOS 26.0, *)
struct StartNotchTimerTool: Tool {
    let name = "start_notch_timer"
    let description = "Start a countdown timer shown in the Dynamic Notch. Use for any timer, alarm, or countdown request."

    @Generable
    struct Arguments {
        @Guide(description: "Duration in seconds. Convert from natural language: '1 min' → 60, '5 minutes' → 300, '1 hour 30 min' → 5400.")
        var seconds: Int

        @Guide(description: "Short label shown in the timer display, e.g. 'Tea', 'Pomodoro', 'Pasta'. Default: 'Timer'.")
        var label: String

        init() {
            self.seconds = 60
            self.label = "Timer"
        }
    }

    func call(arguments: Arguments) async throws -> String {
        let secs = max(1, arguments.seconds)
        let label = arguments.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Timer" : arguments.label
        await MainActor.run {
            DynamicNotchState.shared.startTimer(seconds: secs, label: label)
        }
        let mins = secs / 60
        let rem = secs % 60
        let display: String
        if mins > 0, rem > 0 { display = "\(mins)m \(rem)s" }
        else if mins > 0 { display = "\(mins)m" }
        else { display = "\(secs)s" }
        return "⏱ \(label) timer started — \(display) countdown in the notch."
    }
}

@available(macOS 26.0, *)
struct SpawnWorkerTool: Tool {
    let name = "spawn_worker"
    let description = "Launch a long-running or interactive terminal command in the current live terminal and return a worker ID immediately."

    private let allowedExecutable: String?
    private let gate: OnDeviceTurnGate?

    init(allowedExecutable: String? = nil, gate: OnDeviceTurnGate? = nil) {
        self.allowedExecutable = allowedExecutable
        self.gate = gate
    }

    @Generable
    struct Arguments {
        @Guide(description: "The command to launch.")
        var command: String

        @Guide(description: "Short purpose text describing why the command is being launched.")
        var purpose: String

        init() {
            self.command = ""
            self.purpose = "On-device AI worker"
        }
    }

    func call(arguments: Arguments) async throws -> String {
        let command = arguments.command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !command.isEmpty else { return "❌ No worker command provided." }
        if let allowedExecutable,
            !Self.isCommand(command, forExecutable: allowedExecutable)
        {
            return "❌ This scope may only run \(allowedExecutable) commands. Do not substitute another CLI."
        }

        let purpose = arguments.purpose.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedPurpose = purpose.isEmpty ? "On-device AI worker" : purpose
        if let refusal = await MainActor.run(body: {
            gate?.writeRefusal(
                toolName: "spawn_worker",
                arguments: ["command": command, "purpose": resolvedPurpose])
        }) {
            return "❌ Did not start: \(refusal)"
        }
        if let held = await gate?.check(toolName: "spawn_worker", arguments: ["command": command]) {
            return "❌ Did not start: \(held)"
        }
        let (approved, denialReason) = await TerminalAIBridge.shared.authorizeBackgroundCommand(
            command, purpose: resolvedPurpose)
        guard approved else { return "❌ Did not start: \(denialReason)" }
        let workerID = await TerminalCommandExecutor.shared.spawnWorker(
            command: command,
            purpose: resolvedPurpose
        )
        return "✅ Worker started: \(workerID)"
    }

    private static func isCommand(_ command: String, forExecutable executable: String) -> Bool {
        guard !command.contains(";") && !command.contains("|") && !command.contains("&&")
            && !command.contains("||")
        else { return false }
        guard let first = command.split(whereSeparator: \.isWhitespace).first else { return false }
        let basename = (String(first) as NSString).lastPathComponent
        return basename.caseInsensitiveCompare(executable) == .orderedSame
    }
}

@available(macOS 26.0, *)
struct SendKeysTool: Tool {
    let name = "send_keys"
    let description = "Send raw keystrokes to the active live terminal session after spawn_worker launches a TUI app."

    private let gate: OnDeviceTurnGate?

    init(gate: OnDeviceTurnGate? = nil) {
        self.gate = gate
    }

    @Generable
    struct Arguments {
        @Guide(description: "Keys to send. Supports plain text, \\r for Enter, \\u{1B} for Esc, \\u{03} for Ctrl-C, and ANSI arrow sequences.")
        var keys: String

        init() {
            self.keys = ""
        }
    }

    func call(arguments: Arguments) async throws -> String {
        let keys = arguments.keys
        guard !keys.isEmpty else { return "❌ No keys provided." }
        if keys.contains(where: { "⌘⌥⌃⇧".contains($0) }) {
            return "❌ Did not send: send_keys types into the terminal panel, where modifier keys do not exist."
        }
        if let refusal = await MainActor.run(body: {
            gate?.writeRefusal(toolName: "send_keys", arguments: ["keys": keys])
        }) {
            return "❌ Did not send: \(refusal)"
        }
        if let held = await gate?.check(toolName: "send_keys", arguments: ["keys": keys]) {
            return "❌ Did not send: \(held)"
        }
        let (approved, denialReason) = await TerminalAIBridge.shared.authorizeSendKeys(
            keys, purpose: "On-device AI keystrokes")
        guard approved else { return "❌ Did not send: \(denialReason)" }
        return await TerminalCommandExecutor.shared.sendKeys(keys)
    }
}

// MARK: - ListAdaptersTool

/// Lets the model discover what adapter actions are available for the current app.
@available(macOS 26.0, *)
struct ListAdaptersTool: Tool {
    let name = "list_available_actions"
    let description = "List all actions available for the current frontmost app. Call this if you're unsure what you can do."

    private let bundleId: String

    init(bundleId: String) { self.bundleId = bundleId }

    @Generable
    struct Arguments {}

    func call(arguments: Arguments) async throws -> String {
        let actions = await MainActor.run {
            AppAdapterManager.shared.actions(for: bundleId)
        }
        if actions.isEmpty {
            return "No adapter actions registered for this app. Use run_shell_command for custom operations."
        }
        let list = actions.map { "• \($0.id): \($0.name) — \($0.description)" }.joined(separator: "\n")
        return "Available actions:\n\(list)"
    }
}

// MARK: - Universal App Menu Tools

@available(macOS 26.0, *)
struct ListAppMenuActionsTool: Tool {
    let name = "list_app_menu_actions"
    let description = "List executable menu commands for the current scoped app. Use this before executing an app menu action if you are unsure of the exact path."

    private let bundleId: String
    private let appName: String
    private let processIdentifier: pid_t

    init(bundleId: String, appName: String, processIdentifier: pid_t) {
        self.bundleId = bundleId
        self.appName = appName
        self.processIdentifier = processIdentifier
    }

    @Generable
    struct Arguments {
        @Guide(description: "Optional filter text to narrow relevant menu actions, for example archive, reply, search, bookmarks, or export.")
        var query: String

        init() {
            self.query = ""
        }
    }

    private func rankedMenuItems(_ items: [AXMenuItem], query: String, maxResults: Int) -> [AXMenuItem] {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let executableItems = items.filter { item in
            item.children.isEmpty && !item.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }

        guard !trimmedQuery.isEmpty else {
            return Array(
                executableItems.sorted {
                    if $0.isEnabled != $1.isEnabled { return $0.isEnabled && !$1.isEnabled }
                    if $0.path.count != $1.path.count { return $0.path.count < $1.path.count }
                    return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
                }
                .prefix(maxResults)
            )
        }

        let matches = executableItems.filter { item in
            item.title.lowercased().contains(trimmedQuery)
                || item.path.contains { $0.lowercased().contains(trimmedQuery) }
        }

        return Array(
            matches.sorted {
                if $0.isEnabled != $1.isEnabled { return $0.isEnabled && !$1.isEnabled }
                let aPrefix = $0.title.lowercased().hasPrefix(trimmedQuery) ? 0 : 1
                let bPrefix = $1.title.lowercased().hasPrefix(trimmedQuery) ? 0 : 1
                if aPrefix != bPrefix { return aPrefix < bPrefix }
                if $0.path.count != $1.path.count { return $0.path.count < $1.path.count }
                return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
            }
            .prefix(maxResults)
        )
    }

    func call(arguments: Arguments) async throws -> String {
        return await MainActor.run {
            if let app = NSWorkspace.shared.runningApplications.first(where: {
                $0.bundleIdentifier == bundleId && !$0.isTerminated
            }) {
                let liveItems = AXMenuReader.shared.refreshAllMenuItems(for: app.processIdentifier, maxDepth: 6)
                if !liveItems.isEmpty {
                    AppMenuCapabilityCache.shared.store(items: liveItems, for: app)
                    let rankedItems = rankedMenuItems(
                        liveItems,
                        query: arguments.query,
                        maxResults: 24
                    )
                    if !rankedItems.isEmpty {
                        let lines = rankedItems.map { item in
                            let shortcut = item.shortcutDisplay.map { " [\($0)]" } ?? ""
                            let availability = item.isEnabled ? "" : " (disabled)"
                            return "- \(item.path.joined(separator: " > "))\(shortcut)\(availability)"
                        }
                        return "\(appName) actions:\n" + lines.joined(separator: "\n")
                    }
                }
            }

            let items = AppMenuCapabilityCache.shared.menuItems(
                bundleIdentifier: bundleId,
                appName: appName,
                processIdentifier: processIdentifier,
                query: arguments.query,
                maxResults: 24
            )

            guard !items.isEmpty else { return "No executable menu actions found for \(appName)." }

            let lines = items.map { item in
                let shortcut = item.shortcutDisplay.map { " [\($0)]" } ?? ""
                let availability = item.isEnabled ? "" : " (disabled)"
                return "- \(item.path.joined(separator: " > "))\(shortcut)\(availability)"
            }
            return "\(appName) actions:\n" + lines.joined(separator: "\n")
        }
    }
}

@available(macOS 26.0, *)
private func normalizedMenuTokenText(_ text: String) -> String {
    text
        .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        .lowercased()
        .replacingOccurrences(of: "…", with: "")
        .replacingOccurrences(of: "...", with: "")
        .replacingOccurrences(of: "[^a-z0-9]+", with: " ", options: .regularExpression)
        .trimmingCharacters(in: .whitespacesAndNewlines)
}

@available(macOS 26.0, *)
private func normalizedMenuPath(_ path: [String]) -> [String] {
    path.map(normalizedMenuTokenText)
}

@available(macOS 26.0, *)
private func menuIntentTokens(_ text: String) -> Set<String> {
    let stopWords: Set<String> = [
        "a", "an", "and", "app", "application", "do", "for", "in", "it", "me", "my",
        "of", "on", "please", "that", "the", "this", "to", "with"
    ]
    let aliases: [String: [String]] = [
        "bin": ["trash"],
        "delete": ["remove", "trash"],
        "find": ["search"],
        "fullscreen": ["full", "screen"],
        "minimise": ["minimize", "miniaturize"],
        "new": ["create", "add"],
        "prefs": ["preferences", "settings"],
        "preference": ["settings"],
        "preferences": ["settings"],
        "quit": ["exit"],
        "remove": ["delete"],
        "search": ["find"],
        "settings": ["preferences"],
        "trash": ["bin", "delete"]
    ]
    var tokens = Set(
        normalizedMenuTokenText(text)
            .split(separator: " ")
            .map(String.init)
            .filter { $0.count > 1 && !stopWords.contains($0) }
    )
    for token in Array(tokens) {
        for alias in aliases[token, default: []] {
            tokens.insert(alias)
        }
    }
    return tokens
}

@available(macOS 26.0, *)
private func menuCandidates(
    bundleId: String,
    appName: String,
    processIdentifier: pid_t,
    query: String,
    maxResults: Int = 80
) -> [AXMenuItem] {
    let runningApp = NSWorkspace.shared.runningApplications.first(where: {
        $0.bundleIdentifier == bundleId && !$0.isTerminated
    })
    if let runningApp {
        let live = AXMenuReader.shared.cachedAllMenuItems(
            for: runningApp.processIdentifier,
            maxDepth: 6
        )
        if !live.isEmpty {
            AppMenuCapabilityCache.shared.store(items: live, for: runningApp)
        }
    }

    let cached = AppMenuCapabilityCache.shared.menuItems(
        bundleIdentifier: bundleId,
        appName: appName,
        processIdentifier: processIdentifier,
        query: query,
        maxResults: maxResults
    )

    let live = runningApp.map {
        AXMenuReader.shared.cachedAllMenuItems(for: $0.processIdentifier, maxDepth: 6)
    } ?? []

    var seen = Set<String>()
    return (cached + live).filter { item in
        guard item.children.isEmpty,
              !item.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return false }
        let key = normalizedMenuPath(item.path).joined(separator: ">")
        return seen.insert(key).inserted
    }
}

@available(macOS 26.0, *)
func bestMenuMatch(
    intent: String,
    bundleId: String,
    appName: String,
    processIdentifier: pid_t
) -> AXMenuItem? {
    let intentTokens = menuIntentTokens(intent)
    guard !intentTokens.isEmpty else { return nil }
    let normalizedIntent = normalizedMenuTokenText(intent)

    let candidates = menuCandidates(
        bundleId: bundleId,
        appName: appName,
        processIdentifier: processIdentifier,
        query: normalizedIntent,
        maxResults: 120
    )

    let scored = candidates.compactMap { item -> (AXMenuItem, Double)? in
        let title = normalizedMenuTokenText(item.title)
        let pathText = normalizedMenuTokenText(item.path.joined(separator: " "))
        let pathTokens = menuIntentTokens(pathText)
        let overlap = intentTokens.intersection(pathTokens).count
        guard overlap > 0 || title.contains(normalizedIntent) || normalizedIntent.contains(title)
        else { return nil }

        var score = Double(overlap) * 12
        if title == normalizedIntent { score += 80 }
        if title.hasPrefix(normalizedIntent) || normalizedIntent.hasPrefix(title) { score += 32 }
        if title.contains(normalizedIntent) || normalizedIntent.contains(title) { score += 22 }
        if item.isEnabled { score += 8 } else { score -= 20 }
        score -= Double(max(0, item.path.count - 2)) * 1.5
        return (item, score)
    }
    .sorted {
        if $0.1 != $1.1 { return $0.1 > $1.1 }
        if $0.0.isEnabled != $1.0.isEnabled { return $0.0.isEnabled && !$1.0.isEnabled }
        return $0.0.path.count < $1.0.path.count
    }

    guard let best = scored.first, best.1 >= 12 else { return nil }
    return best.0
}

@available(macOS 26.0, *)
func menuSuggestions(
    intent: String,
    bundleId: String,
    appName: String,
    processIdentifier: pid_t
) -> [String] {
    let tokens = menuIntentTokens(intent)
    return menuCandidates(
        bundleId: bundleId,
        appName: appName,
        processIdentifier: processIdentifier,
        query: intent,
        maxResults: 40
    )
    .map { item -> (String, Int) in
        let count = tokens.intersection(menuIntentTokens(item.path.joined(separator: " "))).count
        let availability = item.isEnabled ? "" : " (disabled)"
        return ("- \(item.path.joined(separator: " > "))\(availability)", count)
    }
    .filter { $0.1 > 0 }
    .sorted { $0.1 > $1.1 }
    .prefix(5)
    .map(\.0)
}

@available(macOS 26.0, *)
struct ExecuteAppMenuPathTool: Tool {
    let name = "execute_app_menu_path"
    let description = "Execute an exact menu path from the current scoped app's known menu catalog. Only call this with a path returned by list_app_menu_actions or execute_app_menu_intent."

    private let bundleId: String
    private let appName: String
    private let gate: OnDeviceTurnGate?

    init(bundleId: String, appName: String, gate: OnDeviceTurnGate? = nil) {
        self.bundleId = bundleId
        self.appName = appName
        self.gate = gate
    }

    @Generable
    struct Arguments {
        @Guide(description: "Exact menu path components in order, for example [\"Message\", \"Archive\"] or [\"Edit\", \"Find\", \"Mailbox Search\"].")
        var path: [String]
    }

    func call(arguments: Arguments) async throws -> String {
        let trimmedPath = arguments.path
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !trimmedPath.isEmpty else { return "❌ No app menu path provided." }
        if let refusal = await gate?.writeRefusal(
            toolName: "run_menu_command", arguments: ["path": trimmedPath])
        {
            return "❌ Did not run: \(refusal)"
        }
        if let held = await gate?.check(
            toolName: "run_menu_command", arguments: ["path": trimmedPath.joined(separator: " > ")])
        {
            return "❌ Did not run: \(held)"
        }

        guard let targetApp = NSWorkspace.shared.runningApplications.first(where: {
            $0.bundleIdentifier == bundleId && !$0.isTerminated
        }) else {
            return "❌ \(appName) is not running."
        }

        let validation = await MainActor.run { () -> AXMenuItem? in
            AppMenuCapabilityCache.shared.menuItems(
                bundleIdentifier: bundleId,
                appName: appName,
                processIdentifier: targetApp.processIdentifier,
                query: trimmedPath.last ?? "",
                maxResults: 60
            )
            .first { normalizedMenuPath($0.path) == normalizedMenuPath(trimmedPath) }
        }

        guard let validation else {
            return "❌ \(appName) doesn't currently expose that menu path: \(trimmedPath.joined(separator: " > "))."
        }

        guard validation.isEnabled else {
            return "⚠️ \(appName) menu is currently disabled: \(trimmedPath.joined(separator: " > ")). Change the app state and try again."
        }

        guard await AppAdapterManager.shared.ensureMenuConsent(
            path: validation.path, targetBundleId: bundleId, appName: appName)
        else {
            return "❌ Cancelled: user did not approve destructive menu command."
        }

        let result = await MenuExecutionCoordinator.shared.executeVerifiedMenuAction(
            bundleIdentifier: bundleId,
            path: validation.path,
            cachedShortcutChar: validation.shortcutChar,
            cachedShortcutModifiers: validation.shortcutModifiers
        )
        return result.message
    }
}

@available(macOS 26.0, *)
struct ExecuteAppMenuIntentTool: Tool {
    let name = "execute_app_menu_intent"
    let description = "Map a natural-language app command to the best matching menu path in the current scoped app, then execute it through the unified AX action resolver. Use this for app UI requests like export, find, archive, format, sort, view, window, tab, or settings commands."

    private let bundleId: String
    private let appName: String
    private let processIdentifier: pid_t
    private let gate: OnDeviceTurnGate?

    init(bundleId: String, appName: String, processIdentifier: pid_t, gate: OnDeviceTurnGate? = nil) {
        self.bundleId = bundleId
        self.appName = appName
        self.processIdentifier = processIdentifier
        self.gate = gate
    }

    @Generable
    struct Arguments {
        @Guide(description: "The user's natural language intent, for example \"export as pdf\", \"open recent project\", \"show downloads\", or \"new reminder list\".")
        var intent: String

        init() {
            self.intent = ""
        }
    }

    func call(arguments: Arguments) async throws -> String {
        let intent = arguments.intent.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !intent.isEmpty else { return "❌ No app menu intent provided." }

        guard let targetApp = NSWorkspace.shared.runningApplications.first(where: {
            $0.bundleIdentifier == bundleId && !$0.isTerminated
        }) else {
            return "❌ \(appName) is not running."
        }

        let match = await MainActor.run {
            bestMenuMatch(
                intent: intent,
                bundleId: bundleId,
                appName: appName,
                processIdentifier: processIdentifier != 0 ? processIdentifier : targetApp.processIdentifier
            )
        }

        guard let match else {
            let suggestions = await MainActor.run {
                menuSuggestions(
                    intent: intent,
                    bundleId: bundleId,
                    appName: appName,
                    processIdentifier: targetApp.processIdentifier
                )
            }
            if suggestions.isEmpty {
                return "❌ I couldn't map \"\(intent)\" to an available \(appName) menu action."
            }
            return "❌ I couldn't confidently execute \"\(intent)\". Closest \(appName) menu actions:\n" + suggestions.joined(separator: "\n")
        }

        guard match.isEnabled else {
            return "⚠️ \(appName) menu is currently disabled: \(match.path.joined(separator: " > "))."
        }

        if let refusal = await gate?.writeRefusal(
            toolName: "run_menu_command", arguments: ["path": match.path])
        {
            return "❌ Did not run: \(refusal)"
        }

        if let held = await gate?.check(
            toolName: "run_menu_command",
            arguments: ["path": match.path.joined(separator: " > ")])
        {
            return "❌ Did not run: \(held)"
        }

        guard await AppAdapterManager.shared.ensureMenuConsent(
            path: match.path, targetBundleId: bundleId, appName: appName)
        else {
            return "❌ Cancelled: user did not approve destructive menu command."
        }

        let result = await MenuExecutionCoordinator.shared.executeVerifiedMenuAction(
            bundleIdentifier: bundleId,
            path: match.path,
            cachedShortcutChar: match.shortcutChar,
            cachedShortcutModifiers: match.shortcutModifiers
        )
        return result.message
    }
}

// MARK: - Mail Tools

@available(macOS 26.0, *)
struct SearchMailTool: Tool {
    var gate: OnDeviceTurnGate? = nil
    let name = "search_mail"
    let description = "Open Mail's native Mailbox Search UI and search for a query. Supports token kinds: generic, sender, subject, attachment, date."

    @Generable
    struct Arguments {
        @Guide(description: "The text to search for in Mail.")
        var query: String

        @Guide(description: "Optional token kind: generic, sender, subject, attachment, date.")
        var tokenKind: String

        init() {
            self.query = ""
            self.tokenKind = "generic"
        }
    }

    func call(arguments: Arguments) async throws -> String {
        gate?.noteRead(untrusted: true)
        let tokenKind = MailAutomationSearchTokenKind(rawValue: arguments.tokenKind.lowercased()) ?? .generic
        return await MailAutomation.openMailboxSearch(query: arguments.query, tokenKind: tokenKind)
    }
}

@available(macOS 26.0, *)
struct GetMailMailboxSnapshotTool: Tool {
    var gate: OnDeviceTurnGate? = nil
    let name = "get_mail_mailbox_snapshot"
    let description = "Read a recent snapshot of the currently selected mailbox in Mail. Supports sender, subject, unread, and today/yesterday filters."

    @Generable
    struct Arguments {
        @Guide(description: "Optional sender filter substring.")
        var senderContains: String

        @Guide(description: "Optional subject filter substring.")
        var subjectContains: String

        @Guide(description: "Whether to limit results to unread messages.")
        var unreadOnly: Bool

        @Guide(description: "Optional relative day filter: today, yesterday, or empty.")
        var relativeDay: String

        @Guide(description: "Maximum number of matching messages to return.")
        var limit: Int

        init() {
            self.senderContains = ""
            self.subjectContains = ""
            self.unreadOnly = false
            self.relativeDay = ""
            self.limit = 20
        }
    }

    func call(arguments: Arguments) async throws -> String {
        gate?.noteRead(untrusted: true)
        return await MainActor.run {
            MailAutomation.mailboxSnapshot(
                senderContains: arguments.senderContains,
                subjectContains: arguments.subjectContains,
                unreadOnly: arguments.unreadOnly,
                relativeDay: arguments.relativeDay,
                limit: arguments.limit
            )
        }
    }
}

@available(macOS 26.0, *)
struct ResolveMetadataTool: Tool {
    var gate: OnDeviceTurnGate? = nil
    let name = "resolve_metadata"
    let description = "Resolve a fuzzy person, organization, sender, or event reference into metadata from Contacts, Mail, or Calendar. Use this when the user mentions a name but not the exact email address, phone number, or event details."

    @Generable
    struct Arguments {
        @Guide(description: "The fuzzy reference to resolve, for example Uber, John, or design review.")
        var query: String

        @Guide(description: "Optional source domain: auto, contacts, mail, or calendar.")
        var domain: String

        @Guide(description: "Maximum number of matches to return.")
        var maxResults: Int

        init() {
            self.query = ""
            self.domain = "auto"
            self.maxResults = 5
        }
    }

    func call(arguments: Arguments) async throws -> String {
        gate?.noteRead(untrusted: true)
        return await MetadataResolver.resolveJSONString(
            query: arguments.query,
            domain: arguments.domain,
            maxResults: arguments.maxResults
        )
    }
}

// MARK: - Messages Tools

@available(macOS 26.0, *)
struct SearchMessagesTool: Tool {
    var gate: OnDeviceTurnGate? = nil
    let name = "search_messages"
    let description = "Search local Messages read-only without opening or controlling the Messages app."

    @Generable
    struct Arguments {
        @Guide(description: "The text, contact name, or keyword to search for in Messages.")
        var query: String

        init() { self.query = "" }
    }

    func call(arguments: Arguments) async throws -> String {
        gate?.noteRead(untrusted: true)
        guard let rows = MessagesChatDBReader.search(arguments.query) else {
            return "Messages could not be read. Grant Context-Dock Full Disk Access in System Settings > Privacy & Security > Full Disk Access. No UI was opened."
        }
        guard !rows.isEmpty else {
            return "No Messages matched \(arguments.query)."
        }
        return MessagesChatDBReader.formatted(rows)
    }
}

@available(macOS 26.0, *)
struct GetMessagesConversationSnapshotTool: Tool {
    var gate: OnDeviceTurnGate? = nil
    let name = "get_messages_conversations"
    let description = "List recent Messages conversations. Optionally filter by contact name or handle."

    @Generable
    struct Arguments {
        @Guide(description: "Optional contact name or phone/email filter substring.")
        var contactFilter: String

        @Guide(description: "Maximum number of conversations to return.")
        var limit: Int

        init() {
            self.contactFilter = ""
            self.limit = 15
        }
    }

    func call(arguments: Arguments) async throws -> String {
        gate?.noteRead(untrusted: true)
        let rows = MessagesChatDBReader.recent(
            limit: arguments.limit,
            contact: arguments.contactFilter
        )
        guard let rows else {
            return "Messages could not be read. Grant Context-Dock Full Disk Access in System Settings > Privacy & Security > Full Disk Access."
        }
        guard !rows.isEmpty else {
            let filter = arguments.contactFilter.trimmingCharacters(in: .whitespacesAndNewlines)
            return filter.isEmpty
                ? "No recent Messages conversations were found."
                : "No recent Messages conversation matched \(filter)."
        }

        let formatter = DateFormatter()
        formatter.dateFormat = "MMM d, HH:mm"
        return rows.map { row in
            let sender = row.fromMe ? "You" : (row.handle.isEmpty ? "Them" : row.handle)
            let body = row.text.isEmpty ? "[attachment]" : row.text
            return "\(formatter.string(from: row.date)) — \(sender): \(body)"
        }.joined(separator: "\n")
    }
}

@available(macOS 26.0, *)
struct ComposeMessageTool: Tool {
    var gate: OnDeviceTurnGate? = nil
    let name = "compose_message"
    let description = "Open a Messages compose window for a recipient. Does NOT send automatically — the user reviews and sends."

    @Generable
    struct Arguments {
        @Guide(description: "Recipient phone number, email address, or contact name.")
        var recipient: String

        @Guide(description: "Optional draft message body to pre-fill.")
        var body: String

        init() {
            self.recipient = ""
            self.body = ""
        }
    }

    func call(arguments: Arguments) async throws -> String {
        if let refusal = await MainActor.run(body: {
            gate?.writeRefusal(
                toolName: "compose_message", arguments: ["recipient": arguments.recipient])
        }) {
            return "❌ No message was started: \(refusal)"
        }
        if let held = await gate?.check(
            toolName: "compose_message", arguments: ["recipient": arguments.recipient])
        {
            return "❌ No message was started: \(held)"
        }
        if await MainActor.run(body: { AICapabilityApprovalCenter.refusesEveryApprovalUnattended }) {
            await MainActor.run {
                AICapabilityApprovalCenter.recordUnattendedRefusal("ondevice:compose_message")
            }
            return "❌ No message was started: Unattended runs cannot approve changes."
        }
        return await MessagesAutomation.composeMessage(
            to: arguments.recipient, body: arguments.body)
    }
}

// MARK: - CLIAdapterTool

/// Wraps a CLI tool adapter action as a parameterized Tool.
/// Unlike AdapterActionTool (which has no parameters), this lets the model
/// supply subcommands and flags so it can actually query the CLI and get output.
@available(macOS 26.0, *)
struct CLIAdapterTool: Tool {
    let name: String
    let description: String
    private let cliCommand: String
    /// Absolute path the scan recorded for this binary, when known. Preferred over a PATH
    /// search so the argv run invokes the exact executable the owner reviewed.
    private let installedPath: String?
    /// Marked "needs a terminal": a full-screen TUI that must run in a PTY, not through pipes.
    private let isInteractive: Bool
    /// The commands this tool was learned to have — the manifest from its `--help` scan.
    /// A destructive verb hiding under a noun (`messages delete`) only shows up there.
    private let learnedPaths: [String]
    private let recorder: OnDeviceToolRunRecorder?
    private let gate: OnDeviceTurnGate?

    /// Not `fileprivate`: the gate this tool enforces is only verifiable by driving the
    /// tool itself, and a test that cannot build it can only test the classifier beside it.
    init(
        action: AdapterAction, recorder: OnDeviceToolRunRecorder? = nil,
        gate: OnDeviceTurnGate? = nil
    ) {
        let raw = (action.cliToolCommand ?? action.name)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedCmd = raw.isEmpty ? action.name : raw
        self.cliCommand = resolvedCmd
        self.recorder = recorder
        self.gate = gate
        let safeName = resolvedCmd
            .replacingOccurrences(of: "-", with: "_")
            .replacingOccurrences(of: " ", with: "_")
            .replacingOccurrences(of: ".", with: "_")
        self.name = "run_\(safeName)"
        let base = action.description.isEmpty ? action.name : action.description
        var desc = "Run `\(resolvedCmd)` CLI tool. \(base). Pass any subcommands, flags, or arguments."
        let pkg = TerminalPackageManager.shared.packages.first(where: {
            $0.command.caseInsensitiveCompare(resolvedCmd) == .orderedSame
        })
        self.installedPath = pkg?.installedPath
        self.isInteractive = pkg?.isInteractive ?? false
        self.learnedPaths = pkg?.subcommands ?? []
        if let help = pkg?.helpTextForPrompt {
            desc += "\n\nUsage reference:\n\(String(help.prefix(600)))"
        }
        self.description = desc
    }

    @Generable
    struct Arguments {
        @Guide(description: "Subcommand and flags to pass, e.g. 'status', 'list --json', 'up --exit-node=xxx'. Leave empty to run the bare command.")
        var args: String

        init() { self.args = "" }
    }

    func call(arguments: Arguments) async throws -> String {
        let args = arguments.args.trimmingCharacters(in: .whitespacesAndNewlines)
        let fullCommand = args.isEmpty ? cliCommand : "\(cliCommand) \(args)"

        // Argv, never a shell string (§4.2). `args` is model-supplied and steerable by
        // untrusted mail/message content, so tokenize the whole invocation and REFUSE any
        // unquoted shell syntax: an approved `archive` carrying `; curl …|sh` is stopped
        // here, before anything runs. The tokens run as a resolved process with no shell.
        let tokens: [String]
        switch ArgvCommandGate.tokenizeRejectingShellSyntax(fullCommand) {
        case .rejected(let reason):
            return "❌ \(cliCommand) did not run: \(reason)."
        case .tokens(let parsed):
            tokens = parsed
        }
        guard let binaryName = tokens.first else {
            return "❌ \(cliCommand) did not run: nothing to run."
        }
        let argv = Array(tokens.dropFirst())

        // A subcommand that writes or sends always asks the owner first (§6.1; AGENTS.md:
        // "writes/outbound ALWAYS ask"). A read runs without a card. A bare invocation
        // (no subcommand) only prints usage, so it is not gated here.
        //
        // The whole command path is classified, not just its first token, and the tool's
        // own learned manifest is consulted first: `mail-app-cli messages delete 42`
        // names a noun first and a destructive verb second, and reading the noun alone
        // would let the delete run unasked.
        let verbClass = CLIVerbClassifier.classify(
            args, learnedPaths: learnedPaths, binary: cliCommand)
        if !args.isEmpty, verbClass.requiresApproval {
            if let refusal = await MainActor.run(body: {
                gate?.writeRefusal(toolName: "run_command", arguments: ["command": fullCommand])
            }) {
                return "❌ \(cliCommand) did not run: \(refusal)"
            }
            guard await askRunApproval(fullCommand: fullCommand, verbClass: verbClass) else {
                let kind = verbClass == .outbound ? "send" : "write"
                return "❌ \(cliCommand) did not run: the \(kind) was not approved."
            }
        }

        // The lethal-trifecta gate still applies on top: an outbound call in a turn that holds
        // both private data and untrusted content is held even if the write card was approved.
        if let held = await gate?.check(toolName: "run_command", arguments: ["command": fullCommand]) {
            return "❌ \(cliCommand) did not run: \(held)"
        }

        // A full-screen interactive tool produces escape sequences, not capturable output, and
        // hangs when run through pipes — it needs a real PTY, so route it through the terminal
        // path. Still injection-safe: the tokenizer above already refused any unquoted shell
        // syntax in the model-supplied args, so nothing reaches the shell that it did not vet.
        if isInteractive {
            let (ok, out, _) = await TerminalCommandExecutor.shared.run(
                fullCommand, purpose: "\(cliCommand) CLI")
            let text = out.trimmingCharacters(in: .whitespacesAndNewlines)
            await MainActor.run { recorder?.record(command: fullCommand, output: text, success: ok) }
            return ok ? (text.isEmpty ? "✅ \(cliCommand) completed with no output." : text)
                      : "❌ \(cliCommand) failed: \(text)"
        }

        guard let executable = Self.resolveExecutable(named: binaryName, installedPath: installedPath) else {
            return "❌ \(cliCommand) did not run: no executable named \(binaryName) was found."
        }
        // The binary's own directory plus the trusted install dirs, so a script CLI's shebang
        // interpreter (`#!/usr/bin/env node`) resolves without consulting $PATH or dotfiles.
        let pathDirs = [executable.deletingLastPathComponent().path]
            + TerminalPackageManager.userBinDirectories()
        let (output, exitCode) = await TerminalAIBridge.runArgv(
            executable: executable, arguments: argv, extraPathDirectories: pathDirs)
        let success = exitCode == 0
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        await MainActor.run {
            recorder?.record(command: fullCommand, output: trimmed, success: success)
        }
        return success ? (trimmed.isEmpty ? "✅ \(cliCommand) completed with no output." : trimmed)
                       : "❌ \(cliCommand) failed: \(trimmed)"
    }

    /// Resolve a binary name to an absolute executable, with no shell and without consulting
    /// `$PATH` (attacker-influenceable via dotfiles). Prefer the exact path the scan recorded
    /// for this tool; otherwise search the fixed dirs a user CLI installs into — the same
    /// list discovery and the `--help` scan use, including `~/go/bin`, where `go install`
    /// (mail-app-cli's documented install) puts it.
    private static func resolveExecutable(named name: String, installedPath: String?) -> URL? {
        let fm = FileManager.default
        if let path = installedPath, !path.isEmpty,
           URL(fileURLWithPath: path).lastPathComponent == name,
           fm.isExecutableFile(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        // Same user-install dirs the scanner uses (single source of truth), plus the system
        // dirs — never $PATH, which dotfiles can steer.
        let dirs = TerminalPackageManager.userBinDirectories()
            + ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        for dir in dirs {
            let candidate = dir + "/" + name
            if fm.isExecutableFile(atPath: candidate) {
                return URL(fileURLWithPath: candidate)
            }
        }
        return nil
    }

    /// Ask the owner before a learned CLI write or send. Same shared inbox, expiry and
    /// unattended refusal as every other capability — a plugin cannot skip it.
    @MainActor
    private func askRunApproval(fullCommand: String, verbClass: CLIVerbClass) async -> Bool {
        let explanation = verbClass == .outbound
            ? "This \(cliCommand) command sends something to someone. DoraX never sends on its own."
            : "This \(cliCommand) command changes your data."
        return await AICapabilityApprovalCenter.shared.requestApproval(
            plan: AIActionPlan(
                capability: "cli.\(cliCommand)",
                input: ["command": fullCommand],
                explanation: explanation),
            capability: AICapability(
                id: "cli.\(cliCommand)",
                title: "Run \(fullCommand)",
                appBundleID: nil,
                inputSchema: .init(fields: []),
                riskLevel: verbClass == .outbound ? .high : .medium,
                runsWithoutAdapter: true,
                executor: { _ in
                    throw AICapabilityError.blocked(
                        "CLI tools run through TerminalCommandExecutor, not the registry.")
                }),
            context: .none)
    }
}

// MARK: - OCRTool

/// Extracts text from an image file using Vision OCR.
@available(macOS 26.0, *)
struct OCRTool: Tool {
    var gate: OnDeviceTurnGate? = nil
    let name = "read_text_from_image"
    let description = "Extract all text from an image file using on-device OCR. Use when the user shares a screenshot, photo, or document image and wants the text read out."

    @Generable
    struct Arguments {
        @Guide(description: "Absolute file path to the image (PNG, JPEG, HEIC, TIFF, etc.).")
        var imagePath: String

        init() { self.imagePath = "" }
    }

    func call(arguments: Arguments) async throws -> String {
        let path = arguments.imagePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty else { return "❌ No image path provided." }
        let url = URL(fileURLWithPath: path)
        guard let nsImage = NSImage(contentsOf: url),
              let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil)
        else { return "❌ Could not load image at \(path)" }

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try handler.perform([request])

        let lines = (request.results ?? [])
            .compactMap { $0.topCandidates(1).first?.string }
        gate?.noteRead(untrusted: true)
        return lines.isEmpty ? "No text found in the image." : lines.joined(separator: "\n")
    }
}

// Note: BarcodeReaderTool is provided as a built-in by FoundationModels (Apple Intelligence).
// No custom implementation needed — use BarcodeReaderTool() directly in LanguageModelSession tools.

// MARK: - ScreenCaptureTool

/// Captures the current screen and returns OCR-extracted text from it.
@available(macOS 26.0, *)
struct ScreenCaptureTool: Tool {
    var gate: OnDeviceTurnGate? = nil
    let name = "capture_screen_text"
    let description = "Take a screenshot of the current screen and extract all visible text using OCR. Use when the user asks what is on screen, to read a UI element, or to analyze visible content."

    @Generable
    struct Arguments {
        init() {}
    }

    func call(arguments: Arguments) async throws -> String {
        let shareableContent = try await SCShareableContent.current
        guard let display = shareableContent.displays.first else {
            return "❌ No display available for screen capture."
        }
        let filter = SCContentFilter(display: display, excludingApplications: [], exceptingWindows: [])
        let config = SCStreamConfiguration()
        config.width = display.width
        config.height = display.height
        let cgImage = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try handler.perform([request])

        let lines = (request.results ?? [])
            .compactMap { $0.topCandidates(1).first?.string }
        gate?.noteRead(untrusted: true)
        guard !lines.isEmpty else { return "No text visible on screen." }
        return "Screen text:\n" + lines.joined(separator: "\n")
    }
}

// MARK: - OnDeviceToolSession

/// Builds a LanguageModelSession with all available tools for the current context,
/// runs a multi-turn tool loop, and returns the final assistant response.
@available(macOS 26.0, *)
@MainActor
final class OnDeviceToolSession {

    static let shared = OnDeviceToolSession()
    private init() {}

    // Returns CLI tool summary lines to append to the system prompt so the model
    // knows which CLIs are available and can call run_<tool> with the right subcommands.
    private func cliInstructions(for bundleId: String) -> String {
        let cliActions = AppAdapterManager.shared.actions(for: bundleId)
            .filter { $0.type == .cliTool }
        guard !cliActions.isEmpty else { return "" }
        var lines = "\n\n## CLI TOOLS IN SCOPE\n"
        lines += "The following CLI tools are attached. Call run_<toolname> with subcommands and flags.\n"
        lines += "ALWAYS execute the tool and return the real output — never guess or fabricate results.\n"
        for action in cliActions {
            let cmd = (action.cliToolCommand ?? action.name)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let desc = action.description.isEmpty ? action.name : action.description
            lines += "- **\(cmd)**: \(desc)\n"
        }
        return lines
    }

    private func appMenuInstructions(for bundleId: String, axContext: AXContext) -> String {
        guard !bundleId.hasPrefix("cli://") else { return "" }
        let appName = axContext.appName.isEmpty
            ? (NSWorkspace.shared.runningApplications.first(where: {
                $0.bundleIdentifier == bundleId && !$0.isTerminated
            })?.localizedName ?? bundleId)
            : axContext.appName

        let items = AppMenuCapabilityCache.shared.menuItems(
            bundleIdentifier: bundleId,
            appName: appName,
            processIdentifier: axContext.pid,
            query: "",
            maxResults: 36
        )

        let menuLines = items.prefix(24).map { item in
            let shortcut = item.shortcutDisplay.map { " [\($0)]" } ?? ""
            let disabled = item.isEnabled ? "" : " (disabled)"
            return "- \(item.path.joined(separator: " > "))\(shortcut)\(disabled)"
        }.joined(separator: "\n")

        var prompt = """


        ## APP MENU ACTION RULES
        The user is scoped to \(appName). For app UI commands, map the natural-language request to this app's known menu catalog and execute a tool. Do not invent AppleScript or describe clicks.
        - Prefer execute_app_menu_intent(intent:) for natural-language app menu requests.
        - Use list_app_menu_actions(query:) when you need to inspect available paths.
        - Use execute_app_menu_path(path:) only with an exact path from the menu catalog.
        - If the best matching menu is disabled, say what state/selection is needed instead of trying random alternatives.
        - After executing, summarize the exact menu path used in one short sentence.
        """

        if !menuLines.isEmpty {
            prompt += "\n\nKnown \(appName) menu actions:\n\(menuLines)"
        }
        return prompt
    }

    /// Returns the CLI command name for cli:// adapter bundle IDs (e.g. "yt-dlp").
    private func cliAdapterCommand(for bundleId: String) -> String? {
        guard bundleId.hasPrefix("cli://") else { return nil }
        let cmd = String(bundleId.dropFirst("cli://".count))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cmd.isEmpty ? nil : cmd
    }

    private func tools(
        for bundleId: String,
        axContext: AXContext,
        recorder: OnDeviceToolRunRecorder? = nil,
        gate: OnDeviceTurnGate
    ) -> [any Tool] {
        let turnState = AgentToolRegistry.shared.turnState(for: gate.turn)
        let blocksWrites = (turnState?.effect == .read) || (turnState?.surfaceReadsOnly ?? false)

        // For cli:// adapter scopes, only expose shell tool — no app menu / AX tools needed.
        if let cliCmd = cliAdapterCommand(for: bundleId) {
            if blocksWrites { return [] }
            return [
                ShellCommandTool(
                    axContext: axContext, recorder: recorder, allowedExecutable: cliCmd,
                    gate: gate).recorded(in: recorder),
                SpawnWorkerTool(allowedExecutable: cliCmd, gate: gate).recorded(in: recorder),
            ]
        }

        let resolvedAppName =
            axContext.appName.isEmpty
            ? (NSWorkspace.shared.runningApplications.first(where: {
                $0.bundleIdentifier == bundleId && !$0.isTerminated
            })?.localizedName ?? bundleId)
            : axContext.appName
        let resolvedPID: pid_t =
            axContext.bundleId == bundleId && axContext.pid != 0
            ? axContext.pid
            : (NSWorkspace.shared.runningApplications.first(where: {
                $0.bundleIdentifier == bundleId && !$0.isTerminated
            })?.processIdentifier ?? 0)

        var baseTools: [any Tool] = [
            ListAppMenuActionsTool(
                bundleId: bundleId,
                appName: resolvedAppName,
                processIdentifier: resolvedPID
            ).recorded(in: recorder),
            ResolveMetadataTool(gate: gate).recorded(in: recorder),
            // Vision tools
            OCRTool(gate: gate).recorded(in: recorder),
            ScreenCaptureTool(gate: gate).recorded(in: recorder),
            // EventKit — read tools
            GetCalendarEventsTool(gate: gate).recorded(in: recorder),
            GetRemindersTool(gate: gate).recorded(in: recorder),
            SearchContactsTool(gate: gate).recorded(in: recorder),
            SearchPhotosTool(gate: gate).recorded(in: recorder),
            SearchNotesTool(gate: gate).recorded(in: recorder),
        ]
        if !blocksWrites {
            let writeTools: [any Tool] = [
                ExecuteAppMenuIntentTool(
                    bundleId: bundleId,
                    appName: resolvedAppName,
                    processIdentifier: resolvedPID,
                    gate: gate
                ).recorded(in: recorder),
                ExecuteAppMenuPathTool(
                    bundleId: bundleId,
                    appName: resolvedAppName,
                    gate: gate
                ).recorded(in: recorder),
                ShellCommandTool(axContext: axContext, recorder: recorder, gate: gate).recorded(in: recorder),
                SpawnWorkerTool(gate: gate).recorded(in: recorder),
                StartNotchTimerTool().recorded(in: recorder),
                SendKeysTool(gate: gate).recorded(in: recorder),
                AddCalendarEventTool(gate: gate).recorded(in: recorder),
                AddReminderTool(gate: gate).recorded(in: recorder),
                CreateNoteTool(gate: gate).recorded(in: recorder),
            ]
            baseTools.append(contentsOf: writeTools)
        }

        if bundleId == "com.apple.mail" {
            baseTools.append(SearchMailTool(gate: gate).recorded(in: recorder))
            baseTools.append(GetMailMailboxSnapshotTool(gate: gate).recorded(in: recorder))
        }

        if bundleId == "com.apple.MobileSMS" {
            baseTools.append(SearchMessagesTool(gate: gate).recorded(in: recorder))
            baseTools.append(GetMessagesConversationSnapshotTool(gate: gate).recorded(in: recorder))
            if !blocksWrites {
                baseTools.append(ComposeMessageTool(gate: gate).recorded(in: recorder))
            }
        }

        let adapterActions = blocksWrites ? [] : AppAdapterManager.shared.actions(for: bundleId)
        var adapterTools: [any Tool] = adapterActions.map { action in
            // CLI tool actions get a parameterized tool so the model can pass subcommands/flags.
            // All other action types use the self-contained AdapterActionTool.
            if action.type == .cliTool {
                return CLIAdapterTool(action: action, recorder: recorder, gate: gate).recorded(in: recorder) as any Tool
            }
            return AdapterActionTool(
                action: action, bundleId: bundleId, axContext: axContext, gate: gate
            ).recorded(in: recorder) as any Tool
        }
        adapterTools.append(ListAdaptersTool(bundleId: bundleId).recorded(in: recorder))

        return baseTools + adapterTools
    }

    /// Builds a focused system prompt for cli:// adapter scopes.
    private func cliScopeSystemPrompt(command: String) -> String {
        let pkg = TerminalPackageManager.shared.packages
            .first(where: { $0.command.caseInsensitiveCompare(command) == .orderedSame })
        var prompt = """
            You are a CLI assistant for '\(command)'. \
            Only answer questions about '\(command)' and generate '\(command)' commands. \
            Always use run_shell_command to run '\(command)' commands and return the real output — \
            never guess or fabricate results. Never substitute an alias or a different executable. \
            If no help reference is included below, first run '\(command) --help'; this is the only safe \
            discovery command. Do not claim a subcommand or option exists until help output confirms it. \
            If the included help does not support a request, say so plainly; do not invent a command. \
            Do not merely print a command in prose when it can be run: call run_shell_command so \
            Context Dock can request approval and show the real result.
            """
        if let helpSnippet = pkg?.helpTextForPrompt {
            prompt += "\n\n## \(command) --help\n\(helpSnippet)"
        } else if let subs = pkg?.subcommands, !subs.isEmpty {
            prompt += "\n\nAvailable subcommands: \(subs.joined(separator: ", "))"
        }
        return prompt
    }

    /// Extract text from images using Vision OCR (fallback for pre-27.0 runtimes and dense text supplement).
    func ocrExtractedText(from imageURLs: [URL]) -> String {
        let ocrLines: [String] = imageURLs.compactMap { url -> CGImage? in
            NSImage(contentsOf: url)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        }.flatMap { cgImage -> [String] in
            let req = VNRecognizeTextRequest()
            req.recognitionLevel = .accurate
            req.usesLanguageCorrection = true
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            try? handler.perform([req])
            return (req.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        }
        guard !ocrLines.isEmpty else { return "" }
        return OnDeviceImagePrompt.boundedOCRText("Image content:\n\(ocrLines.joined(separator: "\n"))")
    }

    /// Run a query through on-device AI.
    /// Structured extraction queries (links, action items, data) bypass the tool loop
    /// and use @Generable typed output for reliable structured results.
    /// All other queries use the tool-based session with adapter actions + shell access.
    func respond(
        to message: String,
        imageURLs: [URL] = [],
        systemPrompt: String,
        bundleId: String,
        axContext: AXContext
    ) async throws -> String {
        let model = SystemLanguageModel.default
        guard case .available = model.availability else {
            throw OnDeviceError.notAvailable("requires Apple Silicon and macOS 26.0 or later.")
        }

        // For cli:// scopes, replace system prompt with a focused CLI prompt
        let fullPrompt: String
        if let cliCmd = cliAdapterCommand(for: bundleId) {
            fullPrompt = cliScopeSystemPrompt(command: cliCmd)
        } else {
            fullPrompt = systemPrompt
                + appMenuInstructions(for: bundleId, axContext: axContext)
                + cliInstructions(for: bundleId)
        }

        // Regular tool-based response: adapter actions + shell + discovery
        let recorder = OnDeviceToolRunRecorder()
        // E1c: one registry turn, so the outbound tools ask the gate with what this turn read.
        let gate = OnDeviceTurnGate.begin(
            message: message, systemPrompt: fullPrompt, bundleId: bundleId)
        defer { gate.end() }
        let session = LanguageModelSession(
            tools: tools(for: bundleId, axContext: axContext, recorder: recorder, gate: gate),
            instructions: fullPrompt
        )

        let response: LanguageModelSession.Response<String>
        do {
            if !imageURLs.isEmpty {
                let ocrText = ocrExtractedText(from: imageURLs)
                let finalMessage = ocrText.isEmpty ? message : "\(ocrText)\n\n\(message)"
                let imagePrompts = OnDeviceImagePrompt.prompts(from: imageURLs)
                if !imagePrompts.isEmpty {
                    response = try await session.respond {
                        imagePrompts
                        finalMessage
                    }
                } else {
                    response = try await session.respond(to: finalMessage)
                }
            } else {
                response = try await session.respond(to: message)
            }
        } catch is CancellationError {
            let partial = recorder.allReceipts()
            if !partial.isEmpty {
                TaskRunStore.current.recordStandaloneRun(
                    request: message,
                    provider: AIProvider.onDevice.rawValue,
                    receipts: partial,
                    status: .interrupted)
            }
            throw CancellationError()
        } catch {
            let partial = recorder.allReceipts()
            if !partial.isEmpty {
                TaskRunStore.current.recordStandaloneRun(
                    request: message,
                    provider: AIProvider.onDevice.rawValue,
                    receipts: partial,
                    status: .failed,
                    failure: error.localizedDescription)
            }
            throw error
        }
        let content = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
        let recordedReceipts = recorder.allReceipts()
        if !recordedReceipts.isEmpty {
            TaskRunStore.current.recordStandaloneRun(
                request: message,
                provider: AIProvider.onDevice.rawValue,
                receipts: recordedReceipts)
        }

        // If the model ran tools silently without producing text, ask it to summarize the result.
        if content.isEmpty {
            let summary = try? await session.respond(
                to: "Summarize what you just did and the result in one to two sentences."
            )
            let summaryText = summary?.content.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return summaryText.isEmpty ? (recorder.fallbackResponse() ?? "Done.") : summaryText
        }
        return content
    }

    /// Streaming version — delivers partial tokens via onPartial callback.
    /// Structured extraction queries run non-streaming (result delivered via onComplete at once).
    /// `imageURLs`: optional image attachments — OCR text is prepended to the prompt for on-device multimodal context.
    func stream(
        to message: String,
        imageURLs: [URL] = [],
        systemPrompt: String,
        bundleId: String,
        axContext: AXContext,
        onPartial: @escaping @Sendable (String) -> Void,
        onComplete: @escaping @Sendable (String) -> Void,
        onError: @escaping @Sendable (String) -> Void
    ) {
        Task {
            let recorder = OnDeviceToolRunRecorder()
            do {
                let model = SystemLanguageModel.default
                guard case .available = model.availability else {
                    onError(OnDeviceError.notAvailable("requires Apple Silicon and macOS 26.0 or later.").localizedDescription)
                    return
                }

                // For cli:// scopes, replace system prompt with a focused CLI prompt
                let fullPrompt: String
                if let cliCmd = self.cliAdapterCommand(for: bundleId) {
                    fullPrompt = self.cliScopeSystemPrompt(command: cliCmd)
                } else {
                    fullPrompt = self.systemPrompt(
                        systemPrompt,
                        appendingMenuAndCLIFor: bundleId,
                        axContext: axContext
                    )
                }

                // This is an app-scoped tool session, so always attach that app's tools.
                // Natural requests such as "draft a reply" or "what did they say?" do not
                // necessarily contain command verbs, but still require live app/MCP data.
                // E1c: one registry turn, so the outbound tools ask the gate with what this
                // turn read.
                let gate = OnDeviceTurnGate.begin(
                    message: message, systemPrompt: fullPrompt, bundleId: bundleId)
                defer { gate.end() }
                let session = LanguageModelSession(
                    tools: self.tools(
                        for: bundleId, axContext: axContext, recorder: recorder, gate: gate),
                    instructions: fullPrompt
                )

                // Images: runtime-safe native image prompt + bounded OCR text on macOS 27.0+,
                // OCR-only fallback otherwise.
                let responseStream: LanguageModelSession.ResponseStream<String>
                if !imageURLs.isEmpty {
                    let ocrText = self.ocrExtractedText(from: imageURLs)
                    let finalMessage = ocrText.isEmpty ? message : "\(ocrText)\n\n\(message)"
                    let imagePrompts = OnDeviceImagePrompt.prompts(from: imageURLs)
                    if !imagePrompts.isEmpty {
                        responseStream = session.streamResponse(generating: String.self) {
                            imagePrompts
                            finalMessage
                        }
                    } else {
                        responseStream = session.streamResponse(to: finalMessage, generating: String.self)
                    }
                } else {
                    responseStream = session.streamResponse(to: message, generating: String.self)
                }

                var lastLength = 0
                var finalContent = ""
                for try await snapshot in responseStream {
                    let full = snapshot.content
                    let delta = String(full.dropFirst(lastLength))
                    lastLength = full.count
                    finalContent = full
                    if !delta.isEmpty { onPartial(delta) }
                }

                // Foundation Models can finish a tool turn with zero generated text.
                // Preserve the command transcript so scoped CLI users receive the actual
                // result instead of a blank bubble or a generic success message.
                let recordedReceipts = recorder.allReceipts()
                if !recordedReceipts.isEmpty {
                    TaskRunStore.current.recordStandaloneRun(
                        request: message,
                        provider: AIProvider.onDevice.rawValue,
                        receipts: recordedReceipts)
                }
                if finalContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    onComplete(recorder.fallbackResponse() ?? "Done — the requested app tool completed successfully.")
                } else {
                    onComplete(finalContent)
                }
            } catch is CancellationError {
                let partial = recorder.allReceipts()
                if !partial.isEmpty {
                    TaskRunStore.current.recordStandaloneRun(
                        request: message,
                        provider: AIProvider.onDevice.rawValue,
                        receipts: partial,
                        status: .interrupted)
                }
            } catch {
                let partial = recorder.allReceipts()
                if !partial.isEmpty {
                    TaskRunStore.current.recordStandaloneRun(
                        request: message,
                        provider: AIProvider.onDevice.rawValue,
                        receipts: partial,
                        status: .failed,
                        failure: error.localizedDescription)
                }
                let typedErr: OnDeviceError = OnDeviceError.generationFailed(error.localizedDescription)
                onError(typedErr.localizedDescription)
            }
        }
    }

    private func systemPrompt(
        _ base: String,
        appendingMenuAndCLIFor bundleId: String,
        axContext: AXContext
    ) -> String {
        base
            + "\n\nFor timer, alarm, countdown, or stopwatch requests, always use start_notch_timer — never use run_shell_command with sleep or nohup for timers.\n"
            + appMenuInstructions(for: bundleId, axContext: axContext)
            + cliInstructions(for: bundleId)
    }
}

#endif // canImport(FoundationModels)
