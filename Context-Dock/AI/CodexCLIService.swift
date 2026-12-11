// CodexCLIService.swift
// Context-Dock
//
// One bounded, non-interactive Codex run, for the specialist-worker layer.
//
// Same stance as `ClaudeCodeCLIService`: the envelope is expressed as how the process starts,
// not as something the model is asked to respect. `codex exec --sandbox read-only -C <dir>`
// is a process that cannot write outside its own sandbox, whatever it decides to try.
//
// Codex has no system-prompt flag, so the instructions travel at the top of the prompt. It
// streams JSON events on stdout (`--json`): `item.started` / `item.completed` carry commands
// and agent messages, `turn.completed` ends the run. The last agent message is the report;
// `--output-last-message` writes it to a file as well, which is what is read back when the
// stream was cut short.

import Foundation
import os

@MainActor
enum CodexCLIService {
    private static let log = Logger(
        subsystem: "com.krishgokul.ContextDock", category: "CodexCLI")

    enum Failure: LocalizedError {
        case notInstalled
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .notInstalled:
                return "Codex isn't installed. Install it with `npm i -g @openai/codex`, then "
                    + "run `codex login` once."
            case .failed(let detail):
                return detail.isEmpty ? "Codex returned no answer." : detail
            }
        }
    }

    /// Opens Terminal to run `codex login` for the user's ChatGPT subscription.
    @discardableResult
    static func launchSignIn() -> Bool {
        let script = """
            tell application "Terminal"
                activate
                do script "codex login"
            end tell
            """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script]
        do { try process.run(); return true } catch {
            log.error("codex sign-in launch failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    /// One line of the `--json` event stream, reduced to what DoraX shows or keeps.
    enum StreamLine: Equatable {
        /// A factual stage worth a step row — a command being run.
        case step(String)
        /// An agent message. The last one is the report.
        case message(String)
        /// The turn ended.
        case completed
        /// An error item from the CLI itself.
        case failure(String)
        case ignored
    }

    /// Where the CLI is, if it is anywhere. The same candidate list discovery scans, so the
    /// worker offered is the worker run.
    static func binaryPath() -> String? {
        AIWorkerDiscovery.defaultCandidates[.codex]?
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// The exact argument list for one invocation. Pure, so the flags can be asserted without
    /// running the binary.
    ///
    /// `allowsWrites` is accepted and ignored on purpose: no write path with its own approval
    /// exists yet, so the sandbox is read-only whatever the caller says. When one exists, this
    /// is the single place that changes.
    nonisolated static func arguments(
        prompt: String,
        workingDirectory: URL?,
        allowsWrites: Bool
    ) -> [String] {
        _ = allowsWrites
        var arguments = [
            "exec", "--ignore-user-config", "--sandbox", "read-only",
            "--json", "--skip-git-repo-check", "-c", "mcp_servers={}",
        ]
        // Nothing this run does belongs in the user's own Codex history.
        arguments.append("--ephemeral")
        if let workingDirectory {
            arguments.append(contentsOf: ["-C", workingDirectory.path])
        }
        arguments.append(prompt)
        return arguments
    }

    nonisolated static func parse(streamLine line: String) -> StreamLine {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("{"), let data = trimmed.data(using: .utf8),
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let type = object["type"] as? String
        else { return .ignored }

        switch type {
        case "error":
            return .failure(object["message"] as? String ?? "Codex reported an error.")
        case "turn.failed":
            let error = object["error"] as? [String: Any]
            return .failure(error?["message"] as? String ?? "Codex could not finish the turn.")
        case "turn.completed":
            return .completed
        case "item.started", "item.completed":
            guard let item = object["item"] as? [String: Any],
                let itemType = item["type"] as? String
            else { return .ignored }
            switch itemType {
            case "command_execution":
                // A command is announced once, when it starts; its completion is not a
                // second stage.
                guard type == "item.started", let command = item["command"] as? String
                else { return .ignored }
                return .step("Running \(displayCommand(command))")
            case "agent_message":
                guard type == "item.completed", let text = item["text"] as? String,
                    !text.isEmpty
                else { return .ignored }
                return .message(text)
            case "error":
                return .failure(item["message"] as? String ?? "Codex reported an error.")
            default:
                return .ignored
            }
        default:
            return .ignored
        }
    }

    /// The last agent message in a transcript of event lines, or nil when there is none.
    nonisolated static func report(fromTranscript transcript: String) -> String? {
        var last: String?
        for line in transcript.split(separator: "\n", omittingEmptySubsequences: true) {
            if case .message(let text) = parse(streamLine: String(line)) { last = text }
        }
        return last
    }

    /// `/bin/zsh -lc 'ls -la'` is how the sandbox runs a command; `ls -la` is what the user
    /// wants to read in a step row.
    private nonisolated static func displayCommand(_ command: String) -> String {
        var text = command.trimmingCharacters(in: .whitespacesAndNewlines)
        for shell in ["/bin/zsh -lc ", "/bin/bash -lc ", "/bin/sh -c ", "/bin/zsh -c ", "bash -lc "] {
            if text.hasPrefix(shell) {
                text = String(text.dropFirst(shell.count))
                break
            }
        }
        if text.count >= 2, text.first == "'", text.last == "'" {
            text = String(text.dropFirst().dropLast())
        }
        return String(text.prefix(80))
    }

    /// One bounded run: prompt in, report out. Steps go to `onProgress` as they happen.
    static func send(
        prompt: String,
        workingDirectory: URL?,
        timeout: TimeInterval,
        onProgress: (@Sendable (String) -> Void)? = nil
    ) async throws -> String {
        guard let binary = binaryPath() else { throw Failure.notInstalled }

        let lastMessageURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("codex-last-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: lastMessageURL) }

        var arguments = arguments(
            prompt: prompt, workingDirectory: workingDirectory, allowsWrites: false)
        // Before the prompt, which must stay last.
        arguments.insert(contentsOf: ["-o", lastMessageURL.path], at: arguments.count - 1)

        log.notice("codex \(arguments.dropLast().joined(separator: " "), privacy: .public)")

        // Read here, in the turn's task: the line handler runs on the pipe's own thread,
        // where the turn's task-local is not visible.
        let activity = ActivityRecorder.active
        let runBody: () async throws -> String = {
            let transcript: String
            do {
                transcript = try await run(
                    binary: binary, arguments: arguments, workingDirectory: workingDirectory,
                    timeout: timeout,
                    onLine: { line in
                        for event in CLIActivityEvent.codex(streamLine: line) { activity?.apply(event) }
                        switch parse(streamLine: line) {
                        case .step(let step): onProgress?(step)
                        case .failure(let message): onProgress?("Codex: \(message)")
                        case .message, .completed, .ignored: break
                        }
                    })
            } catch CLIProcess.Failure.timedOut {
                TurnRecorder.current?.noteStopReason("wall_clock")
                throw CLIProcess.Failure.timedOut
            }

            if let report = report(fromTranscript: transcript) { return report }
            if let fromFile = try? String(contentsOf: lastMessageURL, encoding: .utf8),
                !fromFile.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            {
                return fromFile
            }
            throw Failure.failed(
                transcript.contains("timed out") ? transcript : "Codex returned no answer.")
        }

        if TaskRunStore.activeRunID != nil {
            return try await runBody()
        }
        return try await TaskRunStore.current.track(
            request: prompt,
            provider: AIProvider.chatGPTSubscription.rawValue,
            resumedFrom: nil,
            maxToolCalls: 30,
            maxWallClockSeconds: max(1, Int(timeout.rounded(.up))),
            maxTokens: 0,
            operation: runBody
        )
    }

    // MARK: - Process

    private static func run(
        binary: String, arguments: [String], workingDirectory: URL?, timeout: TimeInterval,
        onLine: @escaping @Sendable (String) -> Void
    ) async throws -> String {
        let result = try await CLIProcess.run(
            binary: binary, arguments: arguments, directory: workingDirectory,
            environment: CLIChildEnvironment.make(), timeout: timeout,
            onLine: { line in
                Task { @MainActor in onLine(line) }
                return false
            })
        guard result.status == 0 else {
            let detail = result.stdout.split(separator: "\n").compactMap { line -> String? in
                if case .failure(let message) = parse(streamLine: String(line)) { return message }
                return nil
            }.last
            throw Failure.failed(detail ?? "Codex failed. Run `codex login` and try again.")
        }
        return result.stdout
    }
}
