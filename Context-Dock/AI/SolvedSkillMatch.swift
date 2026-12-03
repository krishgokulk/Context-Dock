// SolvedSkillMatch.swift
// Context-Dock
//
// The before-the-model half of a solved skill: does this sentence already have a saved
// answer, and if so, run it.
//
// Matching is deliberately tight. A solved skill replays tool calls with no model in the loop
// to notice that the sentence meant something else, so a loose match is a wrong answer given
// confidently. The request's non-slot words must equal the skill's exactly — same words, same
// app — before the slots are filled from the new sentence and the calls replayed, each through its
// own executor and gates. Any mismatch, or any failure at run time, returns nil so
// the turn falls through to the model, which is the repair path.

import Foundation
import OSLog

enum SolvedSkillMatch {

    private static let log = Logger(
        subsystem: "com.krishgokul.ContextDock", category: "SolvedSkill")

    // MARK: - Match (pure)

    /// The skill whose shape this request fits, with its slots filled from the request, or nil.
    nonisolated static func match(
        query: String,
        bundleId: String,
        skills: [SolvedSkill],
        context: SlotDerivationContext = .empty
    ) -> (SolvedSkill, filled: [String: String])?
    {
        guard let derived = SolvedSkillCapture.derive(
            query: query, bundleId: bundleId, context: context) else { return nil }

        for skill in skills {
            // A skill matches by bundle id (same app) or by selection scope (H3 #410: any app
            // whose current selection/attachment satisfies the skill's declared type).
            guard skill.bundleId == bundleId || skill.matchesSelection(context) else { continue }

            // Same words, nothing looser. A superset or a near-miss would run the recorded
            // calls under a request they do not answer.
            guard skill.nonSlotWords == derived.nonSlotWords else { continue }

            // The same slots too: a sentence that names a day the skill never took would have
            // that day silently ignored.
            guard Set(derived.values.keys) == Set(skill.slots.map(\.name)) else { continue }
            let filled = derived.values
            return (skill, filled)
        }
        return nil
    }

    // MARK: - Replay route (pure)

    /// Which executor a saved call replays through.
    enum ReplayRoute: Equatable {
        /// A registered capability, through `executeWithApproval`.
        case capability
        /// A menu press (H1b rung 3), through the `run_menu_command` tool.
        case menuCommand
        /// An external connector read (H1b rung 1), saved as `server.tool`.
        case mcpTool(server: String, tool: String)
    }

    /// A saved call is one of three things, and only the first is in the capability registry:
    /// sending the other two there threw `unknownCapability` on every replay.
    nonisolated static func replayRoute(for capability: String, isRegistered: Bool) -> ReplayRoute {
        if capability == "run_menu_command" { return .menuCommand }
        if isRegistered { return .capability }
        // Capture writes `server.tool`, or the bare tool when the model named no server.
        guard let dot = capability.lastIndex(of: ".") else {
            return .mcpTool(server: "", tool: capability)
        }
        return .mcpTool(
            server: String(capability[..<dot]),
            tool: String(capability[capability.index(after: dot)...]))
    }

    /// What a replay reaches outside this file. A struct of closures so a test can stand in
    /// for the approval card and the tool dispatcher.
    struct ReplayEnvironment {
        var isRegistered: @MainActor (_ capabilityID: String) -> Bool
        var mcpToolIsLinked: @MainActor (_ bundleId: String, _ tool: String) async -> Bool
        var approve: @MainActor (AIActionPlan, AICapability, GeneralChatScope) async -> Bool
        /// Dispatches any replayed tool call through `AgentToolRegistry.dispatch(..., recordsSolvedSkill: false)`
        /// so every replay hits the same read-only gate and scope checks as a model turn (#504).
        var dispatch: @MainActor (_ name: String, _ arguments: [String: Any], _ context: AgentToolContext)
            async -> AgentToolResult?
        var registry: AgentToolRegistry = .shared

        init(
            isRegistered: @escaping @MainActor (_ capabilityID: String) -> Bool,
            mcpToolIsLinked: @escaping @MainActor (_ bundleId: String, _ tool: String) async -> Bool,
            approve: @escaping @MainActor (AIActionPlan, AICapability, GeneralChatScope) async -> Bool,
            dispatch: @escaping @MainActor (_ name: String, _ arguments: [String: Any], _ context: AgentToolContext) async -> AgentToolResult?,
            registry: AgentToolRegistry = .shared
        ) {
            self.isRegistered = isRegistered
            self.mcpToolIsLinked = mcpToolIsLinked
            self.approve = approve
            self.dispatch = dispatch
            self.registry = registry
        }

        /// Compatibility init for tests mocking a 3-argument `runTool` closure.
        init(
            isRegistered: @escaping @MainActor (_ capabilityID: String) -> Bool,
            mcpToolIsLinked: @escaping @MainActor (_ bundleId: String, _ tool: String) async -> Bool,
            approve: @escaping @MainActor (AIActionPlan, AICapability, GeneralChatScope) async -> Bool,
            runTool: @escaping @MainActor (_ name: String, _ arguments: [String: Any], _ scope: GeneralChatScope) async -> AgentToolResult?,
            registry: AgentToolRegistry = .shared
        ) {
            self.init(
                isRegistered: isRegistered,
                mcpToolIsLinked: mcpToolIsLinked,
                approve: approve,
                dispatch: { name, arguments, context in
                    await runTool(name, arguments, context.chatScope ?? .app(bundleId: ""))
                },
                registry: registry
            )
        }

        static let live = ReplayEnvironment(
            isRegistered: { CapabilityRegistry.shared.capability(id: $0) != nil },
            mcpToolIsLinked: { bundleId, tool in
                await MCPRuntime.shared.tools(forBundleId: bundleId)
                    .contains { $0.tool.name == tool }
            },
            approve: { plan, capability, scope in
                await AICapabilityApprovalCenter.shared.requestApproval(
                    plan: plan, capability: capability, context: .none, chatScope: scope)
            },
            dispatch: { name, arguments, context in
                await AgentToolRegistry.shared.dispatch(
                    name: name, arguments: arguments, context: context, recordsSolvedSkill: false)
            })
    }

    // MARK: - Run (wired)

    /// Replays the skill's calls with the slots filled, opening a real registry turn for the
    /// user's `query` and routing all three paths (capability, menu, MCP) through `dispatch`
    /// with `recordsSolvedSkill: false` so read-only gating applies identically (#504).
    @MainActor
    static func run(
        _ skill: SolvedSkill, filled: [String: String], scope: GeneralChatScope,
        query: String? = nil,
        environment: ReplayEnvironment = .live
    ) async -> AppScopedChatService.Answer? {
        // The thread's boundary: a skill replays under the app it was captured for, OR it is
        // selection-scoped (H3 #410) and the caller already verified the context matches.
        guard case .app(let bundleId) = scope,
              skill.bundleId == bundleId || skill.selectionScope != nil else { return nil }

        let effectiveQuery = query ?? skill.queryTemplate
        let turn = environment.registry.beginTurn(
            userText: [effectiveQuery],
            query: effectiveQuery,
            surfaceReadsOnly: TurnToolBudget.current?.surfaceReadsOnly ?? false,
            effect: TurnEffect.decide(effectiveQuery))
        defer { environment.registry.endTurn(turn) }

        var receipts: [DoraXActionReceipt] = []
        var outputs: [String] = []
        var rows: [ChatResultRow] = []
        // The records the replayed calls read become the answer's cards, as they do on a model
        // turn. Begun here so a row from an earlier turn never rides along.
        ChatResultRowCollector.shared.begin(scope: scope)

        for call in skill.toolCalls {
            let input = call.argTemplate.mapValues { template -> String in
                var value = template
                for (slot, fill) in filled {
                    value = value.replacingOccurrences(of: "{\(slot)}", with: fill)
                }
                return value
            }
            guard let output = await replay(
                call, input: input, skill: skill, query: effectiveQuery, scope: scope,
                bundleId: bundleId, turn: turn, environment: environment)
            else {
                SolvedSkillStore.shared.markRun(id: skill.id, success: false)
                // The model answers this turn instead; a half-finished replay's rows must not
                // appear under its answer.
                _ = ChatResultRowCollector.shared.take(scope: scope)
                return nil
            }
            // The receipt keeps the call's own output as evidence; the answer says it plainly.
            receipts.append(
                DoraXActionReceipt(command: call.capability, output: output, success: true))
            // A call that produced cards is answered from those records. Its output is the
            // listing written for a model — record ids, pipe-separated fields, body previews —
            // and printing that above the same records as cards said everything twice, badly.
            let produced = ChatResultRowCollector.shared.take(scope: scope)
            rows += produced
            let reply = produced.isEmpty ? plainReply(for: output) : plainReply(rows: produced)
            if !reply.isEmpty { outputs.append(reply) }
        }

        SolvedSkillStore.shared.markRun(id: skill.id, success: true)
        return AppScopedChatService.Answer(
            text: outputs.joined(separator: "\n\n"),
            toolChips: skill.toolCalls.map(\.capability),
            rows: rows,
            evidenceReceipts: receipts,
            trace: ["Used saved skill (no model)"])
    }

    // MARK: - Reply wording (pure)

    /// A replayed call's output in the words a person would be shown.
    ///
    /// With a model in the loop, a capability's output is raw material and the model writes
    /// the answer. A replay has no model, so the raw material was the answer: a mailbox
    /// listing arrived as `- subject | From: … | Read: false | Mailbox: …`. Mail's listing is
    /// the one structured format with a parser already (`MailAutomation.parseSnapshot`), so it
    /// is laid out here; anything else is passed through as it came.
    nonisolated static func plainReply(for output: String) -> String {
        guard let snapshot = MailAutomation.parseSnapshot(output) else { return output }
        guard !snapshot.messages.isEmpty else {
            // Only when the listing itself says so; a header over lines this cannot read is
            // not an empty mailbox.
            return output.contains("No matching messages found.")
                ? "No matching messages." : output
        }
        let count = snapshot.messages.count
        let lines = snapshot.messages.map { message -> String in
            // "Name <address>" reads as the name; a bare address stays as it is.
            var sender = message.sender
            if let bracket = sender.range(of: " <"), sender.hasSuffix(">") {
                sender = String(sender[..<bracket.lowerBound])
            }
            // Seconds are noise in a list of mail.
            let date = message.dateText.replacingOccurrences(
                of: #"(\d{1,2}:\d{2}):\d{2}"#, with: "$1", options: .regularExpression)
            return "- **\(message.subject)**\n  \(sender) · \(date)"
                + (message.isRead ? "" : " · unread")
        }
        return "\(count) message\(count == 1 ? "" : "s") in \(snapshot.mailboxName)\n\n"
            + lines.joined(separator: "\n")
    }

    /// The records a replayed call read, as a short titled list.
    ///
    /// Not only a count: a conversation reopened later is restored as text, without its
    /// cards, and "Found 3 results." over nothing says nothing. Titles and containers are the
    /// row's own fields, so whatever the capability redacted for the card stays redacted here.
    nonisolated static func plainReply(rows: [ChatResultRow]) -> String {
        let shown = 10
        var lines = rows.prefix(shown).map { row in
            row.subtitle.isEmpty ? "- **\(row.title)**" : "- **\(row.title)** — \(row.subtitle)"
        }
        if rows.count > shown { lines.append("- and \(rows.count - shown) more") }
        return "\(rows.count) result\(rows.count == 1 ? "" : "s")\n\n"
            + lines.joined(separator: "\n")
    }

    /// One saved call, through `dispatch`. The user-facing output, or nil if it did not run.
    @MainActor
    private static func replay(
        _ call: SolvedSkillToolCall, input: [String: String], skill: SolvedSkill, query: String,
        scope: GeneralChatScope, bundleId: String, turn: AgentTurnToken, environment: ReplayEnvironment
    ) async -> String? {
        let context = AgentToolContext(
            commandExecutor: { _, _, _ in (false, "", 1) },
            userRequest: query,
            chatScope: scope,
            turn: turn)
        switch replayRoute(
            for: call.capability, isRegistered: environment.isRegistered(call.capability))
        {
        case .capability:
            let arguments: [String: Any] = [
                "capability_id": call.capability,
                "input": input,
                "explanation": "Saved skill",
            ]
            guard let result = await environment.dispatch("run_capability", arguments, context),
                result.success
            else { return nil }
            return result.userSummary ?? result.verifiedByReadBack ?? result.output

        case .menuCommand:
            // The tool asks for itself (`approval: .ask`) and reads the windows back, so no
            // second card and no `verifyCapability`, which knows nothing of menu items.
            guard let result = await environment.dispatch("run_menu_command", input, context),
                result.success
            else { return nil }
            // `output` is written for the model (#316); the reading is what the user sees.
            return result.verifiedByReadBack
                ?? result.userFacingAnswer(fallback: "Done — \(input["path"] ?? "menu command").")

        case .mcpTool(let server, let tool):
            // Checked before the card so the user is never asked to approve a call that cannot
            // run: a write (never saved, but the file is editable), or a server since unlinked.
            guard MCPToolSafety.isClearlyReadOnly(name: tool),
                await environment.mcpToolIsLinked(bundleId, tool)
            else { return nil }
            let title = server.isEmpty ? "Read with \(tool)" : "Read \(server) with \(tool)"
            let approved = await environment.approve(
                AIActionPlan(
                    capability: call.capability, input: input,
                    explanation: "Saved skill: \(title.lowercased()), with no model call."),
                AICapability(
                    id: call.capability, title: title, appBundleID: bundleId,
                    inputSchema: .init(fields: []), riskLevel: .medium,
                    executor: { _ in .init(success: true, output: "") }),
                scope)
            guard approved,
                let result = await environment.dispatch(
                    "run_mcp_tool", ["server": server, "tool": tool, "arguments": input], context),
                result.success
            else { return nil }
            // A connector read's output is the data itself, and the read is its own evidence.
            return result.userFacingAnswer(fallback: result.output)
        }
    }
}
