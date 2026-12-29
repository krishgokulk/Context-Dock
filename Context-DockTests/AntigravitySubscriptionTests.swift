import Foundation
import Testing
@testable import Context_Dock

@MainActor
struct AntigravitySubscriptionTests {
    @Test func subscriptionDispatchNeverRequiresAnHTTPConfiguration() throws {
        let provider = try #require(AIProvider(rawValue: "antigravitySubscription"))
        #expect(AIProviderRouter.localProviders.contains(provider))
        #expect(provider.isSubscriptionCLI)
        #expect(!provider.requiresAPIKey)
        #expect(!provider.requiresEndpoint)
        #expect(!provider.supportsNativeTools)
        #expect(provider.capabilityProfile == .answerOnly)
        #expect(provider.supportTier == .bridge)
        #expect(provider.isSelectable)
        #expect(!AISafetyPolicy.shared.isLocal(provider))
        #expect(!AIProviderRouter.shared.capabilities(for: provider).runsLocally)
    }

    @Test func subscriptionCannotInheritAPIOrHostRouting() {
        let env = AntigravityCLIService.subscriptionEnvironment(from: [
            "GEMINI_API_KEY": "secret",
            "GOOGLE_API_KEY": "secret",
            "GOOGLE_GENAI_USE_VERTEXAI": "1",
            "AGY_API_KEY": "secret",
            "OPENAI_API_KEY": "secret",
            "OPENAI_BASE_URL": "https://proxy.invalid",
            "ANTHROPIC_API_KEY": "secret",
            "CLAUDECODE": "1",
            "CLAUDE_CODE_ENTRYPOINT": "cli",
            "PATH": "/usr/bin",
        ])
        #expect(env["GEMINI_API_KEY"] == nil)
        #expect(env["GOOGLE_API_KEY"] == nil)
        #expect(env["GOOGLE_GENAI_USE_VERTEXAI"] == nil)
        #expect(env["AGY_API_KEY"] == nil)
        #expect(env["OPENAI_API_KEY"] == nil)
        #expect(env["OPENAI_BASE_URL"] == nil)
        #expect(env["ANTHROPIC_API_KEY"] == nil)
        #expect(env["CLAUDECODE"] == nil)
        #expect(env["CLAUDE_CODE_ENTRYPOINT"] == nil)
        #expect(env["PATH"] == "/usr/bin")
    }

    @Test func subscriptionArgumentsSandboxAndAttachPromptSafely() {
        let args = AntigravityCLIService.subscriptionArguments(
            prompt: "--not-a-flag hello", model: "gemini-4-neon-high", timeoutSeconds: 45)
        #expect(args.contains("--output-format"))
        #expect(args.contains("stream-json"))
        #expect(args.contains("--disable-slash-commands"))
        #expect(args.contains("--sandbox"))
        #expect(!args.contains("--dangerously-skip-permissions"))
        #expect(args.contains("--print-timeout"))
        #expect(args.contains("45s"))
        #expect(args.contains("--model"))
        #expect(args.contains("gemini-4-neon-high"))
        #expect(args.last == "--print=--not-a-flag hello")

        let noModelArgs = AntigravityCLIService.subscriptionArguments(prompt: "hi", model: nil)
        #expect(!noModelArgs.contains("--model"))
        #expect(noModelArgs.last == "--print=hi")
    }

    @Test func modelsCatalogParsesTabSeparatedModelsAndRejectsSignedOut() throws {
        let output = """
            Fetching available models...
            gemini-4-neon-high\tGemini 4 Neon (High)
            claude-opus-5-5-high\tClaude Opus 5.5 (High)
            gemini-4-neon-high\tDuplicate Ignored
            """
        let models = try AntigravityCLIService.parseModels(output: output, status: 0)
        #expect(models.count == 2)
        #expect(models[0] == .init(id: "gemini-4-neon-high", name: "Gemini 4 Neon (High)", isDefault: true))
        #expect(models[1] == .init(id: "claude-opus-5-5-high", name: "Claude Opus 5.5 (High)", isDefault: false))

        #expect(throws: AntigravityCLIService.Failure.signInRequired) {
            try AntigravityCLIService.parseModels(output: "Error: not logged in. Please sign in.", status: 1)
        }
        #expect(throws: AntigravityCLIService.Failure.catalogUnavailable) {
            try AntigravityCLIService.parseModels(output: "Fetching available models...\n", status: 0)
        }
    }

    @Test func streamParserExtractsDeltasCompletionAndErrors() throws {
        let deltaLine = #"{"event":"step_update","step_update":{"step_index":2,"state":"ACTIVE","step_type":"agent_response","text_delta":"Hello"}}"#
        let resultLine = #"{"event":"result","result":{"status":"SUCCESS","response":"Hello world\n"}}"#
        let errorLine = #"{"event":"result","result":{"status":"ERROR","error":"Usage limit reached"}}"#
        let authLine = #"{"event":"result","result":{"status":"ERROR","error":"Unauthenticated: please sign in"}}"#

        #expect(AntigravityCLIService.parse(streamLine: deltaLine) == .delta("Hello"))
        #expect(AntigravityCLIService.parse(streamLine: resultLine) == .completed("Hello world"))
        #expect(AntigravityCLIService.parse(streamLine: errorLine) == .failure("Usage limit reached"))

        // Incomplete stream without result event must throw.
        #expect(throws: (any Error).self) {
            try AntigravityCLIService.subscriptionAnswer(transcript: deltaLine, status: 0)
        }
        // Complete turn returns trimmed response.
        #expect(try AntigravityCLIService.subscriptionAnswer(
            transcript: deltaLine + "\n" + resultLine, status: 0) == "Hello world")
        // Non-zero exit must throw even with a result line.
        #expect(throws: (any Error).self) {
            try AntigravityCLIService.subscriptionAnswer(
                transcript: deltaLine + "\n" + resultLine, status: 1)
        }
        // Error result throws failure.
        #expect(throws: AntigravityCLIService.Failure.failed("Usage limit reached")) {
            try AntigravityCLIService.subscriptionAnswer(transcript: errorLine, status: 1)
        }
        // Auth error maps to signInRequired.
        #expect(throws: AntigravityCLIService.Failure.signInRequired) {
            try AntigravityCLIService.subscriptionAnswer(transcript: authLine, status: 1)
        }
    }

    @Test func emptySuccessWithDeniedActionsReportsToolDenialAndLogsSummary() throws {
        let suite = "AntigravityEmptySuccess-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: DoraXTurnLog.enabledKey)
        let logURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("agy-empty-\(UUID().uuidString).log")
        defer { try? FileManager.default.removeItem(at: logURL) }
        let sink = DoraXTurnLog.Sink(defaults: defaults, fileURL: logURL)

        let transcript = [
            #"{"event":"init","init":{"cwd":"/tmp/secret-prompt-free"}}"#,
            #"{"event":"step_update","step_update":{"step_index":0,"state":"DONE","step_type":"user_input"}}"#,
            #"{"event":"step_update","step_update":{"step_index":1,"state":"DONE","step_type":"agent_response"}}"#,
            #"{"event":"step_update","step_update":{"step_index":2,"state":"ERROR","step_type":"tool","tool_name":"call_mcp_tool"}}"#,
            #"{"event":"result","result":{"status":"SUCCESS","response":"","denied_actions":[{"action":"mcp","display_name":"McpTool"}]}}"#,
        ].joined(separator: "\n")

        #expect(throws: AntigravityCLIService.Failure.failed(
            "Antigravity tried to use a tool (mcp) that headless mode could not approve, so it returned no answer."
        )) {
            try AntigravityCLIService.subscriptionAnswer(
                transcript: transcript,
                stderr: "agy: no output produced — a tool required the \"mcp\" permission.",
                status: 0,
                turnLogSink: sink)
        }
        sink.flush()
        let logged = try String(contentsOf: logURL, encoding: .utf8)
        #expect(logged.contains("antigravity empty answer"))
        #expect(logged.contains("completed=0 streamed=0 finalRaw=0 final=0"))
        #expect(logged.contains("events=[init,step_update:user_input,step_update:agent_response,step_update:tool,result]"))
        #expect(logged.contains("denied=[mcp]"))
        #expect(!logged.contains("secret-prompt-free"))
    }

    @Test func emptySuccessAfterNoiseStrippingReportsFilteredOutput() throws {
        let suite = "AntigravityStrippedNoise-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: DoraXTurnLog.enabledKey)
        let logURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("agy-noise-\(UUID().uuidString).log")
        defer { try? FileManager.default.removeItem(at: logURL) }
        let sink = DoraXTurnLog.Sink(defaults: defaults, fileURL: logURL)

        let noise = "<claude-mem-context>plugin diagnostic only</claude-mem-context>"
        let transcript = """
            {"event":"result","result":{"status":"SUCCESS","response":"\(noise)"}}
            """
        #expect(throws: AntigravityCLIService.Failure.failed(
            "Antigravity returned only filtered plugin output."
        )) {
            try AntigravityCLIService.subscriptionAnswer(
                transcript: transcript, status: 0, turnLogSink: sink)
        }
        sink.flush()
        let logged = try String(contentsOf: logURL, encoding: .utf8)
        #expect(logged.contains("completed=\(noise.count) streamed=0 finalRaw=\(noise.count) final=0"))
        #expect(logged.contains("denied=[]"))
        #expect(!logged.contains("plugin diagnostic only"))
    }

    @Test func emptySuccessWithoutDeniedActionsFallsBackToStderrOrGeneric() throws {
        let transcript = #"{"event":"result","result":{"status":"SUCCESS","response":""}}"#
        #expect(throws: AntigravityCLIService.Failure.failed("agy exited without output")) {
            try AntigravityCLIService.subscriptionAnswer(
                transcript: transcript, stderr: "agy exited without output", status: 0)
        }
        #expect(throws: AntigravityCLIService.Failure.failed("Antigravity returned an empty answer.")) {
            try AntigravityCLIService.subscriptionAnswer(transcript: transcript, status: 0)
        }
    }

    @Test func subscriptionPromptPrependsHeadlessTextOnlyInstruction() {
        let withSystem = AntigravityCLIService.subscriptionPrompt(
            systemPrompt: "You are DoraX.",
            userTurn: "open a tab")
        #expect(withSystem.hasPrefix(AntigravityCLIService.headlessTextOnlyInstruction))
        #expect(withSystem.contains("Do NOT call any MCP tools"))
        #expect(withSystem.contains("You are DoraX.\n\nopen a tab"))

        let withoutSystem = AntigravityCLIService.subscriptionPrompt(
            systemPrompt: "   \n ",
            userTurn: "open a tab")
        #expect(withoutSystem == AntigravityCLIService.headlessTextOnlyInstruction + "\n\nopen a tab")
    }

    @Test func settingsSearchFindsAntigravityUnderAskAndProviders() {
        #expect(SettingsSearch.matches("settings antigravity").contains(.aiProviders))
        #expect(SettingsSearch.matches("agy").contains(.aiProviders))
    }
}
