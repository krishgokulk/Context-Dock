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

    /// `callTool` accepts every name and alias in `DoraXMCPServer.acceptedToolNames`.
    @Test func everyAliasTheMCPServerAcceptsHasAnEffect() {
        let accepted = DoraXMCPServer.acceptedToolNames
        #expect(!accepted.isEmpty)
        for name in accepted {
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

    /// The two run_capability checks used to disagree on unknown ids; both read the table now.
    @Test func anUnknownCapabilityIdIsAChange() {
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
        #expect(!blocked.canExecute, "the classifier blocks this today; the mapping below relies on it")
        #expect(ToolEffectTable.shellEffect("rm -rf /", classification: blocked, argvAllowed: false)
            == .irreversible)
        let safe = classifier.classify("ls")
        #expect(safe.shouldAutoExecute)
        #expect(ToolEffectTable.shellEffect("ls", classification: safe, argvAllowed: true) == .none)
        #expect(ToolEffectTable.shellEffect("ls", classification: safe, argvAllowed: false) == .reversible,
                "the argv gate must agree too")
    }

    // MARK: - MCP tools: whole words, change verbs win

    @Test func mcpNamesAreReadAsWholeWords() {
        // Reads: first word a read verb, no unambiguous change verb anywhere.
        for name in [
            "getIssue", "get_settings", "read_markdown", "list_tabs", "search_items",
            "get_status", "list_recent_chats", "get_saved_tracks", "list_closed_issues",
            "list_shared_drives", "list_assigned_issues", "get_sync_status",
            "get_empty_folders", "list_set_members",
        ] {
            #expect(MCPToolSafety.classify(name: name) == .read, "\(name)")
        }
        // Writes: a leading change verb, or an unambiguous one anywhere.
        for name in [
            "createIssue", "get_or_create_item", "delete_message", "deleted_items_purge",
            "updates", "sync_folder", "share_document", "post_comment", "pushes_branch",
        ] {
            #expect(MCPToolSafety.classify(name: name) == .write, "\(name)")
        }
        // Not provably a read: needs approval.
        for name in [
            "forget_history", "purge_list", "overwrite_history", "autorun_status",
            "bulkdelete_list", "do_thing", "safari_list_tabs",
        ] {
            #expect(MCPToolSafety.classify(name: name) != .read, "\(name)")
        }
        #expect(ToolEffectTable.effect(
            toolName: "run_mcp_tool", arguments: ["server": "x", "tool": "forget_history"]) == .reversible)
        #expect(ToolEffectTable.effect(
            toolName: "run_mcp_tool", arguments: ["server": "x", "tool": "list_tabs"]) == .none)
    }

    // MARK: - Routes

    /// Payloads in the shapes ChatRouteResolver builds: an MCP route is "server\u{1}tool", and
    /// an adapterAction route can carry a capability id.
    @Test func routeTakesTheEffectOfWhatItRuns() {
        let routes: [String: (kind: String, payload: String)] = [
            "r-menu": ("menuCommand", "View > Show Sidebar"),
            "r-mcp-read": ("mcpTool", "safari\u{1}list_tabs"),
            "r-mcp-server-read-word": ("mcpTool", "search\u{1}do_thing"),
            "r-cap-low": ("adapterAction", "files.list"),
            "r-cap-critical": ("adapterAction", "trash.empty"),
            "r-adapter": ("adapterAction", "yt-pip"),
            "r-cli": ("cli", "ls"),
            "r-skill": ("skill", "how to do it"),
            "r-cu": ("computerUse", "click the button"),
        ]
        let l = ToolEffectTable.Lookups(
            capabilityRisk: { ["files.list": .low, "trash.empty": .critical][$0] },
            adapterActionIsDestructive: { ["yt-pip": false][$0] },
            route: { routes[$0] },
            menuPathIsDestructive: { _ in false },
            shellEffect: { $0 == "ls" ? .none : .reversible })
        func effect(_ id: String) -> ToolEffect {
            ToolEffectTable.effect(toolName: "run_route", arguments: ["route_id": id], lookups: l)
        }
        #expect(effect("r-menu") == .reversible)
        #expect(effect("r-mcp-read") == .none)
        #expect(effect("r-mcp-server-read-word") == .reversible, "the server's name is not judged")
        #expect(effect("r-cap-low") == .none)
        #expect(effect("r-cap-critical") == .irreversible)
        #expect(effect("r-adapter") == .reversible)
        #expect(effect("r-cli") == .none)
        #expect(effect("r-skill") == .none)
        #expect(effect("r-cu") == .reversible)
        #expect(effect("not-offered") == .reversible)
        #expect(ToolEffectTable.effect(toolName: "app_chat_history", arguments: [:]) == .none)

        let annotatedLookups = ToolEffectTable.Lookups(
            route: { $0 == "r-mcp-annotated" ? ("mcpTool", "safari\u{1}read_page") : nil },
            mcpAnnotations: { $0 == "read_page" ? (readOnlyHint: false, destructiveHint: true) : (nil, nil) })
        #expect(
            ToolEffectTable.effect(
                toolName: "run_route", arguments: ["route_id": "r-mcp-annotated"],
                lookups: annotatedLookups) == .irreversible)
    }
}
