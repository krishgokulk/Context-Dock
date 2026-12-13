// ClaudeCodeCLIService.swift
// Context-Dock
//
// The Claude subscription, without a proxy in the middle.
//
// A bridge works by replaying a subscription's token against the API endpoints — which is
// outside Anthropic's and OpenAI's consumer terms, and puts the user's account at risk, not
// ours. It also has to be installed, running, and pointed at a model it happens to serve;
// three things that can each be wrong, and two of which were.
//
// The Claude Code CLI is the sanctioned path: `claude` is included in Pro and Max, it holds
// its own login, and `-p` runs it headless with JSON out. DoraX shells out to the binary the
// user already has. No endpoint, no API key, no port, nothing to keep running.
//
// The CLI is itself an agent with file and shell tools, and how much of that DoraX hands it is
// a setting rather than a constant — see ClaudeCodeToolAccess.
//
// Worth stating plainly, because it is the one place DoraX gives up its own guarantees: every
// gate this app has — the approval sheet, AppMenuConsentStore, CapabilityScopeGuard, declared
// risk levels, receipts, CommandOutcomeVerifier — governs DoraX's *own* capability route. A
// CLI subprocess holding its own tools answers to none of them, and DoraX cannot write a
// receipt for work it did not run. Above `.answerOnly`, the CLI's own permission model is the
// only thing between the model and the disk, which is why the working directory is pinned and
// the level is visible in Settings rather than assumed.

import Foundation
import OSLog

@MainActor
enum ClaudeCodeCLIService {

    private static let log = Logger(
        subsystem: "com.krishgokul.ContextDock", category: "ClaudeCLI")

    enum Failure: LocalizedError {
        case notInstalled
        case notAuthenticated
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .notInstalled:
                return "Claude Code isn't installed. Install it, then run `claude` once to "
                    + "sign in with your Claude subscription."
            case .notAuthenticated:
                return "Claude Code is installed but not signed in — your subscription "
                    + "session may have expired. Run `claude` in a terminal and sign in again."
            case .failed(let detail):
                return detail.isEmpty ? "Claude Code returned no answer." : detail
            }
        }
    }

    /// An auth or expired-session failure, told apart from an ordinary turn failure (a
    /// permission prompt, a tool error) so the user gets the one action that fixes it —
    /// signing in again — rather than the CLI's raw words. The `claude` CLI reports an expired
    /// subscription as a structured `is_error` result ("Failed to authenticate: OAuth session
    /// expired and could not be refreshed"), which the streaming and one-shot JSON paths would
    /// otherwise surface verbatim (diagnostic 2026-10-28, claudeCode turn, scope codex).
    nonisolated static func isAuthFailure(_ message: String) -> Bool {
        let text = message.lowercased()
        return ["not logged in", "log in", "login", "authenticate", "authentication",
                "oauth", "unauthorized", "session expired", "session has expired",
                "could not be refreshed"].contains { text.contains($0) }
    }

    /// Where the CLI is, if it is anywhere.
    ///
    /// `which` is not enough: DoraX runs without the user's interactive shell, so a binary
    /// in ~/.local/bin — where the native installer puts it — is invisible unless we look
    /// there ourselves. Same lesson the CLI scopes taught.
    static func binaryPath() -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = [
            "\(home)/.local/bin/claude",
            "/opt/homebrew/bin/claude",
            "/usr/local/bin/claude",
            "\(home)/.claude/local/claude",
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static var isInstalled: Bool { binaryPath() != nil }

    /// How much of the CLI's own agent DoraX turns on.
    ///
    /// The names are the CLI's built-in tools, passed to `--tools`. `--permission-mode
    /// acceptEdits` is required alongside them: `-p` is non-interactive, so a tool that stops
    /// to ask for permission has nobody to ask and the turn stalls.
    enum ToolAccess: String, CaseIterable, Sendable {
        /// The model answers and nothing else. DoraX supplies the context and runs the actions.
        case answerOnly
        /// Reading and research: it can open files, search a project and fetch pages, but
        /// changes nothing. The useful half, with no way to damage anything.
        case research
        /// Everything, including editing files and running shell commands, inside the working
        /// directory below. DoraX's approval sheet does not apply to any of it.
        case full

        var toolList: String {
            switch self {
            case .answerOnly: return ""
            case .research: return "Read,Glob,Grep,WebFetch,WebSearch"
            case .full: return "Read,Glob,Grep,WebFetch,WebSearch,Edit,Write,Bash"
            }
        }

        var runsTools: Bool { self != .answerOnly }

        /// The CLI's own tools that reach past this Mac: the network and a shell. They run
        /// under the CLI's permissions, so DoraX's outbound gate never sees them.
        static let outboundTools: Set<String> = ["WebFetch", "WebSearch", "Bash"]

        /// The tools for one turn. A chat that can hold private data keeps the CLI's readers and
        /// editors but not its network or shell (E1c): those go through DoraX's MCP tools
        /// instead, where the gate runs with the turn's taint and asks before anything leaves.
        func toolList(holdsPrivateData: Bool) -> String {
            guard holdsPrivateData else { return toolList }
            return toolList.split(separator: ",").map(String.init)
                .filter { !Self.outboundTools.contains($0) }
                .joined(separator: ",")
        }

        var title: String {
            switch self {
            case .answerOnly: return "Answer only"
            case .research: return "Read and research"
            case .full: return "Full — edit files and run commands"
            }
        }

        var detail: String {
            switch self {
            case .answerOnly:
                return "Claude answers questions. DoraX supplies the context and performs every "
                    + "action itself, through its own approval prompts."
            case .research:
                return "Claude can read files, search the project and fetch web pages in the "
                    + "folder below. It cannot change anything."
            case .full:
                return "Claude can edit files and run shell commands in the folder below, using "
                    + "its own permission model. DoraX's approval prompts do not apply to it."
            }
        }
    }

    /// One line of `--output-format stream-json`, reduced to what DoraX shows.
    ///
    /// The CLI emits NDJSON: `system` lines for its own lifecycle and the user's hooks,
    /// `stream_event` lines mirroring the model's content blocks, `assistant`/`user` lines for
    /// completed messages and tool results, and one `result` line at the end. Most of it is
    /// noise for a progress list; the parts worth showing are the moment a tool starts and the
    /// moment its result comes back.
    enum StreamLine: Equatable {
        /// A step to show while the turn runs.
        case progress(String)
        /// The finished answer.
        case result(String)
        /// The turn failed, with whatever the CLI said about it.
        case failure(String)
        /// Everything else: hooks, deltas, rate-limit notices, its own status chatter.
        case ignored
    }

    /// The CLI's tool names in DoraX's vocabulary. `ScopedToolStep` does this for DoraX's own
    /// tools; these are Claude Code's, and they are a different set with different names.
    nonisolated static func label(forCLITool tool: String) -> String {
        switch tool {
        case "Read": return "Reading a file…"
        case "Write": return "Writing a file…"
        case "Edit": return "Editing a file…"
        case "Bash": return "Running a command…"
        case "Grep": return "Searching the project…"
        case "Glob": return "Looking for files…"
        case "WebFetch": return "Fetching a page…"
        case "WebSearch": return "Searching the web…"
        case "Task": return "Starting a sub-task…"
        case "TodoWrite": return "Planning the steps…"
        case "mcp__\(DoraXMCPServer.serverName)__dorax_screenshot": return "Taking a screenshot…"
        case "mcp__\(DoraXMCPServer.serverName)__dorax_run_capability": return "Running an app capability…"
        case "mcp__\(DoraXMCPServer.serverName)__dorax_list_capabilities": return "Looking up app capabilities…"
        default: return "Using \(tool)…"
        }
    }

    /// Pure, and tested against lines captured from claude 2.1.220 — the shape of this stream
    /// is the CLI's to change, so it is asserted rather than assumed.
    nonisolated static func parse(streamLine line: String) -> StreamLine {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("{"), let data = trimmed.data(using: .utf8),
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return .ignored }

        switch object["type"] as? String {
        case "result":
            if object["is_error"] as? Bool == true {
                return .failure((object["result"] as? String) ?? "Claude Code reported an error.")
            }
            if let result = object["result"] as? String, !result.isEmpty {
                return .result(result)
            }
            return .ignored

        case "stream_event":
            // A tool starting is the one event worth a line. The deltas that follow are the
            // tool's arguments arriving character by character, which nobody needs to watch.
            guard let event = object["event"] as? [String: Any],
                event["type"] as? String == "content_block_start",
                let block = event["content_block"] as? [String: Any],
                block["type"] as? String == "tool_use",
                let name = block["name"] as? String
            else { return .ignored }
            return .progress(label(forCLITool: name))

        case "user":
            // The tool answered. Reported without its content: a file's worth of text does not
            // belong in a progress list.
            guard let message = object["message"] as? [String: Any],
                let content = message["content"] as? [[String: Any]],
                content.contains(where: { $0["type"] as? String == "tool_result" })
            else { return .ignored }
            return .progress("Read the result…")

        default:
            return .ignored
        }
    }

    /// Adds what one stream-json line says to the turn record: the model, the CLI's own tool
    /// calls, the first output, and the usage on the closing `result` line. Never the text.
    nonisolated static func trace(streamLine line: String, into recorder: TurnRecorder) {
        guard let object = jsonObject(line) else { return }
        switch object["type"] as? String {
        case "system":
            if let model = object["model"] as? String { recorder.noteModel(model) }
        case "assistant":
            recorder.noteFirstToken()
            let message = object["message"] as? [String: Any]
            if let model = message?["model"] as? String { recorder.noteModel(model) }
            let content = message?["content"] as? [[String: Any]] ?? []
            recorder.noteToolCalls(content.compactMap { block in
                block["type"] as? String == "tool_use" ? block["name"] as? String : nil
            })
        case "result":
            if let round = traceRound(payload: object, streamed: true) {
                recorder.noteRound(round)
            }
        default:
            break
        }
    }

    /// The one round a CLI run reports, from its `result` line. Nil for any other line.
    nonisolated static func traceRound(streamLine line: String) -> TurnTrace.Round? {
        guard let object = jsonObject(line), object["type"] as? String == "result" else {
            return nil
        }
        return traceRound(payload: object, streamed: true)
    }

    /// The CLI's usage block, which counts input the way the Anthropic API does: without the
    /// cached part.
    nonisolated static func traceRound(payload: [String: Any], streamed: Bool) -> TurnTrace.Round? {
        guard let usage = payload["usage"] as? [String: Any] else { return nil }
        return .anthropicShaped(
            uncachedInput: usage["input_tokens"] as? Int,
            cacheRead: usage["cache_read_input_tokens"] as? Int,
            cacheWrite: usage["cache_creation_input_tokens"] as? Int,
            output: usage["output_tokens"] as? Int,
            finishReason: payload["subtype"] as? String,
            streamed: streamed,
            duration: (payload["duration_ms"] as? Double).map { $0.rounded() / 1000 })
    }

    nonisolated private static func jsonObject(_ line: String) -> [String: Any]? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("{"), let data = trimmed.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    /// The exact argument list for one invocation. Pure, so the flags can be asserted without
    /// running the binary — they were guessed once and silently disabled every tool.
    static func arguments(
        prompt: String,
        systemPrompt: String?,
        model: String?,
        access: ToolAccess,
        workingDirectory: URL?,
        streaming: Bool = false,
        /// DoraX's own MCP server, when it is switched on. Passing it is what lets the CLI see
        /// the screen the user is looking at and act on the app in front of them; without it
        /// the CLI is a coding agent in a terminal that happens to be driven by this app.
        mcpConfigPath: String? = nil,
        /// The chat can hold the user's private data (`holdsPrivateData(scope:...)`). Defaults
        /// to the safe answer: a caller that does not know is treated as one that does.
        holdsPrivateData: Bool = true
    ) -> [String] {
        // `--tools` says which tools exist and `--allowedTools` grants them; a tool named in
        // only the first is refused at the moment it is called, which reads to the model as
        // the tool not existing.
        let ownTools = access.toolList(holdsPrivateData: holdsPrivateData)
        let toolList = mcpConfigPath == nil
            ? ownTools
            : ([ownTools, "mcp__\(DoraXMCPServer.serverName)"]
                .filter { !$0.isEmpty }
                .joined(separator: ","))
        var arguments = ["-p", prompt, "--tools", toolList]
        // A single JSON object arrives only when the turn is over, so DoraX had nothing to show
        // and could not tell a long turn from a hung one. Streaming is used whenever somebody
        // is listening; the one-shot form is kept for callers that are not.
        arguments.append(contentsOf: streaming
            ? ["--output-format", "stream-json", "--include-partial-messages", "--verbose"]
            : ["--output-format", "json"])
        if access.runsTools {
            // Two different things, and passing only the first is why WebFetch kept coming
            // back "Claude requested permissions to use WebFetch, but you haven't granted it".
            // `--tools` says which tools exist; `--allowedTools` is the permission allowlist.
            // `--permission-mode acceptEdits` covers edits and nothing else, so a fetch still
            // stopped to ask — and `-p` is non-interactive, so there was nobody to ask.
            arguments.append(contentsOf: ["--allowedTools", toolList])
            arguments.append(contentsOf: ["--permission-mode", "acceptEdits"])
            if let workingDirectory {
                arguments.append(contentsOf: ["--add-dir", workingDirectory.path])
            }
        } else if mcpConfigPath != nil {
            // Answer-only withholds the CLI's OWN tools. DoraX's are DoraX acting, through its
            // own gate and approval cards, which is what answer-only promises; declared but not
            // allowed, every one of them was refused and a private chat had no way to fetch.
            arguments.append(contentsOf: ["--allowedTools", toolList])
        }
        if let mcpConfigPath {
            arguments.append(contentsOf: ["--mcp-config", mcpConfigPath])
        }
        if let systemPrompt, !systemPrompt.isEmpty {
            arguments.append(contentsOf: ["--append-system-prompt", systemPrompt])
        }
        if let model, !model.isEmpty {
            arguments.append(contentsOf: ["--model", model])
        }
        return arguments
    }

    /// One question, one answer. No session is carried between calls: DoraX owns the
    /// conversation and sends the history it wants included, so a hidden second transcript
    /// inside the CLI would only be able to disagree with it.
    /// A `.read` turn or read-only surface narrows `.full` access down to `.research` before
    /// the CLI process starts so the CLI cannot use its own Edit/Write/Bash tools to modify
    /// files on a question turn or read-only surface (#504).
    static func effectiveToolAccess(
        requested: ToolAccess,
        effect: TurnEffect,
        refusesChanges: Bool
    ) -> ToolAccess {
        guard requested == .full else { return requested }
        return (effect == .read || refusesChanges) ? .research : requested
    }

    static func send(
        prompt: String,
        systemPrompt: String?,
        model: String?,
        access: ToolAccess? = nil,
        workingDirectory: URL? = nil,
        refusesChanges: Bool = false,
        /// Called as the turn runs, with the steps DoraX shows in its live progress list.
        /// Supplying it switches the CLI to streaming output.
        onProgress: (@Sendable (String) -> Void)? = nil
    ) async throws -> String {
        // Its own turn record when nothing upstream started one; part of the caller's when
        // something did (a scoped turn, sendWithTools).
        try await TurnRecorder.run(provider: AIProvider.claudeCode.rawValue) {
            if TaskRunStore.activeRunID != nil {
                return try await sendUntraced(
                    prompt: prompt, systemPrompt: systemPrompt, model: model, access: access,
                    workingDirectory: workingDirectory, refusesChanges: refusesChanges,
                    onProgress: onProgress)
            }
            return try await TaskRunStore.current.track(
                request: prompt,
                provider: AIProvider.claudeCode.rawValue,
                resumedFrom: nil,
                maxToolCalls: 30,
                maxWallClockSeconds: AppSettings.shared.turnWallClockLimitSeconds,
                maxTokens: 0
            ) {
                try await sendUntraced(
                    prompt: prompt, systemPrompt: systemPrompt, model: model, access: access,
                    workingDirectory: workingDirectory, refusesChanges: refusesChanges,
                    onProgress: onProgress)
            }
        }
    }

    private static func sendUntraced(
        prompt: String,
        systemPrompt: String?,
        model: String?,
        access: ToolAccess?,
        workingDirectory: URL?,
        refusesChanges: Bool,
        onProgress: (@Sendable (String) -> Void)?
    ) async throws -> String {
        guard let binary = binaryPath() else { throw Failure.notInstalled }
        // Read here, in the turn's task, for the same reason as the activity recorder below.
        let recorder = TurnRecorder.current
        recorder?.notePass()
        if let model { recorder?.noteModel(model) }
        recorder?.notePromptSections([
            "system": systemPrompt?.count ?? 0, "message": prompt.count,
        ])

        let turnEffect = TurnEffect.decideForCLITurn()
        let surfaceReadsOnly = refusesChanges || (TurnToolBudget.current?.surfaceReadsOnly ?? false)
        let requestedAccess = access ?? AppSettings.shared.claudeCodeToolAccess
        let access = effectiveToolAccess(
            requested: requestedAccess, effect: turnEffect, refusesChanges: surfaceReadsOnly)
        // Answering needs no folder, and reading project settings from wherever DoraX happened
        // to launch would make the answer depend on it. Anything that runs tools gets a real
        // directory, because "edit the file" has to mean somewhere.
        let directory: URL? = access.runsTools
            ? (workingDirectory ?? ChatWorkingDirectory.resolve(for: nil))
            : nil
        // E1c: a chat that can hold private data gets none of the CLI's own network or shell.
        // See ClaudeCodeCLIService+Privacy.swift.
        let scope = ClaudeCodeChat.scope
        var holdsPrivate = holdsPrivateData(
            scope: scope, sessionHadPrivateRead: sessionTaint(scope).readPrivateData)
        // At most twice: a turn stopped because a private read arrived while it held those
        // tools runs again without them, and a turn without them is never stopped.
        while true {
            switch try await runOnce(
                binary: binary, prompt: prompt, systemPrompt: systemPrompt, model: model,
                access: access, directory: directory, scope: scope,
                holdsPrivateData: holdsPrivate, turnEffect: turnEffect,
                surfaceReadsOnly: surfaceReadsOnly,
                recorder: recorder, onProgress: onProgress)
            {
            case .answered(let answer):
                return answer
            case .restartWithoutOutboundTools:
                guard !holdsPrivate else {
                    throw Failure.failed("Claude Code stopped before it answered.")
                }
                holdsPrivate = true
                onProgress?("Restarting without web and shell tools…")
            }
        }
    }

    private enum Attempt {
        case answered(String)
        /// Stopped for a private read while it held the CLI's own outbound tools.
        case restartWithoutOutboundTools
    }

    private static func runOnce(
        binary: String,
        prompt: String,
        systemPrompt: String?,
        model: String?,
        access: ToolAccess,
        directory: URL?,
        scope: GeneralChatScope?,
        holdsPrivateData: Bool,
        turnEffect: TurnEffect,
        surfaceReadsOnly: Bool,
        recorder: TurnRecorder?,
        onProgress: (@Sendable (String) -> Void)?
    ) async throws -> Attempt {
        // The app's own MCP server, when the user has switched it on. Without this the CLI
        // cannot see the screen it is being asked about, and the app printed a `claude mcp add`
        // line and left the wiring to the user — so a turn under this provider had DoraX's
        // context in its prompt and none of DoraX's tools in its hands.
        //
        // The CLI's turn is a turn of DoraX's own too: it gets a record in the registry and its own
        // MCP config naming it, so what the CLI reads through DoraX's tools (screen, selection,
        // tabs) is held against that turn alone, and ends with it. See OutboundGate.
        var mcpConfigPath: String?
        var cliTurn: AgentTurnToken?
            var ownsTurn = false
            var registeredSharedTurn = false
            if UserDefaults.standard.bool(forKey: DoraXMCPServer.enabledKey) {
                let registry = AgentToolRegistry.shared
                let turn: AgentTurnToken
                if let shared = ClaudeCodeChat.turn, registry.liveTurn(id: shared.id.uuidString) != nil {
                    // A loop that runs DoraX capabilities between CLI passes already holds this
                    // conversation's taint; a fresh record would have forgotten what it read.
                    turn = shared
                    registry.markLiveCLITurn(turn, isLive: true)
                    TaskRunStore.current.registerTurn(turn)
                    registeredSharedTurn = true
                } else {
                let bundleID = AgentToolRegistry.scopedBundleID(for: scope)
                let earlier = sessionTaint(scope)
                turn = registry.beginTurn(
                    userText: TurnUserText.current ?? [],
                    promptBlocks: [prompt, systemPrompt ?? ""],
                    startsPrivate: OutboundGate.isPrivateDataApp(bundleID: bundleID)
                        || earlier.readPrivateData,
                    startsUntrusted: OutboundGate.isThirdPartyContentApp(bundleID: bundleID)
                        || earlier.readUntrustedContent,
                    query: TurnUserText.current?.last ?? "",
                    provider: .claudeCode,
                    surfaceReadsOnly: surfaceReadsOnly,
                    effect: turnEffect,
                    isLiveCLI: true)
                ownsTurn = true
            }
            cliTurn = turn
            mcpConfigPath = DoraXMCPServer.writeCLIConfig(turn: turn)?.path
            let ownTools = Set(access.toolList(holdsPrivateData: holdsPrivateData)
                .split(separator: ",").map(String.init))
            registerLiveTurn(turn.id, LiveTurn(
                holdsOwnOutboundTools: !ownTools.isDisjoint(with: ToolAccess.outboundTools),
                // The shell comes back through DoraX only where the user granted one and the
                // CLI's own was taken away; elsewhere the CLI holds Bash itself, or none.
                mayRunCommands: access == .full && holdsPrivateData,
                scope: scope))
        }
        defer {
            if let cliTurn {
                finishLiveTurn(cliTurn.id)
                let registry = AgentToolRegistry.shared
                // What this turn read stays with its session: the next turn sends it again.
                noteRead(registry.taint.taint(for: cliTurn), in: scope)
                if ownsTurn {
                    registry.endTurn(cliTurn)
                } else {
                    registry.markLiveCLITurn(cliTurn, isLive: false)
                    if registeredSharedTurn { TaskRunStore.current.unregisterTurn(cliTurn) }
                }
                if let mcpConfigPath { try? FileManager.default.removeItem(atPath: mcpConfigPath) }
            }
        }
        let stopped = { cliTurn.flatMap { liveTurn($0.id) }?.restartForPrivateRead == true }
        let activeRunID = TaskRunStore.activeRunID
        var watchdogTask: Task<Void, Never>?
        var timedOutByWatchdog = false
        let onLaunch: (@Sendable () -> Void) -> Void = { _ in }
        var stopControl: RunControl?
        let registerLaunch: (RunControl, Process) -> Void = { control, process in
            stopControl = control
            if let cliTurn { setStop(cliTurn.id) { control.stop(timedOut: false) } }
            watchdogTask = Task {
                while !Task.isCancelled && process.isRunning {
                    guard let state = await TaskRunStore.current.remainingWallClock(runID: activeRunID)
                    else { return }
                    if !state.isPaused && state.remaining <= .zero {
                        await MainActor.run {
                            timedOutByWatchdog = true
                            recorder?.noteStopReason("wall_clock")
                        }
                        control.stop(timedOut: true)
                        return
                    }
                    let sleepDuration: Duration = state.isPaused
                        ? .milliseconds(50)
                        : min(state.remaining, .milliseconds(500))
                    try? await Task.sleep(for: sleepDuration)
                }
            }
        }
        _ = onLaunch
        _ = stopControl
        defer { watchdogTask?.cancel() }
        // The turn's activity record, read here in the turn's task: the line handler runs
        // on the pipe's thread, where the task-local is not visible. A turn that records
        // activity streams, because the one-shot JSON says nothing about the tools it ran.
        let activity = ActivityRecorder.active
        let streams = onProgress != nil || activity != nil
        let arguments = arguments(
            prompt: prompt, systemPrompt: systemPrompt, model: model,
            access: access, workingDirectory: directory, streaming: streams,
            mcpConfigPath: mcpConfigPath, holdsPrivateData: holdsPrivateData)
        log.notice(
            "claude cli access=\(access.rawValue, privacy: .public) private=\(holdsPrivateData, privacy: .public) dir=\(directory?.path ?? "-", privacy: .public)")

        // Streaming answers as it goes; the final text arrives on the last `result` line, so
        // it is captured here rather than parsed back out of the whole transcript afterwards.
        if streams {
            var answer: String?
            var failure: String?
            _ = try await run(
                binary: binary, arguments: arguments, workingDirectory: directory,
                onLaunch: registerLaunch,
                onLine: { line in
                    for event in CLIActivityEvent.claudeCode(streamLine: line) {
                        activity?.apply(event)
                    }
                    if let recorder { trace(streamLine: line, into: recorder) }
                    switch parse(streamLine: line) {
                    case .progress(let step): onProgress?(step)
                    case .result(let text): answer = text
                    case .failure(let message): failure = message
                    case .ignored: break
                    }
                })
            if stopped() { return .restartWithoutOutboundTools }
            if timedOutByWatchdog {
                throw Failure.failed(
                    "Stopped: time limit reached (\(AppSettings.shared.turnWallClockLimitSeconds)s) before Claude Code finished."
                )
            }
            if let failure {
                throw isAuthFailure(failure) ? Failure.notAuthenticated : Failure.failed(failure)
            }
            guard let answer, !answer.isEmpty else {
                throw Failure.failed("Claude Code returned no answer.")
            }
            return .answered(answer)
        }

        let output = try await run(
            binary: binary, arguments: arguments, workingDirectory: directory,
            onLaunch: registerLaunch)
        if stopped() { return .restartWithoutOutboundTools }
        if timedOutByWatchdog {
            throw Failure.failed(
                "Stopped: time limit reached (\(AppSettings.shared.turnWallClockLimitSeconds)s) before Claude Code finished."
            )
        }
        guard let payload = decodeFirstObject(in: output) else {
            // The CLI prints its auth complaint as prose, not JSON.
            if isAuthFailure(output) {
                throw Failure.notAuthenticated
            }
            throw Failure.failed(String(output.prefix(300)))
        }

        if let recorder {
            if let model = payload["model"] as? String { recorder.noteModel(model) }
            if let round = traceRound(payload: payload, streamed: false) {
                recorder.noteRound(round)
            }
        }

        if let usage = payload["usage"] as? [String: Any] {
            let inputTokens = usage["input_tokens"] as? Int ?? 0
            let cachedTokens = usage["cache_read_input_tokens"] as? Int ?? 0
            let outputTokens = usage["output_tokens"] as? Int ?? 0
            let modelName = (payload["model"] as? String) ?? model ?? "claude"
            AITokenLedger.shared.record(
                provider: .claudeCode,
                model: modelName,
                inputTokens: inputTokens,
                cachedInputTokens: cachedTokens,
                outputTokens: outputTokens)
            let scope = ClaudeCodeChat.scope
            ProviderContextUsageStore.shared.recordRound(
                scope: scope,
                provider: .claudeCode,
                model: modelName,
                inputTokens: inputTokens + cachedTokens,
                outputTokens: outputTokens
            )
        }

        if payload["is_error"] as? Bool == true {
            let detail = (payload["result"] as? String) ?? "Claude Code reported an error."
            throw isAuthFailure(detail) ? Failure.notAuthenticated : Failure.failed(detail)
        }
        guard let result = payload["result"] as? String, !result.isEmpty else {
            throw Failure.failed("Claude Code returned no answer.")
        }
        return .answered(result)
    }

    // MARK: - Process

    private final class RunControl: @unchecked Sendable {
        private let lock = NSLock()
        private var process: Process?
        private var processGroup: pid_t?
        private var cancelled = false

        func launch(_ process: Process) throws {
            lock.lock()
            defer { lock.unlock() }
            if cancelled { throw CancellationError() }
            self.process = process
            try process.run()
            let pid = process.processIdentifier
            if getpgid(pid) == pid { processGroup = pid }
        }

        func stop(cancelled: Bool = false, timedOut: Bool = false) {
            _ = timedOut
            lock.lock()
            self.cancelled = self.cancelled || cancelled
            let running = process
            let group = processGroup
            lock.unlock()
            if let group { kill(-group, SIGTERM) }
            else if let running, running.isRunning { running.terminate() }
            DispatchQueue.global().asyncAfter(deadline: .now() + 1) {
                if let group { kill(-group, SIGKILL) }
                else if let running, running.isRunning { kill(running.processIdentifier, SIGKILL) }
            }
        }

        var wasCancelled: Bool {
            lock.lock()
            defer { lock.unlock() }
            return cancelled
        }
    }

    private static func run(
        binary: String, arguments: [String], workingDirectory: URL? = nil,
        /// Handed the process + control once it starts, so the caller can stop it.
        onLaunch: ((RunControl, Process) -> Void)? = nil,
        onLine: (@Sendable (String) -> Void)? = nil
    ) async throws -> String {
        let control = RunControl()
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                let resumeLock = NSLock()
                var resumed = false
                let finish: (Result<String, Error>) -> Void = { result in
                    resumeLock.lock()
                    guard !resumed else {
                        resumeLock.unlock()
                        return
                    }
                    resumed = true
                    resumeLock.unlock()
                    continuation.resume(with: result)
                }

                let process = Process()
                process.executableURL = URL(fileURLWithPath: binary)
                process.arguments = arguments
                // Somewhere neutral when it is only answering: the CLI reads project settings from
                // its working directory, and a chat answer should not depend on which folder DoraX
                // happened to be launched from. When it holds tools, the folder is the point.
                process.currentDirectoryURL =
                    workingDirectory ?? FileManager.default.temporaryDirectory

                process.environment = CLIChildEnvironment.make()
                process.standardInput = FileHandle.nullDevice

                let pipe = Pipe()
                process.standardOutput = pipe
                process.standardError = pipe

                guard let onLine else {
                    process.terminationHandler = { _ in
                        let data = pipe.fileHandleForReading.readDataToEndOfFile()
                        if control.wasCancelled {
                            finish(.failure(CancellationError()))
                        } else {
                            finish(.success(String(data: data, encoding: .utf8) ?? ""))
                        }
                    }
                    do {
                        try control.launch(process)
                        onLaunch?(control, process)
                    } catch {
                        let mapped: Error = (error is CancellationError)
                            ? CancellationError()
                            : Failure.failed(error.localizedDescription)
                        finish(.failure(mapped))
                    }
                    return
                }

                // NDJSON arrives in whatever chunks the pipe delivers, which is not whole lines.
                // The tail is held back until its newline turns up, or a half-written object would
                // fail to parse and the step it described would never be shown.
                let buffer = LineBuffer()
                pipe.fileHandleForReading.readabilityHandler = { handle in
                    let data = handle.availableData
                    guard !data.isEmpty else { return }
                    for line in buffer.append(data) {
                        Task { @MainActor in onLine(line) }
                    }
                }
                process.terminationHandler = { _ in
                    pipe.fileHandleForReading.readabilityHandler = nil
                    for line in buffer.drain() {
                        Task { @MainActor in onLine(line) }
                    }
                    if control.wasCancelled {
                        finish(.failure(CancellationError()))
                    } else {
                        finish(.success(buffer.transcript))
                    }
                }
                do {
                    try control.launch(process)
                    onLaunch?(control, process)
                } catch {
                    let mapped: Error = (error is CancellationError)
                        ? CancellationError()
                        : Failure.failed(error.localizedDescription)
                    finish(.failure(mapped))
                }
            }
        } onCancel: {
            control.stop(cancelled: true)
        }
    }

    /// The CLI writes one JSON object and a trailing newline; some versions add a line of
    /// their own before it. Decoding the first object found survives both.
    private static func decodeFirstObject(in output: String) -> [String: Any]? {
        guard let start = output.firstIndex(of: "{") else { return nil }
        let candidate = String(output[start...])
        guard let data = candidate.data(using: .utf8) else { return nil }
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return object
        }
        // Trailing bytes after the object make strict parsing fail; retry on each closing
        // brace from the end until one parses.
        var slice = candidate
        while let lastBrace = slice.lastIndex(of: "}") {
            let attempt = String(slice[...lastBrace])
            if let data = attempt.data(using: .utf8),
                let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            {
                return object
            }
            slice = String(slice[..<lastBrace])
        }
        return nil
    }
}

extension ClaudeCodeCLIService {
    /// Folds the conversation into the single prompt the CLI takes.
    ///
    /// `-p` is one shot: it has no memory of the last call, and resuming its own session
    /// would give the CLI a transcript DoraX cannot see or edit. So the history DoraX holds
    /// is the history that gets sent, and the two can never disagree.
    static func promptWithHistory(message: String, history: [ChatMessage]) -> String {
        guard !history.isEmpty else { return message }
        let recent = history.suffix(12).map { entry in
            "\(entry.role == .user ? "User" : "Assistant"): \(entry.content)"
        }
        return """
            Earlier in this conversation:
            \(recent.joined(separator: "\n"))

            Now answer this, using the conversation above for context:
            \(message)
            """
    }
}

// MARK: - Sign-in

extension ClaudeCodeCLIService {
    /// What `claude auth status --json` reports, so a stale vs. fresh login is a fact DoraX can
    /// read rather than infer from a failed turn. DoraX never reads the token itself — only this
    /// status line, which the CLI exposes for exactly this.
    struct AuthStatus: Sendable, Equatable {
        var loggedIn: Bool
        /// The CLI's `authMethod`: "claudeai" for a subscription, "console" for API-key billing,
        /// "none" when signed out. Subscription is the one this provider is for.
        var method: String?

        /// Signed in the way this provider needs — a Claude subscription, not Console/API billing.
        var isConsole: Bool { method == "console" }

        static let loggedOut = AuthStatus(loggedIn: false, method: nil)
    }

    /// Reads the CLI's current login without running a turn. Any failure reads as logged-out, so
    /// the caller offers sign-in rather than surfacing a raw error — recovering is the whole point.
    static func authStatus() async -> AuthStatus {
        guard let binary = binaryPath() else { return .loggedOut }
        let output = (try? await run(binary: binary, arguments: ["auth", "status", "--json"])) ?? ""
        guard let object = decodeFirstObject(in: output) else { return .loggedOut }
        return AuthStatus(loggedIn: object["loggedIn"] as? Bool ?? false,
                          method: object["authMethod"] as? String)
    }

    /// Opens Terminal on `claude auth login` so the user completes the browser OAuth there. The
    /// login is interactive (a browser round trip and a pasted code) and cannot run headless, so
    /// DoraX hands it to the terminal the user already trusts — the same place the install help
    /// points. DoraX never sees the credentials; the CLI writes them to its own store and the
    /// next `authStatus()` picks them up.
    @discardableResult
    static func launchSignIn() -> Bool {
        // A fixed command with nothing interpolated — no user input reaches the shell.
        let script = """
            tell application "Terminal"
                activate
                do script "claude auth login --claudeai"
            end tell
            """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script]
        do { try process.run(); return true } catch {
            log.error("sign-in launch failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }
}

/// Turns a byte stream into whole lines.
///
/// A pipe delivers whatever it has, which splits JSON objects across reads. Handing a partial
/// object to the parser drops the step it described, so the remainder is held until its
/// newline arrives.
private final class LineBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var pending = ""
    private var everything = ""

    /// Whole lines completed by this chunk. The remainder stays for the next one.
    func append(_ data: Data) -> [String] {
        guard let text = String(data: data, encoding: .utf8) else { return [] }
        lock.lock(); defer { lock.unlock() }
        everything += text
        pending += text
        var lines = pending.components(separatedBy: "\n")
        pending = lines.removeLast()
        return lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    /// Whatever is left when the process exits — the last line often has no trailing newline.
    func drain() -> [String] {
        lock.lock(); defer { lock.unlock() }
        let remainder = pending
        pending = ""
        return remainder.trimmingCharacters(in: .whitespaces).isEmpty ? [] : [remainder]
    }

    var transcript: String {
        lock.lock(); defer { lock.unlock() }
        return everything
    }
}
