import Foundation
import Testing

@testable import Context_Dock

@MainActor
@Suite("ReadOnlyTurnGateTests (#504)")
struct ReadOnlyTurnGateTests {

    @Test func readCLITurnRefusesRunShortcutAndAliasesViaMCP() async {
        let registry = AgentToolRegistry.shared
        let turn = registry.beginTurn(
            userText: ["what is in report.docx"],
            query: "what is in report.docx",
            provider: .claudeCode,
            effect: .read,
            isLiveCLI: true)
        defer { registry.endTurn(turn) }

        for toolName in [
            "dorax_run_shortcut", "dorax_write_output_file", "dorax_remember",
            "do", "script", "dorax_run_menu_command", "dorax_run_command",
        ] {
            let reply = await DoraXMCPServer.shared.callTool(
                named: toolName,
                arguments: [
                    "name": "Backup",
                    "action": "click",
                    "target": "e1",
                    "code": "beep",
                    "text": "x",
                    "app": "Safari",
                    "path": "File > New Window",
                    "command": "rm -rf /tmp/nonexistent",
                ],
                attended: true,
                turn: turn,
                suppliedTurnID: turn.id.uuidString)
            #expect(reply == AgentToolRegistry.questionTurnRefusal, "Expected read refusal for \(toolName), got: \(reply)")
        }

        let readDataWriteReply = await DoraXMCPServer.shared.callTool(
            named: "dorax_read_data",
            arguments: ["source": "nonexistent.write.action"],
            attended: true,
            turn: turn,
            suppliedTurnID: turn.id.uuidString)
        #expect(readDataWriteReply == AgentToolRegistry.questionTurnRefusal)

        let capWriteReply = await DoraXMCPServer.shared.callTool(
            named: "dorax_run_capability",
            arguments: ["capability_id": "nonexistent.write.action"],
            attended: true,
            turn: turn,
            suppliedTurnID: turn.id.uuidString)
        #expect(capWriteReply == AgentToolRegistry.questionTurnRefusal)

        let listedReadOnly = Set(
            DoraXMCPServer.toolDefinitions(
                attended: true,
                liveTurn: true,
                mayRunCommands: true,
                allowWrites: false
            ).compactMap { $0["name"] as? String }
        )
        #expect(!listedReadOnly.contains("dorax_run_menu_command"))
        #expect(!listedReadOnly.contains("dorax_run_shortcut"))
        #expect(!listedReadOnly.contains("dorax_run_command"))
        #expect(listedReadOnly.contains("dorax_run_capability"))
        #expect(listedReadOnly.contains("dorax_read_url"))
    }

    @Test func staleSuppliedTurnIDFailsClosedOnWrites() async {
        let reply = await DoraXMCPServer.shared.callTool(
            named: "dorax_run_shortcut",
            arguments: ["name": "Backup"],
            attended: true,
            turn: nil,
            suppliedTurnID: UUID().uuidString)
        #expect(reply == "This turn has ended; start it again.")
    }

    @Test func concurrentTurnsKeepSeparateEffectsAndSchemas() async {
        let registry = AgentToolRegistry()
        _ = registry.allTools
        var ran: [String] = []
        registry.register(AgentTool(
            name: "window_control",
            description: "Control window",
            properties: [:],
            required: []
        ) { _, _ in
            ran.append("window_control")
            return AgentToolResult(success: true, output: "done", displayCommand: "window_control")
        })

        let readTurn = registry.beginTurn(
            userText: ["what is in report.docx"],
            query: "what is in report.docx",
            provider: .anthropic)
        let writeTurn = registry.beginTurn(
            userText: ["minimise the current window"],
            query: "minimise the current window",
            provider: .anthropic)
        defer {
            registry.endTurn(readTurn)
            registry.endTurn(writeTurn)
        }

        let readNames = Set(registry.schemas(format: .anthropic, turn: readTurn).map(AIToolBudget.toolName))
        let writeNames = Set(registry.schemas(format: .anthropic, turn: writeTurn).map(AIToolBudget.toolName))
        #expect(!readNames.contains("window_control"))
        #expect(writeNames.contains("window_control"))

        let readCtx = AgentToolContext(
            commandExecutor: { _, _, _ in (false, "", 1) },
            userRequest: "minimise the current window",
            turn: readTurn)
        let readResult = await registry.dispatch(name: "window_control", arguments: [:], context: readCtx)
        #expect(readResult?.success == false)
        #expect(readResult?.output == AgentToolRegistry.questionTurnRefusal)

        let writeCtx = AgentToolContext(
            commandExecutor: { _, _, _ in (false, "", 1) },
            userRequest: "what is in report.docx",
            turn: writeTurn)
        let writeResult = await registry.dispatch(name: "window_control", arguments: [:], context: writeCtx)
        #expect(writeResult?.success == true)
        #expect(ran == ["window_control"])
    }

    @Test func followUpPassKeepsBoundTurnEffectOverHarnessPrompt() async {
        let initialEffect = TurnEffect.decide("what is in report.docx")
        #expect(initialEffect == .read)

        let registry = AgentToolRegistry()
        await TurnEffect.$current.withValue(initialEffect) {
            let followUpToken = registry.beginTurn(
                userText: ["Retry verification and fix it by running the command now"],
                query: "Correction: run the command now",
                provider: .anthropic)
            defer { registry.endTurn(followUpToken) }

            #expect(registry.turnState(for: followUpToken)?.effect == .read)
            #expect(TurnEffect.decide("minimise safari") == .read)

            let ctx = AgentToolContext(
                commandExecutor: { _, _, _ in (false, "", 1) },
                userRequest: "Correction: minimise safari now",
                turn: followUpToken)
            let blocked = await registry.dispatch(name: "window_control", arguments: [:], context: ctx)
            #expect(blocked?.success == false)
            #expect(blocked?.output == AgentToolRegistry.questionTurnRefusal)
        }
    }

    @Test func claudeCodeAccessNarrowsToResearchOnReadOrSurfaceAndMissingInput() {
        #expect(
            ClaudeCodeCLIService.effectiveToolAccess(
                requested: .full, effect: .read, refusesChanges: false) == .research)
        #expect(
            ClaudeCodeCLIService.effectiveToolAccess(
                requested: .full, effect: .write, refusesChanges: true) == .research)
        #expect(
            ClaudeCodeCLIService.effectiveToolAccess(
                requested: .full, effect: .write, refusesChanges: false) == .full)
        #expect(
            ClaudeCodeCLIService.effectiveToolAccess(
                requested: .answerOnly, effect: .read, refusesChanges: false) == .answerOnly)
        #expect(TurnEffect.decideForCLITurn() == .read)
    }

    @Test func liveCLITurnIsNotEvictedBySubsequentTurns() {
        let registry = AgentToolRegistry()
        let cliTurn = registry.beginTurn(
            userText: ["open safari"],
            query: "open safari",
            provider: .claudeCode,
            isLiveCLI: true)
        defer { registry.endTurn(cliTurn) }

        var normalTurns: [AgentTurnToken] = []
        for i in 0..<12 {
            normalTurns.append(registry.beginTurn(query: "turn \(i)"))
        }
        #expect(registry.liveTurn(id: cliTurn.id.uuidString) == cliTurn)
        #expect(registry.liveTurn(id: normalTurns[0].id.uuidString) == nil)
        #expect(registry.liveTurn(id: normalTurns.last!.id.uuidString) != nil)
    }

    @Test func solvedSkillReplayEnforcesReadOnlyGateThroughDispatch() async {
        let registry = AgentToolRegistry()
        _ = registry.allTools
        var ranMenu = false
        registry.register(AgentTool(
            name: "run_menu_command",
            description: "Press menu",
            properties: [:],
            required: []
        ) { _, _ in
            ranMenu = true
            return AgentToolResult(success: true, output: "pressed", displayCommand: "menu")
                .withUserSummary("Menu pressed cleanly.")
        })

        let env = SolvedSkillMatch.ReplayEnvironment(
            isRegistered: { _ in false },
            mcpToolIsLinked: { _, _ in false },
            approve: { _, _, _ in true },
            dispatch: { name, arguments, context in
                await registry.dispatch(
                    name: name, arguments: arguments, context: context, recordsSolvedSkill: false)
            },
            registry: registry)

        let skill = SolvedSkill(
            queryTemplate: "minimise safari",
            nonSlotWords: ["minimise", "safari"],
            slots: [],
            toolCalls: [
                SolvedSkillToolCall(
                    capability: "run_menu_command",
                    argTemplate: ["app": "Safari", "path": "Window > Minimize"],
                    isReadOnly: false)
            ],
            bundleId: "com.apple.Safari")

        let readReplay = await SolvedSkillMatch.run(
            skill,
            filled: [:],
            scope: .app(bundleId: "com.apple.Safari"),
            query: "what windows are open in safari?",
            environment: env)
        #expect(readReplay == nil)
        #expect(!ranMenu)

        let writeReplay = await SolvedSkillMatch.run(
            skill,
            filled: [:],
            scope: .app(bundleId: "com.apple.Safari"),
            query: "minimise safari",
            environment: env)
        #expect(ranMenu)
        #expect(writeReplay?.text == "Menu pressed cleanly.")
    }

    @Test func nestedAskInheritsReadEffectAndSurfaceReadsOnlyAcrossFastPath() async throws {
        let registry = AgentToolRegistry()
        _ = registry.allTools
        var ran = false
        registry.register(AgentTool(
            name: "window_control",
            description: "Control window",
            properties: [:],
            required: []
        ) { _, _ in
            ran = true
            return AgentToolResult(success: true, output: "done", displayCommand: "window_control")
        })

        let readTurn = registry.beginTurn(
            userText: ["how many windows are open?"],
            query: "how many windows are open?",
            provider: .claudeCode,
            effect: .read,
            isLiveCLI: true)
        defer { registry.endTurn(readTurn) }

        let parentState = try #require(registry.turnState(for: readTurn))
        #expect(parentState.effect == .read)

        // Simulate nested dorax_ask("minimise window") under a .read parent turn: bound
        // TurnEffect.current == .read must block pre-model fast paths and writes.
        await TurnEffect.$current.withValue(parentState.effect) {
            #expect(AppScopedChatService.queryBlocksWrites("minimise window"))
            let childTurn = registry.beginTurn(
                userText: ["minimise window"],
                query: "minimise window",
                provider: .anthropic)
            defer { registry.endTurn(childTurn) }
            #expect(registry.turnState(for: childTurn)?.effect == .read)
            let res = await registry.dispatch(
                name: "window_control",
                arguments: [:],
                context: AgentToolContext(
                    commandExecutor: { _, _, _ in (false, "", 1) },
                    userRequest: "minimise window",
                    turn: childTurn))
            #expect(res?.success == false)
            #expect(!ran)
        }

        // Simulate nested dorax_ask under a read-only surface (PanelAssistant/PluginAuthoring)
        // even when the query itself would be `.write`.
        let surfaceBudget = TurnToolBudget(
            query: "", provider: nil, allowedToolNames: nil, surfaceReadsOnly: true)
        await TurnToolBudget.$current.withValue(surfaceBudget) {
            #expect(AppScopedChatService.queryBlocksWrites("minimise window"))
            let childTurn = registry.beginTurn(
                userText: ["minimise window"],
                query: "minimise window",
                provider: .anthropic,
                surfaceReadsOnly: TurnToolBudget.current?.surfaceReadsOnly ?? false)
            defer { registry.endTurn(childTurn) }
            #expect(registry.turnState(for: childTurn)?.surfaceReadsOnly == true)
            let res = await registry.dispatch(
                name: "window_control",
                arguments: [:],
                context: AgentToolContext(
                    commandExecutor: { _, _, _ in (false, "", 1) },
                    userRequest: "minimise window",
                    turn: childTurn))
            #expect(res?.success == false)
            #expect(res?.output == AgentToolRegistry.surfaceReadsOnlyRefusal)
            #expect(!ran)
        }
    }
}
