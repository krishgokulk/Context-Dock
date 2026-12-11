// DoraXMCPServer+Receipts.swift
// Context-Dock
//
// Builds canonical `DoraXActionReceipt` entries for tools executed through the local
// DoraX MCP server (`ClaudeCodeCLIService`, external MCP clients, etc.).

import Foundation

extension DoraXMCPServer {
    nonisolated static let nestedAskToolNames: Set<String> = [
        "ask", "dorax_ask", "context_dock_ask",
    ]

    nonisolated static func mcpActionReceipt(
        name: String,
        arguments: [String: Any],
        output: String
    ) -> DoraXActionReceipt {
        let command: String
        switch name {
        case "dorax_run_capability":
            let cap = (arguments["capability_id"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            command = cap.isEmpty ? name : "\(name)(\(cap))"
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
        return DoraXActionReceipt(
            command: command,
            output: output,
            success: !isMCPToolFailureOutput(output),
            isVerification: name == "verify_outcome"
        )
    }

    nonisolated private static func isMCPToolFailureOutput(_ output: String) -> Bool {
        let prefixes = [
            "Did not run — ",
            "Not fetched — ",
            "Unknown tool ",
            "Unknown action ",
            "This turn has ended",
            "Couldn't ",
            "Screenshot failed — ",
            "Capabilities are unavailable",
            "Menu commands are unavailable",
            "Menu commands unavailable.",
            "Running commands is unavailable",
            "Reading web pages is unavailable",
            "No target or active application",
            "Both ",
            "capability_id is required",
            "text is required",
            "Script code is required",
            "dorax_read_url is only available",
            "dorax_run_command is only available",
        ]
        return prefixes.contains { output.hasPrefix($0) }
    }
}
