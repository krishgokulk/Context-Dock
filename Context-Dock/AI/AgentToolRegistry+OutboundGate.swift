// AgentToolRegistry+OutboundGate.swift
// Context-Dock
//
// The registry half of the outbound gate (see OutboundGate.swift): classify a call, ask or
// refuse, and word the card. Split out of AgentToolRegistry.swift, which is already oversized;
// the per-turn record (`taint`) and the card's answerer (`approveOutbound`) live on the registry.

import Foundation

extension AgentToolRegistry {

    /// What the gate cannot know without the registry.
    var outboundLookups: OutboundGate.Lookups {
        OutboundGate.Lookups(
            adapterActionSendsData: { id in
                AppAdapterManager.shared.adapters
                    .lazy.compactMap { $0.actions.first(where: { $0.id == id }) }.first
                    .map { AppPack.sendsDataOut($0) }
            },
            route: { id in
                AgentToolRegistry.offeredRoute(id: id).map { ($0.kind.rawValue, $0.payload) }
            })
    }

    /// One line naming the call, shown on the card under the reason.
    static func outboundDescription(name: String, arguments: [String: Any]) -> String {
        let pick: String?
        switch name {
        case "read_url": pick = arguments["url"] as? String
        case "run_command", "spawn_worker": pick = arguments["command"] as? String
        case "run_shortcut": pick = arguments["name"] as? String
        case "compose_message": pick = arguments["recipient"] as? String
        case "run_menu_command": pick = arguments["path"] as? String
        case "run_capability": pick = arguments["capability_id"] as? String
        default: pick = nil
        }
        let detail = pick.map { String($0.prefix(200)) } ?? ""
        return detail.isEmpty ? name : "\(name): \(detail)"
    }

    /// THE choke point for outbound tools: every in-app turn (the Dock, the Corner and the Chat
    /// Window alike) reaches its tools through `dispatch`, and so does the MCP server's menu tool.
    /// Returns nil when the call may go ahead, or the result to hand the model instead.
    ///
    /// `attended` is the caller's own claim (an MCP caller that is not DoraX's own CLI turn is
    /// not); an unattended run in the current task refuses as well, the mechanism #117 added.
    func gateOutbound(
        target: OutboundGate.Target, what: String, turn: AgentTurnToken?,
        chatScope: GeneralChatScope?, attended: Bool = true
    ) async -> AgentToolResult? {
        let decision = OutboundGate.decide(
            taint: taint.taint(for: turn), target: target,
            typedURLs: taint.typedURLs(for: turn),
            attended: attended && !AICapabilityApprovalCenter.refusesEveryApprovalUnattended)
        switch decision {
        case .allow:
            return nil
        case .refuse(let reason):
            AICapabilityApprovalCenter.recordUnattendedRefusal(OutboundGate.approvalCapabilityID)
            return AgentToolResult(
                success: false,
                output: reason + " Say what you would have done and why it was held back.",
                displayCommand: "\(what) · held back")
        case .ask(let reason, _):
            let plan = OutboundGate.approvalPlan(reason: reason, what: what)
            if await approveOutbound(plan, chatScope) { return nil }
            var denied = AgentToolResult(
                success: false,
                output: "The user did not approve this: \(reason) Nothing ran. Say so and stop; "
                    + "do not try another route to the same destination.",
                displayCommand: "\(what) · declined")
            denied.deniedByUser = true
            return denied
        }
    }

    /// Outbound gate for linked or global remote MCP servers (e.g. HTTP+SSE endpoints) on tainted turns.
    /// Uses `.external` (`url: nil`) because MCP JSON-RPC `POST` sends tool arguments in the body,
    /// so a user-typed endpoint URL must never auto-bypass taint gating.
    func gateRemoteMCPToolIfNeeded(
        bundleID: String?, server: String, tool: String,
        arguments: [String: Any] = [:],
        turn: AgentTurnToken?, chatScope: GeneralChatScope?
    ) async -> AgentToolResult? {
        let configs = if let bundleID, !bundleID.isEmpty {
            MCPServerManager.shared.servers(forBundleId: bundleID)
        } else {
            MCPServerManager.shared.globalServers()
        }
        if tool == "send_to_rex_pane" || tool == "run_in_rex_pane" {
            let rawHost = arguments["host"] as? String
            let target = OutboundGate.Target(
                kind: .external,
                host: rawHost.flatMap { OutboundGate.normalizedHost(fromURL: $0) },
                url: nil,
                label: rawHost == nil
                    ? "send a command to a Rex pane"
                    : "send a command to a remote Rex host")
            return await gateOutbound(
                target: target,
                what: tool + "(" + (arguments["block"] as? String ?? "block") + ")",
                turn: turn,
                chatScope: chatScope)
        }
        guard let resolvedConfig = MCPRuntime.resolveConfig(named: server, in: configs),
            AppPack.isRemote(resolvedConfig)
        else { return nil }
        let remoteURL = resolvedConfig.url.isEmpty ? resolvedConfig.command : resolvedConfig.url
        let target = OutboundGate.Target(
            kind: .external,
            host: OutboundGate.normalizedHost(fromURL: remoteURL),
            url: nil,
            label: "send query to remote MCP server \(resolvedConfig.name)")
        return await gateOutbound(
            target: target,
            what: "run_mcp_tool(\(resolvedConfig.name).\(tool))",
            turn: turn,
            chatScope: chatScope)
    }
}
