// ToolEffect.swift
// Context-Dock
//
// #505 — one answer to "does this call change something?" for every tool the model can call.
// Spec: docs/superpowers/specs/2026-12-01-agent-harness-hardening.md §4.2.
//
// It adds no new judgement. Each tool family reads the gate it already has: capabilities their
// risk level, menus the destructive denylist, shell the classifier + argv gate, MCP tools
// `MCPToolSafety`, adapter actions their `isDestructive`. #504 refuses anything above `.none`
// on a question turn; until then this is the shared answer that two `run_capability` checks
// used to work out separately (and disagree on for unknown ids).
//
// Shaped like `OutboundGate.target`: a pure table over injected lookups, so it is testable
// without the registry, and a test holds every registered tool and every name the MCP server
// handles to having an entry.

import Foundation

enum ToolEffect: Int, Comparable, Sendable {
    /// Reads, searches, lists. Nothing on the Mac or elsewhere changes.
    case none
    /// Changes something that can be put back (a window moved, a file written, a draft made).
    case reversible
    /// Changes something that can't be put back (deleted, sent, killed, pushed).
    case irreversible

    static func < (lhs: ToolEffect, rhs: ToolEffect) -> Bool { lhs.rawValue < rhs.rawValue }

    var changesSomething: Bool { self != .none }
}

/// Whether a user turn may only read state or may also change state (#504).
///
/// Decided once from the user's message and bound across all passes of that turn via
/// `TurnEffect.current` (retries, verifiers, nested `dorax_ask`), so a follow-up pass never
/// re-decides from a prompt DoraX authored.
enum TurnEffect: String, Sendable, Equatable {
    case read
    case write

    @TaskLocal static var current: TurnEffect?

    @MainActor
    static func decide(_ message: String) -> TurnEffect {
        if let bound = current { return bound }
        return decideFromUserText(message)
    }

    @MainActor
    static func decideFromUserText(_ message: String) -> TurnEffect {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return .write }
        if ChatRouteRecovery.isBareConfirmation(trimmed) { return .write }
        if GeneralAIActionResolver.shared.asksOnly(trimmed),
           !ChatRouteResolver.isActionRequest(trimmed)
        {
            return .read
        }
        return .write
    }

    /// CLI services decide from `TurnUserText.current?.last`, never from `promptWithHistory`.
    /// When neither `TurnEffect.current` nor bound user text exists, fail closed to `.read` so
    /// a missing input never widens the CLI's own tool access.
    @MainActor
    static func decideForCLITurn() -> TurnEffect {
        if let bound = current { return bound }
        if let lastUser = TurnUserText.current?.last,
           !lastUser.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            return decideFromUserText(lastUser)
        }
        return .read
    }
}

/// Per-turn budget handed from `sendWithTools` to the provider tool loop so every turn stores
/// its own budget inside `beginTurn` instead of overwriting shared singleton fields (#504).
struct TurnToolBudget: Sendable {
    let query: String
    let provider: AIProvider?
    let allowedToolNames: Set<String>?
    let surfaceReadsOnly: Bool

    @TaskLocal static var current: TurnToolBudget?
}

enum ToolEffectTable {

    /// What the table cannot know on its own. Defaults answer "unknown", which every family
    /// treats as a change.
    struct Lookups {
        /// A registered capability's risk; nil when the id is not a registered capability.
        var capabilityRisk: (String) -> AICapabilityRiskLevel? = { _ in nil }
        /// An adapter action's `isDestructive`; nil when no adapter has that action id.
        var adapterActionIsDestructive: (String) -> Bool? = { _ in nil }
        /// What a route offered this turn would do: (kind, payload); nil when unknown.
        var route: (String) -> (kind: String, payload: String)? = { _ in nil }
        /// `AppMenuConsentStore.isDestructive(path:)`.
        var menuPathIsDestructive: ([String]) -> Bool = { _ in true }
        /// The existing shell gates' verdict on one command line.
        var shellEffect: (String) -> ToolEffect = { _ in .reversible }
        /// Optional cached MCP server annotations for a tool name.
        var mcpAnnotations: (String) -> (readOnlyHint: Bool?, destructiveHint: Bool?) = { _ in (nil, nil) }
    }

    /// Native tools that only read, search or list.
    static let readTools: Set<String> = [
        "read_page", "read_file", "read_selection", "read_tool_result", "read_url",
        "read_app_dictionary", "find_files", "find_capability", "find_route",
        "find_menu_command", "list_shortcuts", "verify_outcome", "ax_snapshot",
        "get_today_events", "app_chat_history",
    ]

    /// Native tools that always change something. None of them can be `.none`.
    static let changeTools: Set<String> = [
        "write_output_file", "run_shortcut", "run_synthesized_script", "send_keys",
        "window_control", "operate_app", "ax_act", "compose_message",
    ]

    /// Native tools whose effect depends on their arguments.
    static let argumentTools: Set<String> = [
        "run_capability", "run_adapter_action", "run_route", "run_menu_command",
        "run_command", "spawn_worker", "run_mcp_tool",
    ]

    /// Every name `DoraXMCPServer.callTool` handles, mapped to its effect family.
    static let mcpServerReadTools: Set<String> = [
        "dorax_frontmost_app", "dorax_selection", "dorax_screenshot", "dorax_browser_tabs",
        "dorax_find_files", "dorax_list_shortcuts", "dorax_read_url",
        "dorax_list_capabilities",
        "look", "context_dock_look", "dorax_look",
        "read_data", "context_dock_read_data", "dorax_read_data",
        // A nested turn: its own effect comes from the parent turn (#504), not from this call.
        "ask", "context_dock_ask", "dorax_ask",
    ]
    static let mcpServerChangeTools: Set<String> = [
        "do", "context_dock_do", "dorax_do",
        "script", "context_dock_script", "dorax_script",
        "dorax_run_shortcut", "dorax_write_output_file", "dorax_remember",
    ]
    /// MCP server names that are the native tool under another name.
    static let mcpServerAliases: [String: String] = [
        "dorax_run_command": "run_command",
        "dorax_run_capability": "run_capability",
        "dorax_run_menu_command": "run_menu_command",
    ]

    /// Whether a name has an entry. A test requires it of every registered tool and every name
    /// the MCP server handles, so a new tool can't ship without a decision.
    static func isClassified(toolName: String) -> Bool {
        readTools.contains(toolName) || changeTools.contains(toolName)
            || argumentTools.contains(toolName) || mcpServerReadTools.contains(toolName)
            || mcpServerChangeTools.contains(toolName) || mcpServerAliases[toolName] != nil
    }

    static func effect(
        toolName: String, arguments: [String: Any], lookups: Lookups = Lookups()
    ) -> ToolEffect {
        if toolName == "read_data" || toolName == "context_dock_read_data" || toolName == "dorax_read_data" {
            let source = string(arguments["source"])
            let id = source.isEmpty ? string(arguments["capability_id"]) : source
            return id.isEmpty ? .none : capabilityEffect(id: id, lookups: lookups)
        }
        if let native = mcpServerAliases[toolName] {
            return effect(toolName: native, arguments: arguments, lookups: lookups)
        }
        if readTools.contains(toolName) || mcpServerReadTools.contains(toolName) { return .none }
        if changeTools.contains(toolName) || mcpServerChangeTools.contains(toolName) {
            return .reversible
        }
        switch toolName {
        case "run_capability":
            return capabilityEffect(id: string(arguments["capability_id"]), lookups: lookups)
        case "run_adapter_action":
            return adapterEffect(id: string(arguments["action_id"]), lookups: lookups)
        case "run_menu_command":
            return menuEffect(path: arguments["path"], lookups: lookups)
        case "run_command":
            let base = lookups.shellEffect(string(arguments["command"]))
            return (arguments["requires_approval"] as? Bool == true) ? max(.reversible, base) : base
        case "spawn_worker":
            // A process left running is a change even when its command only reads.
            return max(.reversible, lookups.shellEffect(string(arguments["command"])))
        case "run_mcp_tool":
            let tool = string(arguments["tool"])
            let hints = lookups.mcpAnnotations(tool)
            return mcpToolEffect(
                name: tool,
                readOnlyHint: hints.readOnlyHint,
                destructiveHint: hints.destructiveHint)
        case "run_route":
            return routeEffect(id: string(arguments["route_id"]), lookups: lookups)
        default:
            // Nobody has judged it: an extension tool resolved at run time, or a third-party
            // MCP tool reached by name. Treat it as a change.
            return .reversible
        }
    }

    // MARK: - Families

    /// From `riskLevel` only. A capability's `sideEffect` belongs to its Selection Scope
    /// settings, not to what the capability does, so it is not read here.
    static func capabilityEffect(id: String, lookups: Lookups) -> ToolEffect {
        if let risk = lookups.capabilityRisk(id) {
            switch risk {
            case .low: return .none
            case .critical: return .irreversible
            case .medium, .high: return .reversible
            }
        }
        // `run_capability` runs an unregistered id as an adapter action (AgentToolRegistry's
        // fallthrough), so it takes the adapter's effect; an id nobody knows is a change.
        if lookups.adapterActionIsDestructive(id) != nil {
            return adapterEffect(id: id, lookups: lookups)
        }
        return .reversible
    }

    /// Looks across every adapter. `run_capability`'s fallthrough considers only the scoped
    /// app's adapter, so if two apps share an action id this can read the other one's flag.
    static func adapterEffect(id: String, lookups: Lookups) -> ToolEffect {
        lookups.adapterActionIsDestructive(id) == true ? .irreversible : .reversible
    }

    /// A press is never `.none`: it is a click in another app.
    static func menuEffect(path: Any?, lookups: Lookups) -> ToolEffect {
        let parts: [String]
        if let array = path as? [String] {
            parts = array
        } else {
            parts = string(path)
                .components(separatedBy: CharacterSet(charactersIn: ">▸"))
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
        }
        return lookups.menuPathIsDestructive(parts) ? .irreversible : .reversible
    }

    /// Combines name classification with untrusted server annotations (`readOnlyHint`,
    /// `destructiveHint`): annotations can only make the verdict stricter, never looser (spec §4.2).
    static func mcpToolEffect(
        name: String,
        readOnlyHint: Bool? = nil,
        destructiveHint: Bool? = nil
    ) -> ToolEffect {
        if destructiveHint == true { return .irreversible }
        return MCPToolSafety.classify(
            name: name, readOnlyHint: readOnlyHint, destructiveHint: destructiveHint) == .read
            ? .none : .reversible
    }

    static func routeEffect(id: String, lookups: Lookups) -> ToolEffect {
        guard let route = lookups.route(id) else { return .reversible }
        switch route.kind {
        case "cli": return lookups.shellEffect(route.payload)
        case "menuCommand": return menuEffect(path: route.payload, lookups: lookups)
        // An adapterAction route can carry a capability id (ChatRouteResolver); the
        // capability path already falls through to the adapter action.
        case "adapterAction": return capabilityEffect(id: route.payload, lookups: lookups)
        // Payload is "server\u{1}tool"; judge the tool name only, as ChatRouteResolver does.
        case "mcpTool":
            let tool = route.payload.components(separatedBy: "\u{1}").last ?? route.payload
            let hints = lookups.mcpAnnotations(tool)
            return mcpToolEffect(
                name: tool,
                readOnlyHint: hints.readOnlyHint,
                destructiveHint: hints.destructiveHint)
        // A skill steers the model and the model route answers; neither runs anything itself.
        case "skill", "model": return .none
        default: return .reversible  // computerUse, and any kind added later
        }
    }

    /// The shell gates' verdict, unchanged: `.none` only when the classifier would auto-run
    /// it AND the argv gate allows it as one plain executable. The user's own auto-approve
    /// list does not make a command a read; it only spares them a card for a write.
    static func shellEffect(
        _ command: String, classification: TerminalCommandClassifier.CommandClassification,
        argvAllowed: Bool
    ) -> ToolEffect {
        if !classification.canExecute { return .irreversible }
        return classification.shouldAutoExecute && argvAllowed ? .none : .reversible
    }

    private static func string(_ value: Any?) -> String {
        ((value as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

@MainActor
extension AgentToolRegistry {

    /// The live lookups: the registries and gates the table reads. Static: it reads only the
    /// shared registries, so the capability checks below can use it without an instance.
    static var effectLookups: ToolEffectTable.Lookups {
        ToolEffectTable.Lookups(
            capabilityRisk: { CapabilityRegistry.shared.capability(id: $0)?.riskLevel },
            adapterActionIsDestructive: { id in
                AppAdapterManager.shared.adapters
                    .lazy.compactMap { $0.actions.first(where: { $0.id == id }) }.first
                    .map(\.isDestructive)
            },
            route: { id in
                AgentToolRegistry.offeredRoute(id: id).map { ($0.kind.rawValue, $0.payload) }
            },
            menuPathIsDestructive: { AppMenuConsentStore.shared.isDestructive(path: $0) },
            shellEffect: { command in
                let argvAllowed: Bool
                if case .allowed = ArgvCommandGate.evaluate(command) {
                    argvAllowed = true
                } else {
                    argvAllowed = false
                }
                return ToolEffectTable.shellEffect(
                    command, classification: TerminalCommandClassifier.shared.classify(command),
                    argvAllowed: argvAllowed)
            },
            mcpAnnotations: { MCPToolSafety.cachedAnnotations(for: $0) })
    }

    /// Whether this call changes something, and how much. See `ToolEffectTable`.
    func effect(of name: String, arguments: [String: Any]) -> ToolEffect {
        ToolEffectTable.effect(toolName: name, arguments: arguments, lookups: Self.effectLookups)
    }

    /// The one answer for a capability id, shared by every check that used to work it out.
    static func capabilityEffect(id: String) -> ToolEffect {
        ToolEffectTable.capabilityEffect(id: id, lookups: effectLookups)
    }
}
