// DoraXMCPServer+Receipts.swift
// Context-Dock
//
// Builds canonical `DoraXActionReceipt` entries for tools executed through the local
// DoraX MCP server (`ClaudeCodeCLIService`, external MCP clients, etc.).

import Foundation
import Synchronization

nonisolated final class MCPCallOutcomeBox: Sendable {
    @TaskLocal static var current: MCPCallOutcomeBox?
    private let state = Mutex<Bool?>(nil)

    func record(_ success: Bool) {
        state.withLock { $0 = success }
    }

    var value: Bool? {
        state.withLock { $0 }
    }
}

extension DoraXMCPServer {
    nonisolated static let nestedAskToolNames: Set<String> = [
        "ask", "dorax_ask", "context_dock_ask",
    ]

    nonisolated static func noteCallOutcome(_ success: Bool) {
        MCPCallOutcomeBox.current?.record(success)
    }

    nonisolated static func mcpActionReceipt(
        name: String,
        arguments: [String: Any],
        output: String,
        explicitSuccess: Bool? = nil
    ) -> DoraXActionReceipt {
        let command: String
        switch name {
        case "dorax_run_capability":
            let cap = (arguments["capability_id"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            command = cap.isEmpty ? name : "\(name)(\(cap))"
        case "read_data", "dorax_read_data", "context_dock_read_data":
            let cap = (arguments["source"] as? String ?? arguments["capability_id"] as? String ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            command = cap.isEmpty ? name : "\(name)(\(cap))"
        case "look", "dorax_look", "context_dock_look":
            let mode = (arguments["mode"] as? String ?? "elements").trimmingCharacters(in: .whitespacesAndNewlines)
            command = mode.isEmpty ? name : "\(name)(\(mode))"
        case "dorax_run_menu_command":
            let app = (arguments["app"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let path = (arguments["path"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            command = (!app.isEmpty && !path.isEmpty) ? "\(name)(\(app) ▸ \(path))" : name
        case "dorax_run_command":
            let cmd = (arguments["command"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            command = cmd.isEmpty ? name : "\(name)(\(String(cmd.prefix(80))))"
        case "dorax_read_url":
            let url = (arguments["url"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            command = url.isEmpty ? name : "\(name)(\(String(url.prefix(80))))"
        case "dorax_run_shortcut":
            let shortcut = (arguments["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            command = shortcut.isEmpty ? name : "\(name)(\(shortcut))"
        case "do", "dorax_do", "context_dock_do":
            let action = (arguments["action"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let target = (arguments["target"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            command = (!action.isEmpty && !target.isEmpty) ? "\(name)(\(action), \(String(target.prefix(60))))" : name
        default:
            command = name
        }
        let succeeded: Bool
        if output.contains(PrivateContextPolicy.withheldToolResult) {
            succeeded = false
        } else if let explicitSuccess {
            succeeded = explicitSuccess
        } else {
            succeeded = !isMCPToolFailureOutput(output)
        }
        return DoraXActionReceipt(
            command: command,
            output: output,
            success: succeeded,
            isVerification: name == "verify_outcome"
        )
    }

    nonisolated private static func isMCPToolFailureOutput(_ output: String) -> Bool {
        let prefixes = [
            "Did not run — ",
            "Not fetched — ",
            "Not read: ",
            "Withheld — ",
            "Unknown tool ",
            "Unknown action ",
            "This turn has ended",
            "Couldn't ",
            "I couldn't ",
            "Screenshot failed — ",
            "Capabilities are unavailable",
            "Menu commands are unavailable",
            "Menu commands unavailable.",
            "Running commands is unavailable",
            "Running commands is not available",
            "Reading web pages is unavailable",
            "No target or active application",
            "No accessible menu bar found",
            "Both ",
            "Data source / capability_id is required",
            "capability_id is required",
            "text is required",
            "query is required",
            "Script code is required",
            "dorax_find_files needs a query",
            "dorax_ask needs a query",
            "dorax_read_url is only available",
            "dorax_run_command is only available",
        ]
        return prefixes.contains { output.hasPrefix($0) }
    }
}
