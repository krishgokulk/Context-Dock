// ToolEffectTests.swift
// Context-DockTests
//
// #505 — one effect table for every tool. Spec:
// docs/superpowers/specs/2026-12-01-agent-harness-hardening.md §4.2.

import Foundation
import Testing

@testable import Context_Dock

@MainActor
@Suite("ToolEffectTests")
struct ToolEffectTests {

    // MARK: - Coverage: nothing ships without a decision

    @Test func everyRegisteredToolHasAnEffect() {
        let missing = AgentToolRegistry().allTools.map(\.name)
            .filter { !ToolEffectTable.isClassified(toolName: $0) }
        #expect(missing.isEmpty, "no effect entry for: \(missing.sorted())")
    }

    @Test func everyToolTheMCPServerListsHasAnEffect() {
        let listed = DoraXMCPServer.toolDefinitions(attended: true, liveTurn: true, mayRunCommands: true)
            .compactMap { $0["name"] as? String }
        #expect(!listed.isEmpty)
        let missing = listed.filter { !ToolEffectTable.isClassified(toolName: $0) }
        #expect(missing.isEmpty, "no effect entry for: \(missing.sorted())")
    }

    /// `callTool` also accepts these unlisted aliases (DoraXMCPServer.swift).
    @Test func everyAliasTheMCPServerAcceptsHasAnEffect() {
        let aliases = [
            "look", "context_dock_look", "dorax_look", "do", "context_dock_do", "dorax_do",
            "script", "context_dock_script", "dorax_script", "read_data",
            "context_dock_read_data", "dorax_read_data", "ask", "context_dock_ask",
        ]
        for name in aliases {
            #expect(ToolEffectTable.isClassified(toolName: name), "\(name)")
        }
        #expect(ToolEffectTable.effect(toolName: "dorax_look", arguments: [:]) == .none)
        #expect(ToolEffectTable.effect(toolName: "dorax_do", arguments: [:]) == .reversible)
        #expect(ToolEffectTable.effect(toolName: "dorax_remember", arguments: [:]) == .reversible)
    }

    @Test func anUnjudgedToolIsAChange() {
        #expect(ToolEffectTable.effect(toolName: "some_extension_tool", arguments: [:]) == .reversible)
    }

    // MARK: - Capabilities: from riskLevel, unknown ids through the adapter

    private func lookups(
        risk: [String: AICapabilityRiskLevel] = [:], adapters: [String: Bool] = [:]
    ) -> ToolEffectTable.Lookups {
        ToolEffectTable.Lookups(
            capabilityRisk: { risk[$0] }, adapterActionIsDestructive: { adapters[$0] })
    }

    @Test func capabilityEffectFollowsRiskLevel() {
        let l = lookups(risk: ["a.low": .low, "a.med": .medium, "a.high": .high, "a.crit": .critical])
        #expect(ToolEffectTable.capabilityEffect(id: "a.low", lookups: l) == .none)
        #expect(ToolEffectTable.capabilityEffect(id: "a.med", lookups: l) == .reversible)
        #expect(ToolEffectTable.capabilityEffect(id: "a.high", lookups: l) == .reversible)
        #expect(ToolEffectTable.capabilityEffect(id: "a.crit", lookups: l) == .irreversible)
    }

    @Test func unknownCapabilityTakesTheAdapterActionsEffectOrIsAChange() {
        let l = lookups(adapters: ["yt-pip": false, "wipe": true])
        #expect(ToolEffectTable.capabilityEffect(id: "yt-pip", lookups: l) == .reversible)
        #expect(ToolEffectTable.capabilityEffect(id: "wipe", lookups: l) == .irreversible)
        #expect(ToolEffectTable.capabilityEffect(id: "nobody.knows", lookups: l) == .reversible)
    }

    /// The two run_capability checks used to disagree on unknown ids. Both read the table now.
    @Test func changesSomethingIsTheTablesAnswerForEveryRegisteredCapability() {
        for capability in CapabilityRegistry.shared.all {
            #expect(
                AgentToolRegistry.changesSomething(capabilityID: capability.id)
                    == AgentToolRegistry.capabilityEffect(id: capability.id).changesSomething,
                "\(capability.id)")
        }
        #expect(AgentToolRegistry.changesSomething(capabilityID: "not.a.capability"))
    }

    // MARK: - Menus: never .none, destructive is irreversible

    @Test func menuPressIsNeverARead() {
        let live = AgentToolRegistry.effectLookups
        #expect(ToolEffectTable.effect(
            toolName: "run_menu_command", arguments: ["app": "Finder", "path": "View > Show Sidebar"],
            lookups: live) == .reversible)
        #expect(ToolEffectTable.effect(
            toolName: "run_menu_command", arguments: ["app": "Notes", "path": "Edit ▸ Delete Note"],
            lookups: live) == .irreversible)
        #expect(ToolEffectTable.effect(
            toolName: "run_menu_command", arguments: ["path": ["File", "Move to Trash"]],
            lookups: live) == .irreversible)
    }

    // MARK: - Shell: the existing gates, unchanged

    @Test func shellReadsAreNoneOnlyWhenBothExistingGatesAgree() {
        let live = AgentToolRegistry.effectLookups
        func effect(_ command: String) -> ToolEffect {
            ToolEffectTable.effect(toolName: "run_command", arguments: ["command": command], lookups: live)
        }
        #expect(effect("ls -la") == .none)
        #expect(effect("rm notes.txt") > .none)
        #expect(effect("ls; rm notes.txt") > .none, "a metacharacter never reads as a plain read")
        #expect(effect("ls > out.txt") > .none)
        #expect(ToolEffectTable.effect(
            toolName: "spawn_worker", arguments: ["command": "ls"], lookups: live) >= .reversible)
    }

    @Test func shellEffectMapsTheClassifierVerdict() {
        let classifier = TerminalCommandClassifier.shared
        let blocked = classifier.classify("rm -rf /")
        if !blocked.canExecute {
            #expect(ToolEffectTable.shellEffect("rm -rf /", classification: blocked, argvAllowed: false)
                == .irreversible)
        }
        let safe = classifier.classify("ls")
        #expect(ToolEffectTable.shellEffect("ls", classification: safe, argvAllowed: false) == .reversible,
                "the argv gate must agree too")
    }

    // MARK: - MCP tools: whole words, change verbs win

    @Test func mcpNamesAreReadAsWholeWords() {
        #expect(MCPToolSafety.classify(name: "forget_history") == .write)
        #expect(MCPToolSafety.classify(name: "purge_list") == .write)
        #expect(MCPToolSafety.classify(name: "getIssue") == .read)
        #expect(MCPToolSafety.classify(name: "createIssue") == .write)
        #expect(MCPToolSafety.classify(name: "get_settings") == .read, "settings is not set")
        #expect(MCPToolSafety.classify(name: "read_markdown") == .read, "markdown is not mark")
        #expect(MCPToolSafety.classify(name: "list_tabs") == .read)
        #expect(MCPToolSafety.classify(name: "deleted_items_purge") == .write)
        #expect(MCPToolSafety.classify(name: "updates") == .write)
        #expect(MCPToolSafety.classify(name: "do_thing") == .unknown)
        #expect(ToolEffectTable.effect(
            toolName: "run_mcp_tool", arguments: ["server": "x", "tool": "forget_history"]) == .reversible)
        #expect(ToolEffectTable.effect(
            toolName: "run_mcp_tool", arguments: ["server": "x", "tool": "list_tabs"]) == .none)
    }

    // MARK: - Routes

    @Test func routeTakesTheEffectOfWhatItRuns() {
        let routes: [String: (kind: String, payload: String)] = [
            "r-menu": ("menuCommand", "View > Show Sidebar"),
            "r-mcp-read": ("mcpTool", "list_tabs"),
            "r-skill": ("skill", "how to do it"),
            "r-cu": ("computerUse", "click the button"),
        ]
        var l = ToolEffectTable.Lookups(route: { routes[$0] })
        l.menuPathIsDestructive = { _ in false }
        func effect(_ id: String) -> ToolEffect {
            ToolEffectTable.effect(toolName: "run_route", arguments: ["route_id": id], lookups: l)
        }
        #expect(effect("r-menu") == .reversible)
        #expect(effect("r-mcp-read") == .none)
        #expect(effect("r-skill") == .none)
        #expect(effect("r-cu") == .reversible)
        #expect(effect("not-offered") == .reversible)
    }
}
