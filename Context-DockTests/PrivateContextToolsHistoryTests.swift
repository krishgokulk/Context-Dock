// Context-DockTests/PrivateContextToolsHistoryTests.swift
// Context-Dock
//
// Task #37 part 2b: private read tools and earlier private turns do not reach a cloud model
// unless the user allowed it. Gates 5 (tool results) and 6 (chat history).

import Foundation
import Testing

@testable import Context_Dock

@MainActor
@Suite(.serialized)
struct PrivateContextToolsHistoryTests {

    private func withSharing<T>(_ on: Bool, _ body: () async throws -> T) async rethrows -> T {
        let settings = AppSettings.shared
        let saved = settings.allowSelectedTextCloudSharing
        settings.allowSelectedTextCloudSharing = on
        defer { settings.allowSelectedTextCloudSharing = saved }
        return try await body()
    }

    private static let privateCalls: [(String, [String: Any])] = [
        ("read_selection", [:]),
        ("read_page", [:]),
        ("get_today_events", [:]),
        ("run_mcp_tool", ["server": "x", "tool": "y"]),
        ("run_capability", ["capability_id": "clipboard.read"]),
        ("run_capability", ["capability_id": "calendar.list"]),
        ("run_capability", ["capability_id": "mail.unread"]),
        ("run_capability", ["capability_id": "mail.search"]),
        ("run_capability", ["capability_id": "contacts.search"]),
        ("run_capability", ["capability_id": "contacts.details"]),
    ]

    private func context(_ provider: AIProvider?) -> AgentToolContext {
        AgentToolContext(
            commandExecutor: { _, _, _ in (true, "", 0) }, provider: provider)
    }

    // MARK: - Gate 5

    @Test func privateReadsAreWithheldForCloudWhenOff() async {
        await withSharing(false) {
            for (name, args) in Self.privateCalls {
                let (result, withheld) = await PrivateContextPolicy.track {
                    await AgentToolRegistry.shared.dispatch(
                        name: name, arguments: args, context: context(.anthropic))
                }
                #expect(
                    result?.output == PrivateContextPolicy.withheldToolResult,
                    "\(name) \(args) is withheld")
                #expect(withheld, "\(name) marks the turn withheld")
            }
        }
    }

    @Test func privateReadsPassForLocalAndForCloudWhenOn() async {
        for (on, provider) in [(false, AIProvider.ollama), (false, .onDevice), (true, .anthropic)] {
            await withSharing(on) {
                for (name, args) in Self.privateCalls {
                    let (result, carried) = PrivateContextPolicy.trackSync {
                        PrivateContextPolicy.toolGate(
                            toolName: name, arguments: args, provider: provider)
                    }
                    #expect(result == nil, "\(name) \(args) runs for \(provider), switch \(on)")
                    #expect(carried, "\(name) marks the turn as carrying private context")
                }
            }
        }
    }

    @Test func realToolRunsForLocalProvider() async {
        await withSharing(false) {
            let result = await AgentToolRegistry.shared.dispatch(
                name: "read_selection", arguments: [:], context: context(.ollama))
            #expect(result != nil)
            #expect(result?.output != PrivateContextPolicy.withheldToolResult)
        }
    }

    @Test func nonPrivateAndWriteCallsAreNeverGated() async {
        await withSharing(false) {
            for (name, args) in [
                ("read_file", [String: Any]()),
                ("run_capability", ["capability_id": "mail.send"]),
                ("run_capability", ["capability_id": "calendar.create"]),
                ("run_capability", ["capability_id": "contacts.create"]),
                ("run_capability", ["capability_id": "finder.fileInfo"]),
            ] {
                #expect(
                    PrivateContextPolicy.toolGate(
                        toolName: name, arguments: args, provider: .anthropic) == nil,
                    "\(name) \(args)")
            }
            // No model on the other end (MCP clients, repair passes): consent.
            #expect(
                PrivateContextPolicy.toolGate(
                    toolName: "read_selection", arguments: [:], provider: nil) == nil)
        }
    }

    // MARK: - Gate 6

    private func history() -> [ChatMessage] {
        [
            ChatMessage(role: .user, content: "plain question"),
            ChatMessage(role: .assistant, content: "plain answer"),
            ChatMessage(role: .user, content: "summarize my selection"),
            ChatMessage(role: .assistant, content: "SECRET-SUMMARY", usedPrivateContext: true),
            ChatMessage(role: .user, content: "thanks"),
        ]
    }

    @Test func historySkipsPrivateTurnsForCloudWhenOff() async {
        await withSharing(false) {
            let fitted = ChatHistoryBudget.fit(history(), provider: .anthropic)
            let text = fitted.map(\.content).joined(separator: "|")
            #expect(!text.contains("SECRET-SUMMARY"))
            #expect(!text.contains("summarize my selection"))
            #expect(text.contains("plain answer") && text.contains("thanks"))
        }
    }

    @Test func historyKeepsPrivateTurnsForLocalAndWhenOn() async {
        for (on, provider) in [(false, AIProvider.ollama), (true, .anthropic)] {
            await withSharing(on) {
                let text = ChatHistoryBudget.fit(history(), provider: provider)
                    .map(\.content).joined(separator: "|")
                #expect(text.contains("SECRET-SUMMARY"), "\(provider), switch \(on)")
                #expect(text.contains("summarize my selection"))
            }
        }
    }
}

extension PrivateContextPolicy {
    /// Test helper: `track` for a synchronous body.
    static func trackSync<T>(_ body: () -> T) -> (T, Bool) {
        let recorder = WithheldRecorder()
        let value = $recorder.withValue(recorder) { body() }
        return (value, recorder.carried)
    }
}
