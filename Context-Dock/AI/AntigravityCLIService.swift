// AntigravityCLIService.swift
// Context-Dock
//
// Runs Google Antigravity's `agy` CLI using the user's existing Antigravity subscription —
// no API key, no proxy, no separate API billing.
//
// Same boundary as `CodexCLIService+Subscription`:
// - Runs inside a fresh empty 0o700 temporary directory so workspace hooks and project files
//   never leak into the turn.
// - Strips host API keys and session markers from the child environment so `agy` always uses
//   the signed-in Antigravity account.
// - Uses `--sandbox --disable-slash-commands --output-format stream-json --print=<prompt>`
//   without auto-approving permissions; DoraX handles app actions and approval cards.

import Foundation
import os

@MainActor
enum AntigravityCLIService {
    private static let log = Logger(
        subsystem: "com.krishgokul.ContextDock", category: "AntigravityCLI")

    enum Failure: LocalizedError, Equatable {
        case notInstalled
        case signInRequired
        case catalogUnavailable
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .notInstalled:
                return "Antigravity CLI (`agy`) isn't installed. Open Antigravity and install the CLI, or run `agy install` in Terminal."
            case .signInRequired:
                return "Sign in to Antigravity: run `agy` in Terminal or sign in via the Antigravity app, then check again."
            case .catalogUnavailable:
                return "Antigravity could not load subscription models. Update Antigravity, check sign-in, then try again."
            case .failed(let detail):
                return detail.isEmpty ? "Antigravity returned no answer." : detail
            }
        }
    }

    struct SubscriptionModel: Identifiable, Equatable, Sendable {
        let id: String
        let name: String
        let isDefault: Bool
    }

    enum StreamLine: Equatable, Sendable {
        case delta(String)
        case completed(String)
        case failure(String)
        case ignored
    }

    /// Standard locations where `agy` is installed on macOS.
    nonisolated static func defaultCandidatePaths(
        home: String = FileManager.default.homeDirectoryForCurrentUser.path,
        pathEnvironment: String? = ProcessInfo.processInfo.environment["PATH"]
    ) -> [String] {
        var candidates = [
            "\(home)/.local/bin/agy",
            "\(home)/.gemini/antigravity/bin/agy",
            "/opt/homebrew/bin/agy",
            "/usr/local/bin/agy",
            "/Applications/Antigravity.app/Contents/Resources/app/bin/agy",
        ]
        if let pathEnvironment {
            for dir in pathEnvironment.split(separator: ":").map(String.init) where !dir.isEmpty {
                let candidate = "\(dir)/agy"
                if !candidates.contains(candidate) {
                    candidates.append(candidate)
                }
            }
        }
        return candidates
    }

    /// Returns the executable path to `agy` when installed on this Mac.
    nonisolated static func binaryPath(
        candidates: [String]? = nil,
        isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) -> String? {
        (candidates ?? defaultCandidatePaths()).first(where: isExecutable)
    }

    static var isInstalled: Bool { binaryPath() != nil }

    /// Opens Terminal to run `agy` so the user can sign in with their Antigravity account.
    @discardableResult
    static func launchSignIn() -> Bool {
        let command = binaryPath() ?? "agy"
        let escaped = command.replacingOccurrences(of: "\"", with: "\\\"")
        let script = """
            tell application "Terminal"
                activate
                do script "\"\(escaped)\""
            end tell
            """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script]
        do { try process.run(); return true } catch {
            log.error("antigravity sign-in launch failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    /// Strips host-session markers and billed API credentials so `agy` runs solely on the
    /// user's signed-in Antigravity subscription.
    nonisolated static func subscriptionEnvironment(
        from base: [String: String] = ProcessInfo.processInfo.environment
    ) -> [String: String] {
        CLIChildEnvironment.make(from: base).filter { key, _ in
            if key == "GEMINI_API_KEY" || key == "GOOGLE_API_KEY"
                || key == "GOOGLE_GENAI_USE_VERTEXAI" || key == "AGY_API_KEY" {
                return false
            }
            if key.hasPrefix("OPENAI_") || key.hasPrefix("AZURE_OPENAI_")
                || key == "ANTHROPIC_API_KEY" {
                return false
            }
            return true
        }
    }

    /// Explicit contract prepended to every headless `agy --print` turn so the agent
    /// answers in plain text instead of calling MCP/shell/file tools that headless mode
    /// auto-denies (returning `status=SUCCESS` with empty `response` and `denied_actions`).
    nonisolated static let headlessTextOnlyInstruction = """
        [DoraX headless answer-only turn]
        Do NOT call any MCP tools, shell commands, file tools, or external tools. \
        Headless mode cannot approve tool permissions and will discard the turn with an empty answer. \
        Reply directly in plain text. If the user asks to perform an action in a Mac app, \
        describe the exact step or shortcut concisely without calling a tool.
        """

    /// Builds the full prompt for one headless Antigravity subscription turn.
    nonisolated static func subscriptionPrompt(
        systemPrompt: String,
        userTurn: String
    ) -> String {
        let trimmedSystem = systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedSystem.isEmpty {
            return headlessTextOnlyInstruction + "\n\n" + userTurn
        }
        return headlessTextOnlyInstruction + "\n\n" + trimmedSystem + "\n\n" + userTurn
    }

    /// Pure argument builder for one non-interactive Antigravity subscription turn.
    /// Prompt is attached via `--print=<prompt>` so text beginning with `-` is never parsed as a flag.
    nonisolated static func subscriptionArguments(
        prompt: String,
        model: String?,
        timeoutSeconds: Int = 120,
        readOnly: Bool = false
    ) -> [String] {
        let clampedTimeout = timeoutSeconds <= 0 ? 0 : max(1, timeoutSeconds)
        var args = [
            "--output-format", "stream-json",
            "--disable-slash-commands",
            "--sandbox",
            "--print-timeout", "\(clampedTimeout)s",
        ]
        if readOnly {
            args += ["--mode", "plan"]
        }
        if let model, !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            args += ["--model", model.trimmingCharacters(in: .whitespacesAndNewlines)]
        }
        args.append("--print=\(prompt)")
        return args
    }

    nonisolated static func isAuthFailure(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.contains("not logged in")
            || lower.contains("sign in")
            || lower.contains("unauthenticated")
            || lower.contains("login required")
            || lower.contains("authentication required")
            || lower.contains("please authenticate")
            || lower.contains("no credentials")
    }

    /// Parses `agy models` output (`<id>\t<display name>` per line).
    nonisolated static func parseModels(output: String, status: Int32) throws -> [SubscriptionModel] {
        if isAuthFailure(output) { throw Failure.signInRequired }
        guard status == 0 else {
            let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
            throw trimmed.isEmpty ? Failure.catalogUnavailable : Failure.failed(trimmed)
        }
        var models: [SubscriptionModel] = []
        var seen: Set<String> = []
        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = String(rawLine).trimmingCharacters(in: .whitespaces)
            guard let tab = line.firstIndex(of: "\t") else { continue }
            let id = String(line[..<tab]).trimmingCharacters(in: .whitespaces)
            let name = String(line[line.index(after: tab)...]).trimmingCharacters(in: .whitespaces)
            guard !id.isEmpty, seen.insert(id).inserted else { continue }
            models.append(SubscriptionModel(
                id: id,
                name: name.isEmpty ? id : name,
                isDefault: models.isEmpty))
        }
        guard !models.isEmpty else { throw Failure.catalogUnavailable }
        return models
    }

    /// Queries the user's signed-in Antigravity CLI for models available on their subscription.
    static func subscriptionModels() async throws -> [SubscriptionModel] {
        guard let binary = binaryPath() else { throw Failure.notInstalled }
        let directory = try neutralDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        do {
            let result = try await CLIProcess.run(
                binary: binary,
                arguments: ["models"],
                directory: directory,
                environment: subscriptionEnvironment(),
                timeout: 20)
            return try parseModels(output: result.stdout + "\n" + result.stderr, status: result.status)
        } catch CLIProcess.Failure.timedOut {
            throw Failure.catalogUnavailable
        }
    }

    /// Parses one NDJSON line emitted by `agy --output-format stream-json`.
    nonisolated static func parse(streamLine line: String) -> StreamLine {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("{"), let data = trimmed.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let event = object["event"] as? String
        else { return .ignored }

        switch event {
        case "step_update":
            guard let update = object["step_update"] as? [String: Any],
                  update["step_type"] as? String == "agent_response",
                  let delta = update["text_delta"] as? String,
                  !delta.isEmpty
            else { return .ignored }
            return .delta(delta)

        case "result":
            guard let result = object["result"] as? [String: Any] else { return .ignored }
            let status = (result["status"] as? String ?? "").uppercased()
            if status == "SUCCESS" {
                let response = (result["response"] as? String ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                return .completed(response)
            }
            let detail = (result["error"] as? String)
                ?? (result["message"] as? String)
                ?? "Antigravity did not finish. Check sign-in and try again."
            return .failure(detail)

        case "error":
            let detail = (object["error"] as? String)
                ?? (object["message"] as? String)
                ?? "Antigravity returned an error."
            return .failure(detail)

        default:
            return .ignored
        }
    }

    struct TranscriptSummary: Equatable, Sendable {
        let events: [String]
        let deniedActions: [String]
    }

    /// Collects distinct event/step types and any auto-denied actions from a `stream-json`
    /// transcript without capturing prompt text, tool arguments, or user data.
    nonisolated static func transcriptSummary(transcript: String) -> TranscriptSummary {
        var events: [String] = []
        var seenEvents: Set<String> = []
        var deniedActions: [String] = []
        var seenDenied: Set<String> = []

        for rawLine in transcript.split(whereSeparator: \.isNewline) {
            let trimmed = String(rawLine).trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("{"), let data = trimmed.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let event = object["event"] as? String
            else { continue }

            let label: String
            if event == "step_update",
               let update = object["step_update"] as? [String: Any],
               let stepType = update["step_type"] as? String, !stepType.isEmpty {
                label = "step_update:\(stepType)"
            } else {
                label = event
            }
            if seenEvents.insert(label).inserted {
                events.append(label)
            }

            if event == "result",
               let result = object["result"] as? [String: Any],
               let denied = result["denied_actions"] as? [[String: Any]] {
                for item in denied {
                    let action = (item["action"] as? String)
                        ?? (item["display_name"] as? String)
                        ?? ""
                    let clean = action.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !clean.isEmpty, seenDenied.insert(clean).inserted {
                        deniedActions.append(clean)
                    }
                }
            }
        }
        return TranscriptSummary(events: events, deniedActions: deniedActions)
    }

    /// Reduces a full `stream-json` transcript into a verified answer or throws on incomplete/failed turns.
    nonisolated static func subscriptionAnswer(
        transcript: String,
        stderr: String = "",
        status: Int32,
        turnLogSink: DoraXTurnLog.Sink = DoraXTurnLog.standard
    ) throws -> String {
        let events = transcript.split(whereSeparator: \.isNewline).map { parse(streamLine: String($0)) }
        if let failure = events.compactMap({ event -> String? in
            if case .failure(let message) = event { return message }
            return nil
        }).last {
            if isAuthFailure(failure) { throw Failure.signInRequired }
            throw Failure.failed(failure)
        }
        if isAuthFailure(stderr) { throw Failure.signInRequired }

        var completedResponse: String?
        var streamedText = ""
        for event in events {
            switch event {
            case .delta(let chunk):
                streamedText += chunk
            case .completed(let response):
                completedResponse = response
            case .failure, .ignored:
                break
            }
        }

        let errText = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        guard status == 0, let completed = completedResponse else {
            throw Failure.failed(errText.isEmpty
                ? "Antigravity did not finish. Update `agy`, check sign-in, and retry."
                : errText)
        }
        let finalRaw = completed.isEmpty
            ? streamedText.trimmingCharacters(in: .whitespacesAndNewlines)
            : completed
        let final = ChatAnswerSanitizer.stripPluginNoise(finalRaw)
        guard !final.isEmpty else {
            let summary = transcriptSummary(transcript: transcript)
            let eventList = summary.events.joined(separator: ",")
            let deniedList = summary.deniedActions.joined(separator: ",")
            if turnLogSink.isEnabled {
                turnLogSink.record(
                    "antigravity empty answer — status=\(status) completed=\(completed.count) "
                        + "streamed=\(streamedText.count) finalRaw=\(finalRaw.count) final=\(final.count) "
                        + "events=[\(eventList)] denied=[\(deniedList)] stderrLen=\(errText.count)"
                )
            }
            if !summary.deniedActions.isEmpty {
                throw Failure.failed(
                    "Antigravity tried to use a tool (\(deniedList)) that headless mode could not approve, so it returned no answer."
                )
            }
            if !finalRaw.isEmpty {
                throw Failure.failed("Antigravity returned only filtered plugin output.")
            }
            if !errText.isEmpty {
                throw Failure.failed(errText)
            }
            throw Failure.failed("Antigravity returned an empty answer.")
        }
        return final
    }

    private static func neutralDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("dorax-antigravity-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: url, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        return url
    }

    /// Sends one prompt through the signed-in `agy` CLI using the user's Antigravity subscription.
    static func sendSubscription(
        message: String,
        systemPrompt: String,
        history: [ChatMessage] = [],
        model: String? = nil,
        timeout: TimeInterval? = nil,
        refusesChanges: Bool = false,
        onProgress: (@Sendable (String) -> Void)? = nil
    ) async throws -> String {
        guard let binary = binaryPath() else { throw Failure.notInstalled }
        let effectiveTimeout = timeout ?? TimeInterval(AppSettings.shared.turnWallClockLimitSeconds)
        let isReadOnly = refusesChanges
            || (TurnToolBudget.current?.surfaceReadsOnly ?? false)
            || TurnEffect.decideForCLITurn() == .read
        return try await TurnRecorder.run(provider: AIProvider.antigravitySubscription.rawValue) {
            let runBody: () async throws -> String = {
                let directory = try neutralDirectory()
                defer { try? FileManager.default.removeItem(at: directory) }
                onProgress?("Antigravity is answering…")

                let fittedHistory = ChatHistoryBudget.fit(history, provider: .antigravitySubscription)
                let userTurn = ClaudeCodeCLIService.promptWithHistory(
                    message: message, history: fittedHistory)
                let fullPrompt = subscriptionPrompt(
                    systemPrompt: systemPrompt,
                    userTurn: userTurn)

                let args = subscriptionArguments(
                    prompt: fullPrompt,
                    model: model,
                    timeoutSeconds: 0,
                    readOnly: isReadOnly)

                do {
                    let result = try await CLIProcess.run(
                        binary: binary,
                        arguments: args,
                        directory: directory,
                        environment: subscriptionEnvironment(),
                        timeout: effectiveTimeout)
                    return try subscriptionAnswer(
                        transcript: result.stdout, stderr: result.stderr, status: result.status)
                } catch CLIProcess.Failure.timedOut {
                    TurnRecorder.current?.noteStopReason("wall_clock")
                    throw Failure.failed("Stopped: time limit reached before Antigravity finished.")
                }
            }
            if TaskRunStore.activeRunID != nil {
                return try await runBody()
            }
            return try await TaskRunStore.current.track(
                request: message,
                provider: AIProvider.antigravitySubscription.rawValue,
                resumedFrom: nil,
                maxToolCalls: 30,
                maxWallClockSeconds: Int(effectiveTimeout.rounded(.up)),
                maxTokens: 0,
                operation: runBody
            )
        }
    }
}
