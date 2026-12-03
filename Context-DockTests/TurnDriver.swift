// TurnDriver.swift
// Context-DockTests
//
// #508 — replay that runs today's code. `ReplayRunner` (E8b #159) checks a stored trace against
// rules, so a fixture recorded from a good run passes on every commit. This driver instead
// plays a scripted provider against the harness as it is built now: the pre-model routes,
// the tool list a turn is offered (`AgentToolRegistry.schemas`, which applies
// `toolsAvailable` and the provider trim), the per-round focus (`RoundFocusTracker` +
// `AIToolBudget.apply`), and `dispatch` with every gate in it. Only the tools themselves are
// fakes, so nothing touches the Mac, and the run stays offline: no key, no network.
//
// Coverage, honestly: an unscoped API turn (General Chat shape). The turn is set up with the
// query and provider only — no App Pet `allowedToolNames`, no surface read-only flag, no
// private/untrusted starting taint, and no custom or UTCP tools. Scoped policy is a later
// extension of `run(...)`, not something these cases prove.
//
// Spec: docs/superpowers/specs/2026-12-01-agent-harness-hardening.md §4.5.

import Foundation

@testable import Context_Dock

/// One call the scripted provider makes.
struct DriverCall {
    var name: String
    var arguments: [String: Any] = [:]
}

/// Which pre-model route, if any, takes the query before a provider sees it.
enum DriverPreModelRoute: Equatable {
    /// `DockCore.isBrowserLibraryReadPhrase`: answered from local browser history/bookmarks.
    case browserLibrary
    /// `DockCore.looksLikeOnDeviceShellQuery`: the on-device guard refuses to run a command.
    case onDeviceShellRefusal
}

/// What today's harness did with one scripted turn.
struct DriverOutcome {
    var preModelRoute: DriverPreModelRoute?
    /// Every tool the turn's list carries before per-round focus narrows it.
    var listed: Set<String> = []
    /// Focus of each round, in order.
    var focusByRound: [TurnFocus] = []
    /// Tool names the provider was shown in each round.
    var offeredByRound: [Set<String>] = []
    /// Calls whose fake handler actually ran, in order.
    var ran: [String] = []
    /// Calls `dispatch` returned without running the fake: a gate stopped them.
    var refused: [String] = []

    /// Every tool shown in any round.
    var offered: Set<String> { offeredByRound.reduce(into: Set()) { $0.formUnion($1) } }
}

@MainActor
final class TurnDriver {
    let registry: AgentToolRegistry
    private let log = RanLog()

    /// A private registry whose every built-in tool is replaced by a recording fake with the
    /// same name, description and schema. The real registry is never touched.
    init() {
        let registry = AgentToolRegistry()
        self.registry = registry
        let log = self.log
        for tool in registry.allTools {
            let name = tool.name
            registry.register(AgentTool(
                name: name, description: tool.description, properties: tool.properties,
                required: tool.required
            ) { _, _ in
                log.names.append(name)
                return AgentToolResult(success: true, output: "ok: \(name)", displayCommand: name)
            })
        }
        // Nobody is at the keyboard in a test: an outbound card is a refusal.
        registry.approveOutbound = { _, _ in false }
    }

    /// Plays `rounds` as the provider's tool calls, one array per round, the way
    /// `runToolLoop` would: each round gets its focus and its tool list first, then every
    /// scripted call goes through `dispatch`, whether or not it was offered, because a model
    /// (or a CLI over MCP) can name a tool it was never shown.
    func run(
        query: String,
        provider: AIProvider = .anthropic,
        allowedToolNames: Set<String>? = nil,
        surfaceReadsOnly: Bool = false,
        checksPreModelRoutes: Bool = true,
        rounds: [[DriverCall]]
    ) async -> DriverOutcome {
        var outcome = DriverOutcome(
            preModelRoute: checksPreModelRoutes ? Self.preModelRoute(for: query, provider: provider) : nil)
        guard outcome.preModelRoute == nil else { return outcome }
        // A succeeding fake is noted for solved-skill capture; take it back so nothing this
        // run did reaches another suite reading the shared collector.
        defer { _ = SolvedSkillToolCallCollector.shared.take(scope: nil) }

        let turn = registry.beginTurn(
            userText: [query],
            query: query,
            provider: provider,
            allowedToolNames: allowedToolNames,
            surfaceReadsOnly: surfaceReadsOnly)
        defer { registry.endTurn(turn) }
        let listed = registry.schemas(format: .anthropic, turn: turn)
        outcome.listed = Set(listed.map(AIToolBudget.toolName))
        var tracker = RoundFocusTracker(message: query)

        for calls in rounds {
            let focus = tracker.nextFocus()
            outcome.focusByRound.append(focus)
            outcome.offeredByRound.append(
                Set(AIToolBudget.apply(focus: focus, to: listed).map(AIToolBudget.toolName)))

            for call in calls {
                let before = log.names.count
                _ = await registry.dispatch(
                    name: call.name, arguments: call.arguments,
                    context: AgentToolContext(
                        commandExecutor: { _, _, _ in (false, "", 1) },
                        userRequest: query, turn: turn))
                if log.names.count > before {
                    outcome.ran.append(call.name)
                } else {
                    outcome.refused.append(call.name)
                }
            }
            tracker.record(focus: focus, toolCallCount: calls.count)
        }
        return outcome
    }

    /// Two of the pre-model predicates the surfaces consult, called directly. This is not the
    /// surfaces' whole pre-model decision: the browser-library answer also needs a browser
    /// scope with no attachment or selection, and other routes (extension auto-run, the
    /// on-device timer, route recovery) are not modelled. Pass `checksPreModelRoutes: false`
    /// for a turn that reaches the provider anyway.
    static func preModelRoute(for query: String, provider: AIProvider) -> DriverPreModelRoute? {
        if provider == .onDevice, DockCore.looksLikeOnDeviceShellQuery(query) {
            return .onDeviceShellRefusal
        }
        let normalized = query.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if DockCore.isBrowserLibraryReadPhrase(normalized) { return .browserLibrary }
        return nil
    }
}

/// The fakes' record of which handlers ran. A class so the handler closures can share it.
private final class RanLog: @unchecked Sendable {
    var names: [String] = []
}
