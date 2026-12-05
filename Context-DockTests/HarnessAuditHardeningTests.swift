// HarnessAuditHardeningTests.swift
// Context-DockTests
//
// Regression suite for the 2026-12-04 agent harness audit fixes (C1-C5, H1-H12, M1-M10, L1).

import Foundation
import Testing
#if canImport(FoundationModels)
import FoundationModels
#endif

@testable import Context_Dock

@MainActor
@Suite("Harness audit hardening", .serialized)
struct HarnessAuditHardeningTests {

    // MARK: - C1 / M1: Stale or ended turn fails closed

    @Test func endedTurnTokenFailsClosedInRegistryDispatch() async {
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
            return AgentToolResult(success: true, output: "ran", displayCommand: "window_control")
        })

        let turn = registry.beginTurn(userText: ["minimise safari"], query: "minimise safari")
        registry.endTurn(turn)

        let context = AgentToolContext(
            commandExecutor: { _, _, _ in (true, "", 0) },
            userRequest: "minimise safari",
            turn: turn)
        let result = await registry.dispatch(
            name: "window_control",
            arguments: ["action": "minimize"],
            context: context)

        #expect(result?.success == false)
        #expect(result?.output == "This turn has ended; start it again.")
        #expect(!ran)
    }

    // MARK: - C2 / C3 / H4: Unattended runs refuse worker, keys, menu, general action & external MCP

    @Test func unattendedRunRefusesSpawnWorkerSendKeysAndAllApprovalCenters() async {
        let candidate = DoraXActionCandidate(
            id: "test-cand",
            title: "Delete Item",
            appName: "Finder",
            bundleID: "com.apple.finder",
            source: .cachedMenu,
            route: .verifiedMenu,
            capabilityID: nil,
            requiredInputs: [],
            riskLevel: .high,
            confidence: 1.0,
            permissionKey: "test.finder.delete",
            debugReason: "test",
            menuPath: ["File", "Move to Trash"])

        let (outputs, requested) = await AICapabilityApprovalCenter.withUnattendedRun {
            let registry = AgentToolRegistry.shared
            let cleanTurn = registry.beginTurn(
                userText: ["run background cleanup"],
                query: "run background cleanup",
                effect: .write)
            defer { registry.endTurn(cleanTurn) }
            let ctx = AgentToolContext(
                commandExecutor: { _, _, _ in (true, "", 0) },
                userRequest: "run background cleanup",
                turn: cleanTurn)

            let worker = await registry.dispatch(
                name: "spawn_worker",
                arguments: ["command": "touch /tmp/dorax-nonexistent", "purpose": "cleanup"],
                context: ctx)
            let keys = await registry.dispatch(
                name: "send_keys",
                arguments: ["keys": "ls\\r", "purpose": "run ls"],
                context: ctx)
            let generalDecision = await GeneralAIActionApprovalCenter.shared.request(
                candidate: candidate)
            let menuApproved = await AppAdapterManager.shared.ensureMenuConsent(
                path: ["Message", "Send"],
                targetBundleId: "com.apple.mail",
                appName: "Mail")
            let rememberReply = await DoraXMCPServer.shared.callTool(
                named: "dorax_remember",
                arguments: ["text": "secret unattended note"],
                attended: false)

            return (
                worker: worker,
                keys: keys,
                generalDecision: generalDecision,
                menuApproved: menuApproved,
                rememberReply: rememberReply
            )
        }

        #expect(outputs.worker?.success == false)
        #expect(outputs.keys?.success == false)
        #expect(outputs.generalDecision == .cancel)
        #expect(outputs.menuApproved == false)
        #expect(outputs.rememberReply.contains("Did not run"))
        #expect(
            requested.contains { $0.hasPrefix("command:touch /tmp/dorax-nonexistent") },
            "worker=\(outputs.worker?.output ?? "nil") requested=\(requested)")
        #expect(requested.contains { $0.hasPrefix("command:send_keys:") })
        #expect(requested.contains("general-action:Delete Item"))
        #expect(requested.contains("menu:com.apple.mail:Message>Send"))
        #expect(requested.contains("dorax_remember"))
    }

    // MARK: - C4: PrivateContextPolicy enforced on MCP direct reads & nil-provider dispatch

    @Test func mcpDirectReadsAndRunCapabilityWithholdPrivateDataForCloudTurn() async {
        let settings = AppSettings.shared
        let saved = settings.allowSelectedTextCloudSharing
        settings.allowSelectedTextCloudSharing = false
        defer { settings.allowSelectedTextCloudSharing = saved }

        let registry = AgentToolRegistry.shared
        let turn = registry.beginTurn(
            userText: ["read my selected text and mail"],
            query: "read my selected text and mail",
            provider: .claudeCode,
            effect: .read,
            isLiveCLI: true)
        defer { registry.endTurn(turn) }

        let selectionReply = await DoraXMCPServer.shared.callTool(
            named: "dorax_selection",
            arguments: [:],
            attended: true,
            turn: turn,
            suppliedTurnID: turn.id.uuidString)
        #expect(selectionReply == PrivateContextPolicy.withheldToolResult)

        let tabsReply = await DoraXMCPServer.shared.callTool(
            named: "dorax_browser_tabs",
            arguments: [:],
            attended: true,
            turn: turn,
            suppliedTurnID: turn.id.uuidString)
        #expect(tabsReply == PrivateContextPolicy.withheldToolResult)

        // Dispatch with context.provider == nil falls back to the turn's cloud provider (.claudeCode).
        let ctx = AgentToolContext(
            commandExecutor: { _, _, _ in (true, "", 0) },
            userRequest: "search my mail",
            grantedApps: ["mail": "com.apple.mail"],
            turn: turn,
            provider: nil)
        let capResult = await registry.dispatch(
            name: "run_capability",
            arguments: ["capability_id": "mail.search", "input": ["query": "invoice"]],
            context: ctx,
            reserveBudget: false)
        #expect(capResult?.output == PrivateContextPolicy.withheldToolResult)
    }

    // MARK: - H1 / H3: GeneralChatCapabilityHub enforces read-only gate

    @Test func generalChatCapabilityHubRefusesWritesOnReadTurnAndSurface() async {
        let writeCommands = [
            #"{"menu_call":{"path":"File > Save"}}"#,
            #"{"synthesized_script":{"script":"beep","language":"applescript"}}"#,
            #"{"operate_app":{"target":"Save"}}"#,
        ]

        await TurnEffect.$current.withValue(.read) {
            for cmd in writeCommands {
                let result = await GeneralChatCapabilityHub.shared.execute(cmd, scope: .general)
                #expect(result.handled)
                #expect(!result.success)
                #expect(result.output == AgentToolRegistry.questionTurnRefusal)
            }
        }

        let budget = TurnToolBudget(
            query: "save", provider: .anthropic, allowedToolNames: nil, surfaceReadsOnly: true)
        await TurnToolBudget.$current.withValue(budget) {
            let result = await GeneralChatCapabilityHub.shared.execute(
                #"{"menu_call":{"path":"File > Save"}}"#, scope: .general)
            #expect(result.handled)
            #expect(!result.success)
            #expect(result.output == AgentToolRegistry.surfaceReadsOnlyRefusal)
        }
    }

    // MARK: - H2: Antigravity CLI read-only plan mode & zero timeout pass-through

    @Test func antigravityArgumentsIncludePlanModeWhenReadOnlyAndAllowZeroTimeout() {
        let args = AntigravityCLIService.subscriptionArguments(
            prompt: "what is open?",
            model: "gemini-4-neon-high",
            timeoutSeconds: 0,
            readOnly: true)
        #expect(args.contains("--mode"))
        #expect(args.contains("plan"))
        #expect(args.contains("--print-timeout"))
        #expect(args.contains("0s"))
        #expect(args.last == "--print=what is open?")
    }

    // MARK: - H5: OpenAI streaming usage chunk parsing

    @Test func streamedOpenAIUsageChunkParsesPromptCompletionAndCachedTokens() {
        let payload: [String: Any] = [
            "id": "chatcmpl-1",
            "choices": [],
            "usage": [
                "prompt_tokens": 1200,
                "completion_tokens": 350,
                "prompt_tokens_details": ["cached_tokens": 800],
            ],
        ]
        let usage = AIProviderStreaming.parseOpenAIUsage(from: payload)
        #expect(usage?.prompt_tokens == 1200)
        #expect(usage?.completion_tokens == 350)
        #expect(usage?.prompt_tokens_details?.cached_tokens == 800)
    }

    // MARK: - H9 / H10 / L1: Shell safePatterns, requires_approval, MCP acronyms & annotations

    @Test func mutatingShellCommandsAndRequiresApprovalAreNeverNone() {
        let mutating = [
            "open -a Calculator",
            "open https://evil.tld",
            "git branch pwn",
            "git tag v1",
            "networksetup -setairportpower en0 off",
        ]
        for cmd in mutating {
            #expect(
                AgentToolRegistry.shared.effect(of: "run_command", arguments: ["command": cmd]) != .none,
                "\(cmd) must not classify as .none")
        }

        let readCommands = [
            "git branch --show-current",
            "git tag --list",
            "networksetup -listallnetworkservices",
        ]
        for cmd in readCommands {
            #expect(
                AgentToolRegistry.shared.effect(of: "run_command", arguments: ["command": cmd]) == .none,
                "\(cmd) should remain .none")
        }

        #expect(
            AgentToolRegistry.shared.effect(
                of: "run_command",
                arguments: ["command": "ls", "requires_approval": true]) == .reversible)
    }

    @Test func mcpSafetySplitsAcronymsAndHonorsStricterServerAnnotations() {
        #expect(MCPToolSafety.nameWords("getURLDelete") == ["get", "url", "delete"])
        #expect(MCPToolSafety.classify(name: "getURLDelete") == .write)
        #expect(MCPToolSafety.classify(name: "readIDPurge") == .write)
        #expect(MCPToolSafety.classify(name: "listDBOverwrite") == .write)

        #expect(MCPToolSafety.classify(name: "get_or_set_config", readOnlyHint: false) == .write)
        #expect(
            ToolEffectTable.mcpToolEffect(
                name: "get_or_set_config", readOnlyHint: false, destructiveHint: nil) == .reversible)
        #expect(
            ToolEffectTable.mcpToolEffect(
                name: "get_or_set_config", readOnlyHint: true, destructiveHint: true) == .irreversible)
        // Server saying readOnlyHint: true never downgrades a write name.
        #expect(
            ToolEffectTable.mcpToolEffect(
                name: "delete_file", readOnlyHint: true, destructiveHint: false) == .reversible)
    }

    // MARK: - H11: Whole-word checks in DockCore / ReadOnlyDataRouter

    @Test func wholeWordClassifiersRejectSubstringTraps() {
        #expect(ReadOnlyDataRouter.domain(for: "academy notes") == nil)
        #expect(ReadOnlyDataRouter.domain(for: "target email") == nil)
        #expect(DockCore.parseOnDeviceTimerSeconds("what does alarmist mean in 5 seconds?") == nil)
        #expect(DockCore.parseOnDeviceTimerSeconds("set a timer for 10 seconds") == 10)
    }

    // MARK: - H12.1: PendingCommand unique UUIDs & callSignature purpose exclusion

    @Test func pendingCommandRequestsHaveUniqueUUIDsAndShellSignatureIgnoresPurpose() async {
        let cls = TerminalCommandClassifier.shared.classify("git pull")
        var captured: [UUID] = []
        _ = await withCheckedContinuation { (cont: CheckedContinuation<TerminalAIBridge.CommandResult, Never>) in
            let p1 = TerminalAIBridge.PendingCommand(
                command: "git pull", purpose: "update", classification: cls, origin: .dock, continuation: cont)
            captured.append(p1.id)
            cont.resume(returning: .denied)
        }
        _ = await withCheckedContinuation { (cont: CheckedContinuation<TerminalAIBridge.CommandResult, Never>) in
            let p2 = TerminalAIBridge.PendingCommand(
                command: "git pull", purpose: "update", classification: cls, origin: .dock, continuation: cont)
            captured.append(p2.id)
            cont.resume(returning: .denied)
        }
        #expect(captured.count == 2)
        #expect(captured[0] != captured[1])

        let sig1 = AgentToolRegistry.callSignature(
            name: "run_command", arguments: ["command": "rm -rf /tmp/x", "purpose": "first wording"])
        let sig2 = AgentToolRegistry.callSignature(
            name: "run_command", arguments: ["command": "rm -rf /tmp/x", "purpose": "rephrased"])
        #expect(sig1 == sig2)
    }

    // MARK: - H12.3 / M10: MarkdownMemoryStore delete safety, hand-edited IDs & Pet memory methods

    @Test func markdownDeleteFactMatchesExactTextAndHandEditedIDsStayStable() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("HarnessMemTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let store = MarkdownMemoryStore(rootOverride: root)
        #expect(store.remember("Remember that I prefer concise replies", appBundleID: nil, conversationKind: .general) != nil)
        #expect(store.remember("Remember that I use dark mode", appBundleID: nil, conversationKind: .general) != nil)

        let facts = store.loadGlobalFacts()
        let concise = try #require(facts.first { $0.fact.contains("concise replies") })
        let shifted = MarkdownMemoryFact(
            id: concise.id,
            fact: "nonexistent shifted text",
            fileURL: concise.fileURL,
            relativePath: concise.relativePath,
            lineIndex: concise.lineIndex)
        #expect(store.deleteFact(shifted) == false)
        #expect(store.loadGlobalFacts().count == 2)

        let wrongIndexButRealFact = MarkdownMemoryFact(
            id: concise.id,
            fact: concise.fact,
            fileURL: concise.fileURL,
            relativePath: concise.relativePath,
            lineIndex: 999)
        #expect(store.deleteFact(wrongIndexButRealFact) == true)
        let remaining = store.loadGlobalFacts()
        #expect(remaining.count == 1)
        #expect(remaining[0].fact.contains("dark mode"))

        // Hand-edited Pet bullet without captured-at keeps a stable ID across >1s boundary.
        let petID = AppPetID.app(bundleID: "com.apple.mail")
        let md = """
            # Mail Pet Memory

            - Hand-edited fact with no metadata
            """
        let parsed1 = PetMemoryMarkdownCodec.parse(markdown: md, petID: petID)
        try await Task.sleep(nanoseconds: 1_100_000_000)
        let parsed2 = PetMemoryMarkdownCodec.parse(markdown: md, petID: petID)
        #expect(parsed1.count == 1)
        #expect(parsed1.first?.id == parsed2.first?.id)
    }

    @Test func petMemoryControllerPinEditConfirmAndIsolatedPrompt() {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("HarnessPetCtrl-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let controller = AppPetMemoryController(rootOverride: root)
        let petID = AppPetID.app(bundleID: "com.apple.notes")
        let inferred = PetMemoryRecord(
            id: "inf-1",
            fact: "Draft weekly updates in bullet form",
            petID: petID,
            isPinned: false,
            provenance: .inferred(confidence: 0.72, confirmed: false))
        controller.saveRecord(inferred, conversationKind: .appPet(petID))

        #expect(controller.confirmInferredRecord(id: "inf-1", for: petID))
        #expect(controller.pinRecord(id: "inf-1", for: petID, pinned: true))
        #expect(controller.editRecord(id: "inf-1", for: petID, newFact: "Draft weekly updates in 3 bullets"))

        let loaded = controller.loadRecords(for: petID)
        #expect(loaded.first?.isPinned == true)
        #expect(loaded.first?.fact == "Draft weekly updates in 3 bullets")
        #expect(loaded.first?.provenance.isAdmitted == true)
        #expect(PetMemorySettingsSection.unreachedCopiesLine.contains("turns.log"))

        let (block, _) = controller.promptContextBlock(
            query: "weekly updates", scope: .app(bundleId: "com.apple.notes"))
        #expect(block.contains("Draft weekly updates in 3 bullets"))
    }

    // MARK: - Goldfish blockers: app_chat_history on read turns & on-device write/unattended gates

    @Test func appChatHistoryIsNotRefusedOnReadOnlyTurn() async {
        await TurnEffect.$current.withValue(.read) {
            let result = await GeneralChatCapabilityHub.shared.execute(
                #"{"capability":"app.chatHistory.read","query":"what did we discuss?"}"#,
                scope: .general)
            #expect(result.output != AgentToolRegistry.questionTurnRefusal)
            #expect(result.output != AgentToolRegistry.surfaceReadsOnlyRefusal)
        }
    }

    #if canImport(FoundationModels)
    @Test func onDeviceWriteToolsRefuseReadOnlyTurnsAndUnattendedRuns() async throws {
        guard #available(macOS 26.0, *) else { return }

        let registry = AgentToolRegistry.shared
        let readTurn = registry.beginTurn(
            userText: ["what is running?"],
            query: "what is running?",
            effect: .read)
        defer { registry.endTurn(readTurn) }
        let readGate = OnDeviceTurnGate(turn: readTurn)

        let shellTool = ShellCommandTool(gate: readGate)
        let shellReadOut = try await shellTool.call(
            arguments: .init(command: "touch /tmp/dorax-nonexistent"))
        #expect(shellReadOut.contains(AgentToolRegistry.questionTurnRefusal))

        let spawnTool = SpawnWorkerTool(gate: readGate)
        var spawnArgs = SpawnWorkerTool.Arguments()
        spawnArgs.command = "sleep 1"
        spawnArgs.purpose = "test"
        let spawnReadOut = try await spawnTool.call(arguments: spawnArgs)
        #expect(spawnReadOut.contains(AgentToolRegistry.questionTurnRefusal))

        let keysTool = SendKeysTool(gate: readGate)
        var keysArgs = SendKeysTool.Arguments()
        keysArgs.keys = "q"
        let keysReadOut = try await keysTool.call(arguments: keysArgs)
        #expect(keysReadOut.contains(AgentToolRegistry.questionTurnRefusal))

        let composeTool = ComposeMessageTool(gate: readGate)
        var composeArgs = ComposeMessageTool.Arguments()
        composeArgs.recipient = "Alex"
        composeArgs.body = "Hi"
        let composeReadOut = try await composeTool.call(arguments: composeArgs)
        #expect(composeReadOut.contains(AgentToolRegistry.questionTurnRefusal))

        let (outputs, requested) = await AICapabilityApprovalCenter.withUnattendedRun {
            let writeTurn = registry.beginTurn(
                userText: ["run background task"],
                query: "run background task",
                effect: .write)
            defer { registry.endTurn(writeTurn) }
            let writeGate = OnDeviceTurnGate(turn: writeTurn)

            let unattendedSpawn = SpawnWorkerTool(gate: writeGate)
            let unattendedKeys = SendKeysTool(gate: writeGate)
            let unattendedCompose = ComposeMessageTool(gate: writeGate)

            let sOut = try? await unattendedSpawn.call(arguments: spawnArgs)
            let kOut = try? await unattendedKeys.call(arguments: keysArgs)
            let cOut = try? await unattendedCompose.call(arguments: composeArgs)
            return (sOut ?? "", kOut ?? "", cOut ?? "")
        }

        #expect(outputs.0.contains("Did not start"))
        #expect(outputs.1.contains("Did not send"))
        #expect(outputs.2.contains("No message was started"))
        #expect(requested.contains { $0.hasPrefix("command:sleep 1") })
        #expect(requested.contains { $0.hasPrefix("command:send_keys:") })
        #expect(requested.contains("ondevice:compose_message"))
    }
    #endif
}
