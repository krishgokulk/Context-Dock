import Foundation
import Testing

@testable import Context_Dock

@MainActor
struct TaskRunBudgetTests {

    private struct MockAdapter: ToolLoopAdapter {
        let toolFormat: AgentToolRegistry.SchemaFormat = .anthropic
        let provider: AIProvider = .anthropic
        let model: String = "claude-test"
        let onSend: @Sendable () async throws -> ToolRoundOutput

        func buildMessages(
            contextPrompt: String,
            message: String,
            history: [ChatMessage],
            imageAttachments: [URL],
            recorder: TurnRecorder?
        ) -> [[String: Any]] {
            [["role": "user", "content": message]]
        }

        func buildBody(
            messages: [[String: Any]],
            tools: [[String: Any]],
            contextPrompt: String
        ) -> [String: Any] {
            ["messages": messages]
        }

        func sendRound(body: [String: Any]) async throws -> ToolRoundOutput {
            try await onSend()
        }

        func streamRound(
            body: [String: Any],
            onEvent: @escaping @Sendable (AIProviderStreamEvent) -> Void
        ) async throws -> ToolRoundOutput {
            try await onSend()
        }

        func appendToolResults(
            to messages: [[String: Any]],
            calls: [NormalizedToolCall],
            results: [(success: Bool, output: String, exitCode: Int32?)]
        ) -> [[String: Any]] {
            messages
        }

        func recordUsage(round: ToolRoundOutput) {}
        func noteRound(
            _ recorder: TurnRecorder?,
            round: ToolRoundOutput,
            roundStarted: ContinuousClock.Instant
        ) {}
    }

    @Test func hungToolThatNeverYieldsIsAbandonedAtWallClockDeadline() async throws {
        let outcome: TurnDeadlineOutcome<String> = try await TaskRunStore.shared.track(
            request: "hung tool test",
            provider: "anthropic",
            resumedFrom: nil,
            maxToolCalls: 5,
            maxWallClockSeconds: 1,
            maxTokens: 200_000,
            wallClockLimit: .milliseconds(100)
        ) {
            try await TaskRunStore.runWithBudgetDeadline(label: "never_yields") {
                await withCheckedContinuation { (_: CheckedContinuation<String, Never>) in
                    // Intentionally never resumed to simulate a hung MCP/tool continuation.
                }
            }
        }
        guard case .timedOut = outcome else {
            Issue.record("Expected .timedOut for hung tool, got \(outcome)")
            return
        }
    }

    @Test func approvalCardPauseDoesNotCountAgainstWallClock() async throws {
        try await TaskRunStore.shared.track(
            request: "approval pause test",
            provider: "anthropic",
            resumedFrom: nil,
            maxToolCalls: 5,
            maxWallClockSeconds: 1,
            maxTokens: 200_000,
            wallClockLimit: .milliseconds(150)
        ) {
            TaskRunStore.shared.pauseClock()
            // Wait longer than the 150ms budget while paused.
            try await Task.sleep(for: .milliseconds(250))
            TaskRunStore.shared.resumeClock()
            #expect(TaskRunStore.shared.wallClockExceededMessage() == nil)
        }
    }

    @Test func approvalCenterPausesAndResumesRunClock() async throws {
        let approved = try await TaskRunStore.shared.track(
            request: "approval center pause test",
            provider: "anthropic",
            resumedFrom: nil,
            maxToolCalls: 5,
            maxWallClockSeconds: 5,
            maxTokens: 200_000
        ) {
            let approvalTask = Task {
                await AICapabilityApprovalCenter.shared.requestApprovalForOutbound(
                    plan: AIActionPlan(
                        capability: "test.pause",
                        input: [:],
                        explanation: "Test approval pause"))
            }
            for _ in 0..<40 {
                if TaskRunStore.shared.remainingWallClock()?.isPaused == true,
                   AICapabilityApprovalCenter.shared.pending != nil
                {
                    break
                }
                try await Task.sleep(for: .milliseconds(25))
            }
            #expect(TaskRunStore.shared.remainingWallClock()?.isPaused == true)
            AICapabilityApprovalCenter.shared.approve()
            let result = await approvalTask.value
            #expect(TaskRunStore.shared.remainingWallClock()?.isPaused == false)
            return result
        }
        #expect(approved)
    }

    @Test func cliMcpCallCountsAgainstItsTurnsRun() async throws {
        try await TaskRunStore.shared.track(
            request: "cli mcp budget test",
            provider: "claudeCode",
            resumedFrom: nil,
            maxToolCalls: 2,
            maxWallClockSeconds: 120,
            maxTokens: 0
        ) {
            let turn = AgentToolRegistry.shared.beginTurn(userText: ["list capabilities"])
            defer { AgentToolRegistry.shared.endTurn(turn) }

            // Simulate MCP server calls arriving outside TaskRunStore.activeRunID.
            let first = await Task.detached {
                await DoraXMCPServer.shared.callTool(
                    named: "dorax_list_capabilities",
                    arguments: [:],
                    attended: false,
                    turn: turn)
            }.value
            #expect(!first.contains("Tool budget reached"))

            let second = await Task.detached {
                await DoraXMCPServer.shared.callTool(
                    named: "dorax_list_capabilities",
                    arguments: [:],
                    attended: false,
                    turn: turn)
            }.value
            #expect(!second.contains("Tool budget reached"))

            let third = await Task.detached {
                await DoraXMCPServer.shared.callTool(
                    named: "dorax_list_capabilities",
                    arguments: [:],
                    attended: false,
                    turn: turn)
            }.value
            #expect(third.contains("Tool budget reached (2 calls)"))
            #expect(TaskRunStore.shared.currentBudget()?.usedToolCalls == 2)
        }
    }

    @Test func providerRoundPastWallClockStopsWithVisibleReasonAndTrace() async throws {
        let suite = "TaskRunBudgetTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.set(true, forKey: DoraXTurnLog.enabledKey)
        let logURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("budget-wall-\(UUID().uuidString).log")
        let sink = DoraXTurnLog.Sink(defaults: defaults, fileURL: logURL)
        defer {
            try? FileManager.default.removeItem(at: logURL)
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        }

        let adapter = MockAdapter {
            try await Task.sleep(for: .seconds(5))
            return ToolRoundOutput(
                outcome: .finalText("late answer"),
                usage: nil,
                finishReasons: ["end_turn"],
                streamed: false,
                assistantTurnDict: [:])
        }

        let (response, _) = try await TurnRecorder.run(provider: "anthropic", sink: sink) {
            try await TaskRunStore.shared.track(
                request: "slow round",
                provider: "anthropic",
                resumedFrom: nil,
                maxToolCalls: 5,
                maxWallClockSeconds: 1,
                maxTokens: 200_000,
                wallClockLimit: .milliseconds(120)
            ) {
                try await AIProviderService.shared.runToolLoop(
                    adapter: adapter,
                    message: "hello",
                    contextPrompt: "sys",
                    history: [],
                    commandExecutor: { _, _, _ in (false, "", 1) },
                    customTools: [],
                    maxIterations: 4,
                    imageAttachments: [],
                    userContext: .none,
                    chatScope: nil,
                    grantedApps: [:],
                    simulateAllTools: true,
                    onStream: nil,
                    onStatus: nil)
            }
        }

        #expect(response.contains("time limit reached"))
        #expect(!response.contains("late answer"))

        sink.flush()
        let log = try String(contentsOf: logURL, encoding: .utf8)
        let trace = try #require(TurnTraceReport.traces(inLog: log).first)
        #expect(trace.stopReason == "wall_clock")
        #expect(trace.wallClockLimitSeconds == 1)
        #expect(trace.tokenLimit == 200_000)
    }

    @Test func tokenCapStopsLoopWithVisibleReasonAndTrace() async throws {
        let suite = "TaskRunBudgetTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.set(true, forKey: DoraXTurnLog.enabledKey)
        let logURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("budget-tokens-\(UUID().uuidString).log")
        let sink = DoraXTurnLog.Sink(defaults: defaults, fileURL: logURL)
        defer {
            try? FileManager.default.removeItem(at: logURL)
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        }

        let adapter = MockAdapter {
            ToolRoundOutput(
                outcome: .toolCalls([NormalizedToolCall(id: "1", name: "find_capability", arguments: [:])]),
                usage: ToolRoundUsage(
                    inputTokens: 150, cacheReadTokens: nil, cacheWriteTokens: nil, outputTokens: 100),
                finishReasons: ["tool_use"],
                streamed: false,
                assistantTurnDict: ["role": "assistant", "content": []])
        }

        let (response, _) = try await TurnRecorder.run(provider: "anthropic", sink: sink) {
            try await TaskRunStore.shared.track(
                request: "token cap",
                provider: "anthropic",
                resumedFrom: nil,
                maxToolCalls: 5,
                maxWallClockSeconds: 120,
                maxTokens: 200
            ) {
                try await AIProviderService.shared.runToolLoop(
                    adapter: adapter,
                    message: "hello",
                    contextPrompt: "sys",
                    history: [],
                    commandExecutor: { _, _, _ in (false, "", 1) },
                    customTools: [],
                    maxIterations: 4,
                    imageAttachments: [],
                    userContext: .none,
                    chatScope: nil,
                    grantedApps: [:],
                    simulateAllTools: true,
                    onStream: nil,
                    onStatus: nil)
            }
        }

        #expect(response.contains("token limit reached"))
        sink.flush()
        let log = try String(contentsOf: logURL, encoding: .utf8)
        let trace = try #require(TurnTraceReport.traces(inLog: log).first)
        #expect(trace.stopReason == "token_limit")
        #expect(trace.tokenLimit == 200)
    }

    @Test func onlyApiProvidersEnforceTokenCap() {
        #expect(AIProvider.anthropic.enforcesTurnTokenCap)
        #expect(AIProvider.openAI.enforcesTurnTokenCap)
        #expect(AIProvider.googleGemini.enforcesTurnTokenCap)
        #expect(!AIProvider.claudeCode.enforcesTurnTokenCap)
        #expect(!AIProvider.chatGPTSubscription.enforcesTurnTokenCap)
        #expect(!AIProvider.antigravitySubscription.enforcesTurnTokenCap)
        #expect(!AIProvider.ollama.enforcesTurnTokenCap)
        #expect(!AIProvider.onDevice.enforcesTurnTokenCap)
    }
}
