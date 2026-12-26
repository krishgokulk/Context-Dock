import Foundation
import Testing

@testable import Context_Dock

@MainActor
@Suite("No-native-tools turn log and typed-invocation envelope (#56)")
struct ToolLessTypedInvocationTests {

    @Test func turnPreparedLogClarifiesNoNativeTools() {
        let allowed: Set<String> = [
            "find_capability", "run_adapter_action", "run_capability",
            "run_mcp_tool", "verify_outcome",
        ]

        let toolLessLine = AgentToolRegistry.turnPreparedLogLine(
            provider: .claudeCode,
            allowedToolNames: allowed,
            surfaceReadsOnly: false,
            effect: .read)
        #expect(toolLessLine.contains("provider=claudeCode"))
        #expect(toolLessLine.contains("nativeTools=false"))
        #expect(toolLessLine.contains(
            "allowed=find_capability,run_adapter_action,run_capability,run_mcp_tool,verify_outcome (not sent: provider has no native tools)"
        ))

        let nativeLine = AgentToolRegistry.turnPreparedLogLine(
            provider: .anthropic,
            allowedToolNames: allowed,
            surfaceReadsOnly: false,
            effect: .read)
        #expect(nativeLine.contains("provider=anthropic"))
        #expect(nativeLine.contains("nativeTools=true"))
        #expect(!nativeLine.contains("not sent:"))
    }

    @Test func capabilityPromptDocumentsTypedInvocationEnvelopes() async {
        let prompt = await GeneralChatCapabilityHub.shared.capabilityPromptBlock(
            compact: false,
            query: "what did we discuss in Notes",
            scope: .general)

        #expect(prompt.contains(#"{"capability_call": {"capability": "<id>", "arguments": { … }}}"#))
        #expect(prompt.contains(#"{"mcp_call": {"app": "<bundleId>", "server": "<server>", "tool": "<tool>", "arguments": { … }}}"#))
        #expect(prompt.contains(#"{"app_chat_history": {"app": "<bundleId or app name>"}}"#))
    }

    @Test func documentedCapabilityEnvelopeParsesAndExecutesThroughHub() async throws {
        // 1. Prompt teaches the capability_call envelope.
        let prompt = await GeneralChatCapabilityHub.shared.capabilityPromptBlock(
            compact: false,
            query: "insert text",
            scope: .general)
        #expect(prompt.contains("capability_call"))

        // 2. Model emits a reply following that exact documented envelope.
        let emitted = #"{"capability_call":{"capability":"app.insertText","arguments":{"text":"hello"}}}"#

        // 3. Resolver parses the emitted envelope.
        let invocation = try #require(AITypedInvocationResolver.invocation(from: emitted))
        #expect(invocation.kind == .capability)
        #expect(invocation.capabilityID == "app.insertText")

        // 4. Hub executes it under a tool-less (.claudeCode) read-only turn and enforces the gate
        //    offline without mutating any app state.
        let registry = AgentToolRegistry.shared
        let turn = registry.beginTurn(
            userText: ["what is in this note"],
            query: "what is in this note",
            provider: .claudeCode,
            allowedToolNames: ["find_capability", "run_capability"],
            effect: .read)
        defer { registry.endTurn(turn) }

        let result = await GeneralChatCapabilityHub.shared.execute(
            emitted,
            scope: .general,
            turn: turn)
        #expect(result.handled)
        #expect(!result.success)
        #expect(result.label == "app.insertText refused")
        #expect(result.output == AgentToolRegistry.questionTurnRefusal)
    }

    @Test func documentedAppChatHistoryEnvelopeParsesAndExecutesOffline() async throws {
        let emitted = #"{"app_chat_history":{"app":"nonexistent.bundle.for.test56"}}"#
        let invocation = try #require(AITypedInvocationResolver.invocation(from: emitted))
        #expect(invocation.kind == .capability)
        #expect(invocation.capabilityID == "app.chatHistory.read")

        let registry = AgentToolRegistry.shared
        let turn = registry.beginTurn(
            userText: ["what did I ask that app"],
            query: "what did I ask that app",
            provider: .claudeCode,
            effect: .read)
        defer { registry.endTurn(turn) }

        let result = await GeneralChatCapabilityHub.shared.execute(
            emitted,
            scope: .general,
            turn: turn)
        #expect(result.handled)
        #expect(!result.output.isEmpty)
    }
}
