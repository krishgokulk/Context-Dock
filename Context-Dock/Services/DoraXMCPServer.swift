// DoraXMCPServer.swift
// Context-Dock
//
// Lets any coding agent ask what is on the user's screen.
//
// Claude Code, Codex and Gemini live in a terminal. They can read a repository and run
// commands, and they cannot see the app the user is testing, the text they selected, or
// the page in front of them. When the answer is on screen, the user has to become the
// courier: notice it, capture it, describe it, paste it.
//
// The bridge in ClaudeCodeBridge solved that in one direction — this app pushes a
// question to Claude Code. This is the other direction, and it is the more useful one:
// the agent pulls, mid-task, as often as it needs, without the user doing anything. And
// because MCP is a standard rather than a vendor's API, the same server answers Codex and
// Gemini too.
//
// Streamable HTTP on the loopback interface, rather than a stdio server: a stdio server
// would have to be a second process the agent spawns, and this app must already be
// running to see anything. It is the running app that has the accessibility permission
// and the window state, so it is the running app that should answer.
//
// Two things are deliberate:
//
// - **Off until switched on.** A server that starts itself and listens for requests about
//   the user's screen, without being asked, is not something to default to.
// - **A bearer token, checked on every request.** Loopback is not a permission boundary —
//   every process on the Mac can reach 127.0.0.1. Without a token, any of them could take
//   a screenshot through this.

import AppKit
import Combine
import Foundation
import Network
import OSLog

/// Somewhere for a turn's live steps to land while it runs.
///
/// `onStatus` is called from whichever stage is speaking, on whichever actor it happens to be
/// on, so the collector locks rather than assuming the main one.
final class StepCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var collected: [String] = []

    func append(_ step: String) {
        lock.lock()
        defer { lock.unlock() }
        guard !collected.contains(step) else { return }
        collected.append(step)
    }

    var steps: [String] {
        lock.lock()
        defer { lock.unlock() }
        return collected
    }
}

@MainActor
final class DoraXMCPServer: ObservableObject {
    static let shared = DoraXMCPServer()

    private init() {}

    private let log = Logger(subsystem: "com.krishgokul.ContextDock", category: "MCP")

    static let enabledKey = "doraxMCPServerEnabled"
    private static let tokenKey = "doraxMCPServerToken"

    /// Fixed so the command a user copies once keeps working across restarts.
    static let port: UInt16 = 8213

    @Published private(set) var isRunning = false
    @Published private(set) var lastRequest: String?

    private var listener: NWListener?

    /// The app chat the connected CLI is currently answering, set by `ClaudeCodeCLIService`
    /// around a turn. It is what scopes `dorax_run_capability` to that thread's app — the
    /// same boundary the in-app tool loop enforces — without trusting the model to say so.
    /// One turn at a time: a second concurrent CLI turn overwrites it.
    struct CapabilityTurn {
        var scope: GeneralChatScope?
        var grantedApps: [String: String] = [:]
        var userRequest: String = ""
        var onProgress: (@Sendable (String) -> Void)?
    }
    var capabilityTurn: CapabilityTurn?

    /// Minted once and kept. Regenerating per launch would invalidate the command the user
    /// already registered with their agent.
    static var token: String {
        if let existing = UserDefaults.standard.string(forKey: tokenKey), !existing.isEmpty {
            return existing
        }
        let fresh = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        UserDefaults.standard.set(fresh, forKey: tokenKey)
        return fresh
    }

    /// What the user pastes into their agent to connect it.
    static var registrationCommand: String {
        "claude mcp add --transport http context-dock http://127.0.0.1:\(port)/mcp "
            + "--header \"Authorization: Bearer \(token)\""
    }

    static var endpointURL: String {
        "http://127.0.0.1:\(port)/mcp"
    }

    /// Formatted JSON snippet for Claude Desktop, Cursor, Zed, or other MCP clients.
    static var jsonConfigurationSnippet: String {
        """
        {
          "mcpServers": {
            "context-dock": {
              "type": "http",
              "url": "http://127.0.0.1:\(port)/mcp",
              "headers": {
                "Authorization": "Bearer \(token)"
              }
            }
          }
        }
        """
    }

    // MARK: - Lifecycle

    func startIfEnabled(defaults: UserDefaults = .standard) {
        guard defaults.bool(forKey: Self.enabledKey) else { return }
        start()
    }

    func start() {
        guard !AppDelegate.isHostingTests else { return }
        guard listener == nil else { return }
        do {
            let parameters = NWParameters.tcp
            // Loopback only. This answers questions about the user's screen; it has no
            // business being reachable from the network.
            parameters.requiredLocalEndpoint = NWEndpoint.hostPort(
                host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: Self.port)!)
            parameters.allowLocalEndpointReuse = true

            let listener = try NWListener(using: parameters)
            listener.newConnectionHandler = { [weak self] connection in
                connection.start(queue: .main)
                Task { @MainActor in self?.receive(on: connection, buffer: Data()) }
            }
            listener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    switch state {
                    case .ready:
                        self?.isRunning = true
                        self?.log.notice("listening on 127.0.0.1:\(Self.port, privacy: .public)")
                    case .failed(let error):
                        self?.isRunning = false
                        self?.log.notice("failed: \(error.localizedDescription, privacy: .public)")
                        self?.stop()
                    case .cancelled:
                        self?.isRunning = false
                    default:
                        break
                    }
                }
            }
            listener.start(queue: .main)
            self.listener = listener
        } catch {
            log.notice("could not start: \(error.localizedDescription, privacy: .public)")
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        isRunning = false
    }

    // MARK: - HTTP

    private func receive(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) {
            [weak self] data, _, isComplete, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }

            Task { @MainActor in
                guard error == nil else { connection.cancel(); return }

                // Keep reading until the whole body named by Content-Length has arrived —
                // a JSON-RPC request larger than one TCP segment is otherwise parsed as
                // truncated JSON and rejected.
                guard let request = Self.parseRequest(buffer) else {
                    if isComplete { connection.cancel() } else {
                        self.receive(on: connection, buffer: buffer)
                    }
                    return
                }
                let response = await self.handle(request)
                connection.send(
                    content: response,
                    completion: .contentProcessed { _ in connection.cancel() })
            }
        }
    }

    private struct Request {
        let authorization: String?
        /// `X-DoraX-Turn`: present only on requests from a CLI turn DoraX itself launched.
        var turnKey: String? = nil
        /// `X-DoraX-Turn-Id`: which live turn of DoraX's own CLI this call belongs to.
        var turnID: String? = nil
        /// `X-DoraX-Nested`: the CLI turn was launched by an attended `dorax_ask` (see
        /// `insideAttendedAsk`).
        var nested = false
        let body: Data
    }

    private static func parseRequest(_ buffer: Data) -> Request? {
        guard let separator = buffer.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let head = String(decoding: buffer[..<separator.lowerBound], as: UTF8.self)
        let body = buffer[separator.upperBound...]

        var contentLength = 0
        var authorization: String?
        var turnKey: String?
        var turnID: String?
        var nested = false
        for line in head.components(separatedBy: "\r\n").dropFirst() {
            let parts = line.split(separator: ":", maxSplits: 1).map {
                $0.trimmingCharacters(in: .whitespaces)
            }
            guard parts.count == 2 else { continue }
            switch parts[0].lowercased() {
            case "content-length": contentLength = Int(parts[1]) ?? 0
            case "authorization": authorization = parts[1]
            case attendedHeader.lowercased(): turnKey = parts[1]
            case turnIDHeader.lowercased(): turnID = parts[1]
            case nestedHeader.lowercased(): nested = parts[1] == "1"
            default: break
            }
        }
        guard body.count >= contentLength else { return nil }
        return Request(
            authorization: authorization, turnKey: turnKey, turnID: turnID, nested: nested,
            body: Data(body.prefix(contentLength)))
    }

    private static func httpResponse(status: String, json: Any?) -> Data {
        var body = Data()
        if let json {
            body = (try? JSONSerialization.data(withJSONObject: json)) ?? Data()
        }
        let head = """
            HTTP/1.1 \(status)\r
            Content-Type: application/json\r
            Content-Length: \(body.count)\r
            Connection: close\r
            \r\n
            """
        return Data(head.utf8) + body
    }

    // MARK: - JSON-RPC

    private func handle(_ request: Request) async -> Data {
        guard request.authorization == "Bearer \(Self.token)" else {
            log.notice("rejected: bad token")
            return Self.httpResponse(status: "401 Unauthorized", json: nil)
        }
        guard let message = try? JSONSerialization.jsonObject(with: request.body)
            as? [String: Any],
            let method = message["method"] as? String
        else {
            return Self.httpResponse(status: "400 Bad Request", json: nil)
        }

        // A notification carries no id and expects no result — answering one with a
        // JSON-RPC response is a protocol error, not just noise.
        guard let id = message["id"] else {
            return Self.httpResponse(status: "202 Accepted", json: nil)
        }

        let attended = Self.isAttendedCaller(turnKey: request.turnKey)
        let suppliedTurnID = request.turnID?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasSuppliedTurnID = !(suppliedTurnID?.isEmpty ?? true)
        // Which turn this call belongs to, for the outbound and read-only gates: only a request
        // carrying the attended key AND the id of a turn that is still live has one. When a
        // turn id was supplied and is no longer live (ended or evicted), `callTool` and
        // `tools/list` fail closed.
        let turn = attended ? AgentToolRegistry.shared.liveTurn(id: suppliedTurnID) : nil
        let turnState = AgentToolRegistry.shared.turnState(for: turn)
        let allowWrites = hasSuppliedTurnID
            ? (turnState.map { $0.effect == .write && !$0.surfaceReadsOnly } ?? false)
            : (turnState.map { $0.effect == .write && !$0.surfaceReadsOnly } ?? true)
        log.notice("\(method, privacy: .public) attended=\(attended, privacy: .public)")
        lastRequest = method

        let result: Any
        switch method {
        case "initialize":
            result = [
                "protocolVersion": "2025-06-18",
                "capabilities": ["tools": [:] as [String: Any]],
                "serverInfo": ["name": "context-dock", "version": "2.0.0"],
            ]

        case "tools/list":
            result = [
                "tools": Self.toolDefinitions(
                    attended: attended, liveTurn: turn != nil,
                    mayRunCommands: ClaudeCodeCLIService.mayRunCommands(turnID: turn?.id),
                    allowWrites: allowWrites)
            ]

        case "tools/call":
            let params = message["params"] as? [String: Any] ?? [:]
            let name = params["name"] as? String ?? ""
            let arguments = params["arguments"] as? [String: Any] ?? [:]
            lastRequest = name
            let text = await callTool(
                named: name, arguments: arguments, attended: attended, turn: turn,
                nested: request.nested, suppliedTurnID: request.turnID)
            result = ["content": [["type": "text", "text": text]]]

        default:
            return Self.httpResponse(
                status: "200 OK",
                json: [
                    "jsonrpc": "2.0", "id": id,
                    "error": ["code": -32601, "message": "Unknown method \(method)"],
                ])
        }

        return Self.httpResponse(
            status: "200 OK", json: ["jsonrpc": "2.0", "id": id, "result": result])
    }

    // MARK: - Handing this server to a CLI

    /// The header that marks a request as coming from a CLI turn DoraX launched itself.
    static let attendedHeader = "X-DoraX-Turn"

    /// The header that says which live turn of DoraX's own CLI a call belongs to. Minted per
    /// CLI turn (`AgentToolRegistry.beginTurn`) and written into that turn's own MCP config, so
    /// two CLI turns at once never share what they have read.
    static let turnIDHeader = "X-DoraX-Turn-Id"

    /// Marks the MCP config of a CLI turn that an attended `dorax_ask` launched. That nested
    /// turn runs on the chat's provider — the Claude Code CLI again — and was handed
    /// `dorax_ask` again, so each level started another CLI until the timeouts stacked up
    /// (six asks, minutes and a pile of tokens for one Mail question). A nested turn keeps
    /// every other DoraX tool; only its `dorax_ask` is refused (`askRefusal`).
    static let nestedHeader = "X-DoraX-Nested"

    /// Set while an attended `dorax_ask` runs its DoraX turn. The CLI that turn launches writes
    /// its config inside this task, so `writeCLIConfig` sees it and adds `nestedHeader`; the
    /// CLI's own HTTP calls arrive on other tasks, which is why the mark travels as a header.
    @TaskLocal static var insideAttendedAsk = false

    /// The refusal a nested turn's `dorax_ask` gets at once, or nil when it may run.
    static func askRefusal(nested: Bool) -> String? {
        guard nested else { return nil }
        return "dorax_ask is not available here: this turn is already DoraX answering an "
            + "earlier dorax_ask, and asking again would only start another copy of the same "
            + "turn. Use the other dorax tools directly, or answer with what you have."
    }

    /// Minted per app launch and only ever written into the config DoraX hands its own CLI.
    /// The bearer token says a caller may talk to this server; this says the user is at the
    /// keyboard in the chat that started the turn, so its approvals are shown, not refused.
    /// An agent registered with `claude mcp add` never has it and stays unattended.
    static let attendedTurnKey = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        .lowercased()

    /// True only for DoraX's own CLI turns. Anything else — no header, a stale key from an
    /// earlier launch — is an unknown caller and runs unattended.
    static func isAttendedCaller(turnKey: String?) -> Bool {
        turnKey == attendedTurnKey
    }

    /// Writes the MCP config the Claude Code CLI is launched with, and returns its path.
    ///
    /// A file rather than an inline `--mcp-config` string, because the token is a bearer
    /// credential for everything this server exposes and argv is world-readable: passed on the
    /// command line it would sit in every `ps` listing on the Mac. The file is owner-only.
    ///
    /// Rewritten on every launch rather than cached, so rotating the token cannot leave a
    /// stale file authorising nothing while the CLI reports a connection failure the user
    /// cannot explain.
    ///
    /// `turn` names the live turn this config belongs to. It gets its own file (so two CLI turns
    /// at once do not overwrite each other's) and a header carrying the turn's id; the caller
    /// deletes it when the turn ends.
    static func writeCLIConfig(turn: AgentTurnToken? = nil) -> URL? {
        let nested = insideAttendedAsk
        guard let directory = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Context-Dock")
        else { return nil }
        try? FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)

        let url = directory.appendingPathComponent(
            // A nested turn may share its parent's turn record; its own file keeps the parent's
            // config from being rewritten with the nested mark.
            turn.map { "claude-mcp-config-\($0.id.uuidString)\(nested ? "-nested" : "").json" }
                ?? "claude-mcp-config\(nested ? "-nested" : "").json")
        var headers: [String: String] = [
            "Authorization": "Bearer \(token)",
            attendedHeader: attendedTurnKey,
        ]
        if let turn { headers[turnIDHeader] = turn.id.uuidString }
        if nested { headers[nestedHeader] = "1" }
        let config: [String: Any] = [
            "mcpServers": [
                "context-dock": [
                    "type": "http",
                    "url": "http://127.0.0.1:\(port)/mcp",
                    "headers": headers,
                ],
                serverName: [
                    "type": "http",
                    "url": "http://127.0.0.1:\(port)/mcp",
                    "headers": headers,
                ]
            ]
        ]
        guard let data = try? JSONSerialization.data(
            withJSONObject: config, options: [.prettyPrinted])
        else { return nil }

        do {
            try data.write(to: url, options: [.atomic])
            try FileManager.default.setAttributes(
                [.posixPermissions: NSNumber(value: Int16(0o600))], ofItemAtPath: url.path)
        } catch {
            return nil
        }
        return url
    }

    /// The name the CLI knows this server by, and therefore the prefix its tools carry:
    /// `mcp__dorax__dorax_selection`.
    static let serverName = "dorax"

    // MARK: - Tools

    /// A turn DoraX launched is told its approvals reach the user; an outside agent is told
    /// they are refused. Each description has to match what the call will actually do.
    ///
    /// `liveTurn`: the call belongs to a CLI turn DoraX is running now, so the outbound gate has
    /// its taint and can ask in its chat. Only those get the network (`dorax_read_url`), and
    /// the shell (`dorax_run_command`) only where `mayRunCommands` — the CLI's own were taken
    /// away in a private chat (E1c) and the user's access level grants one.
    static func toolDefinitions(
        attended: Bool, liveTurn: Bool = false, mayRunCommands: Bool = false,
        allowWrites: Bool = true
    ) -> [[String: Any]] {
        let listed: [[String: Any]]
        if !attended {
            listed = baseToolDefinitions
        } else {
            var extra: [[String: Any]] = []
            if liveTurn { extra.append(readURLDefinition) }
            if liveTurn, mayRunCommands, allowWrites { extra.append(runCommandDefinition) }
            listed = (baseToolDefinitions + extra).map { tool in
                guard tool["name"] as? String == "dorax_ask" else { return tool }
                var tool = tool
                tool["description"] =
                    "Ask DoraX's own assistant to answer or do something on the user's Mac — a "
                    + "setting's state, the volume, an app action — and get back its answer, the "
                    + "steps it took and the receipts of what it ran. Anything that changes "
                    + "something shows the user DoraX's approval sheet and runs only if they "
                    + "approve; a denial comes back in the answer."
                return tool
            }
        }
        guard !allowWrites else { return listed }
        return listed.filter { tool in
            guard let name = tool["name"] as? String else { return true }
            if name == "dorax_run_capability" { return true }
            return !ToolEffectTable.effect(toolName: name, arguments: [:]).changesSomething
        }
    }

    private static let readURLDefinition: [String: Any] = [
        "name": "dorax_read_url",
        "description":
            "Fetch a web page by URL and read it as Markdown, through DoraX. Use this for every "
            + "web address in this chat — you have no fetch tool of your own here. When this "
            + "chat holds the user's private data and text they did not write, DoraX asks them "
            + "before contacting the host; a refusal comes back as the result. Read-only.",
        "inputSchema": [
            "type": "object",
            "properties": [
                "url": ["type": "string", "description": "The full URL, including https://."],
                "focus": [
                    "type": "string",
                    "description": "Optional: what you are looking for on that page.",
                ],
            ] as [String: Any],
            "required": ["url"],
        ],
    ]

    private static let runCommandDefinition: [String: Any] = [
        "name": "dorax_run_command",
        "description":
            "Run a shell command on the user's Mac through DoraX and get its output. Use this "
            + "instead of a shell of your own — you have none in this chat. DoraX's approval "
            + "applies: a command that changes something, or that could reach the network once "
            + "this chat holds private data, is shown to the user first.",
        "inputSchema": [
            "type": "object",
            "properties": [
                "command": ["type": "string", "description": "The exact shell command."],
                "purpose": ["type": "string", "description": "One line: what it does."],
                "requires_approval": [
                    "type": "boolean",
                    "description": "True when it modifies files, installs software, or "
                        + "cannot be undone.",
                ],
            ] as [String: Any],
            "required": ["command", "purpose"],
        ],
    ]

    private static let baseToolDefinitions: [[String: Any]] = [
        [
            "name": "look",
            "description":
                "Observe the active app window: returns interactive UI element IDs [e1, e2...] "
                + "with roles and labels, or live menu bar items. Optional mode: 'screen' for OCR on canvas apps, "
                + "or 'menus' for the full menu bar hierarchy.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "app": [
                        "type": "string",
                        "description": "App name or bundle id. Defaults to the frontmost active app.",
                    ],
                    "mode": [
                        "type": "string",
                        "enum": ["elements", "menus", "screen"],
                        "description": "'elements' (default) reads window UI elements; 'menus' reads menu bar items; 'screen' performs vision OCR.",
                    ],
                    "reason": [
                        "type": "string",
                        "description": "Short explanation of why you are inspecting the window.",
                    ],
                ] as [String: Any],
            ],
        ],
        [
            "name": "do",
            "description":
                "Act on an element or menu in the target app: click a button/tab by element ID, "
                + "type text into a focused field, or trigger a menu bar item.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "app": [
                        "type": "string",
                        "description": "App name or bundle id. Defaults to the frontmost app.",
                    ],
                    "action": [
                        "type": "string",
                        "enum": ["click", "type", "focus", "menu"],
                        "description": "The action to perform: 'click', 'type', 'focus', or 'menu'.",
                    ],
                    "target": [
                        "type": "string",
                        "description": "Element ID from look (e.g. 'e1', 'e2') or menu path (e.g. 'File > New Tab').",
                    ],
                    "text": [
                        "type": "string",
                        "description": "Text to enter (required when action is 'type').",
                    ],
                    "reason": [
                        "type": "string",
                        "description": "One line explaining the action for user consent.",
                    ],
                ] as [String: Any],
                "required": ["action", "target"],
            ],
        ],
        [
            "name": "script",
            "description":
                "Execute synthesized AppleScript or JavaScript for Automation (JXA) against an application. "
                + "Subject to macOS Apple Events permissions and safety verification.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "app": [
                        "type": "string",
                        "description": "Target app name or bundle id.",
                    ],
                    "language": [
                        "type": "string",
                        "enum": ["applescript", "jxa"],
                        "description": "Scripting language: 'applescript' (default) or 'jxa'.",
                    ],
                    "code": [
                        "type": "string",
                        "description": "The AppleScript or JXA script source to execute.",
                    ],
                ] as [String: Any],
                "required": ["code"],
            ],
        ],
        [
            "name": "read_data",
            "description":
                "Direct, zero-latency headless data reader for macOS applications (Messages, Notes, Safari, Mail, Reminders, Calendar). "
                + "Examples: 'messages.recent', 'messages.search', 'notes.recent', 'notes.search', 'safari.currentTab', "
                + "'safari.pageContent', 'safari.listTabs', 'safari.switchTab', 'mail.unread', 'mail.search', 'reminders.list', 'calendar.todayEvents'.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "source": [
                        "type": "string",
                        "description": "Capability ID, e.g. 'messages.recent', 'notes.recent', 'safari.currentTab', 'mail.unread', 'mail.search', 'reminders.list', 'calendar.todayEvents'.",
                    ],
                    "input": [
                        "type": "object",
                        "description": "Input parameters for the capability as key-value pairs (e.g. {\"query\": \"meeting\"}).",
                    ],
                ] as [String: Any],
                "required": ["source"],
            ],
        ],
        [
            "name": "ask",
            "description":
                "Ask Context-Dock's native AI assistant to carry out a goal, answer a question, or inspect the user's Mac. "
                + "Context-Dock handles multi-step tool execution, verified read-backs, and safety checks.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "query": [
                        "type": "string",
                        "description": "The goal or question worded in natural language.",
                    ],
                    "app": [
                        "type": "string",
                        "description": "Optional app name or bundle id to scope the request to.",
                    ],
                ] as [String: Any],
                "required": ["query"],
            ],
        ],
        [
            "name": "dorax_remember",
            "description":
                "Save a durable user preference, habit, fact, or standing instruction into DoraX's long-term memory "
                + "(preferences.md, tasks.md, projects.md, or app-specific memory). Call this IMMEDIATELY "
                + "whenever the user asks you to remember something, says 'remember that...', 'my preference is...', "
                + "or sets a standing instruction. NEVER use a shell command or write markdown files to ~/.claude "
                + "to store memory.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "text": [
                        "type": "string",
                        "description": "The exact fact, preference, or instruction to remember, in the user's terms.",
                    ],
                    "app": [
                        "type": "string",
                        "description": "Optional app name or bundle id if this memory applies only to a specific app.",
                    ],
                ] as [String: Any],
                "required": ["text"],
            ],
        ],
        [
            "name": "dorax_list_capabilities",
            "description":
                "List the DoraX capabilities registered for an app (id, input fields, risk), "
                + "e.g. mail.search(sender, subject, day, unreadOnly, limit). Call this FIRST "
                + "when the user asks about an app's own data — mail, messages, notes, "
                + "calendar — before reaching for a shell command or AppleScript.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "app": [
                        "type": "string",
                        "description": "App name or bundle id. Defaults to the chat's app, "
                            + "else the frontmost app.",
                    ]
                ] as [String: Any],
            ],
        ],
        [
            "name": "dorax_run_capability",
            "description":
                "Run a DoraX capability from dorax_list_capabilities, e.g. capability_id "
                + "\"mail.search\" with input {\"sender\": \"okula\"}. Reads run at once; "
                + "anything that changes or sends shows the user an approval card first, so do "
                + "not ask for permission yourself. Prefer this over dorax_run_command, "
                + "osascript or any shell route whenever a capability fits.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "capability_id": ["type": "string", "description": "Exact id, e.g. mail.search."],
                    "input": [
                        "type": "object",
                        "description": "Field values by the names dorax_list_capabilities gave. {} if none.",
                    ],
                    "explanation": [
                        "type": "string",
                        "description": "One line on why, shown on the approval card.",
                    ],
                    "app": [
                        "type": "string",
                        "description": "App name or bundle id; only needed outside an app chat.",
                    ],
                ] as [String: Any],
                "required": ["capability_id"],
            ],
        ],
        [
            "name": "dorax_frontmost_app",
            "description":
                "What the user is looking at right now on their Mac: the frontmost app, its "
                + "window title, and the document or URL it has open. Call this when a question "
                + "depends on what is on screen rather than what is in the repository.",
            "inputSchema": ["type": "object", "properties": [:] as [String: Any]],
        ],
        [
            "name": "dorax_selection",
            "description":
                "The text the user currently has selected, in any app, plus any files selected "
                + "in Finder. Call this when the user refers to \"this\" — this error, this "
                + "function, these files — without pasting it.",
            "inputSchema": ["type": "object", "properties": [:] as [String: Any]],
        ],
        [
            "name": "dorax_screenshot",
            "description":
                "Last-resort visual fallback. Prefer dorax_ask and app text capabilities for "
                + "readable content such as mail bodies; call this only when text tools return "
                + "nothing useful or the task is inherently visual. Takes a screenshot and "
                + "returns its path for rendering bugs, crash dialogs, or visual verification.",
            "inputSchema": ["type": "object", "properties": [:] as [String: Any]],
        ],
        [
            "name": "dorax_run_menu_command",
            "description":
                "Click a menu command in a Mac app on the user's behalf — app: \"Claude\", "
                + "path: \"Claude > Check for Updates…\". The user is shown the exact app and "
                + "menu path and must approve it before anything is clicked; a path that does "
                + "not exist in the app's menus is refused. Call this when the user has asked "
                + "for something the app itself does through its menus and no repository or "
                + "shell route can do it.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "app": ["type": "string", "description": "The app's name."],
                    "path": [
                        "type": "string",
                        "description": "Menu path, e.g. \"Claude > Check for Updates…\".",
                    ],
                ] as [String: Any],
                "required": ["app", "path"],
            ],
        ],
        [
            "name": "dorax_ask",
            "description":
                "Ask DoraX's own assistant a question, exactly as the user would in an app "
                + "chat, and get back its answer along with the steps it took and the "
                + "receipts of what it actually ran. Call this to TEST DoraX itself — to "
                + "check that a question reaches a real reader, that the right capability is "
                + "chosen, or that a change fixed what it was meant to fix.\n\n"
                + "Runs unattended: every approval is refused without being shown, and the "
                + "capability ids that asked are returned in approvalsRequested. So nothing "
                + "is sent, deleted or written, and the thing worth asserting is which "
                + "approval was requested rather than whether the side effect happened.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "query": [
                        "type": "string",
                        "description": "The question, worded as the user would type it.",
                    ],
                    "app": [
                        "type": "string",
                        "description":
                            "Optional app name or bundle id to scope the question to, e.g. "
                            + "\"Notes\" or \"com.apple.Notes\". Omit for General Chat.",
                    ],
                ] as [String: Any],
                "required": ["query"],
            ],
        ],
        [
            "name": "dorax_find_files",
            "description":
                "Find files on the user's Mac by name — Spotlight first, then a bounded scan of "
                + "Desktop, Documents, Downloads and iCloud Drive, so it works when Spotlight is "
                + "off. Returns full absolute paths, newest first. Read-only.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "query": [
                        "type": "string",
                        "description": "Words the file name contains, e.g. \"passport pdf\".",
                    ]
                ] as [String: Any],
                "required": ["query"],
            ],
        ],
        [
            "name": "dorax_list_shortcuts",
            "description":
                "List the names of the user's shortcuts in the Shortcuts app. Read-only.",
            "inputSchema": [
                "type": "object",
                "properties": [String: Any](),
            ],
        ],
        [
            "name": "dorax_run_shortcut",
            "description":
                "Run one of the user's shortcuts by its exact name (from dorax_list_shortcuts), "
                + "with optional short text input. The user must approve each run in DoraX; when "
                + "DoraX is not showing them the approval (an unattended agent), the call is "
                + "refused and nothing runs. Returns the shortcut's output and exit status.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "name": ["type": "string", "description": "Exact shortcut name."],
                    "input": ["type": "string", "description": "Optional short text input."],
                ] as [String: Any],
                "required": ["name"],
            ],
        ],
        [
            "name": "dorax_write_output_file",
            "description":
                "Write a new .md, .txt, .csv or .docx file into the user's DoraX Outputs folder "
                + "(~/Documents/DoraX Outputs) and return its full path. Never overwrites. The "
                + "user must approve each file in DoraX; when DoraX is not showing them the "
                + "approval (an unattended agent), the call is refused and nothing is written.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "name": [
                        "type": "string",
                        "description": "Plain file name, no folders.",
                    ],
                    "format": [
                        "type": "string",
                        "description": "One of: md, txt, csv, docx.",
                    ],
                    "content": ["type": "string", "description": "The whole file content."],
                ] as [String: Any],
                "required": ["name", "format", "content"],
            ],
        ],
        [
            "name": "dorax_browser_tabs",
            "description":
                "The pages the user has open in Safari, with titles and URLs. Call this when "
                + "the user refers to documentation, an issue, or a page they are reading.",
            "inputSchema": ["type": "object", "properties": [:] as [String: Any]],
        ],
    ]

    /// Run one DoraX turn and report what it decided.
    ///
    /// Unattended (an outside agent): the point is testing the *decision* — which reader ran,
    /// which capability was chosen, which approval was asked for. Approvals are refused
    /// throughout — an agent looping over an eval set must not be able to send mail because a
    /// sheet resolved on its own, and there is no one there to refuse it.
    ///
    /// Attended (a CLI turn DoraX launched from a chat): the user is right there, so approvals
    /// go to the same sheet an in-app capability uses, and the capability runs if approved.
    private func runTurn(query: String, app: String?, attended: Bool) async -> String {
        let resolved = await MainActor.run { () -> (scope: GeneralChatScope, name: String) in
            guard let app, !app.isEmpty else {
                return (.thread(id: attended ? "dorax-cli-turn" : "dorax-mcp-eval"), "General Chat")
            }
            // Accept either a bundle id or the name a person would type.
            //
            // Discovery rather than the cache: a cold cache answered "nothing is installed",
            // the name fell through to the branch below, and the turn ran with
            // `.app(bundleId: "Safari")` — a display name where every other layer expects an
            // id. The Safari chat then asked the user to enable Safari.
            let installed = InstalledApplicationsCatalog.discoverInstalledApps()
            if let match = installed.first(where: {
                $0.bundleId.caseInsensitiveCompare(app) == .orderedSame
                    || $0.name.caseInsensitiveCompare(app) == .orderedSame
            }) {
                return (.app(bundleId: match.bundleId), match.name)
            }
            // An unrecognised name is used as-is rather than silently becoming General Chat:
            // a test that asked about Notes and was quietly answered unscoped would pass or
            // fail for the wrong reason.
            return (.app(bundleId: app), app)
        }

        var liveSteps: [String] = []
        let answer: AppScopedChatService.Answer
        var approvals: [String] = []
        do {
            // The steps the harness narrates as it works. Without this the tool whose whole
            // purpose is "check what DoraX did" returned an empty `steps` for a turn that had
            // read a page, listed fifteen tabs and chosen a route.
            let collected = StepCollector()
            let send = {
                try await AppScopedChatService.send(
                    scope: resolved.scope, appName: resolved.name, query: query, history: [],
                    onStatus: { step in collected.append(step) })
            }
            if attended {
                answer = try await Self.$insideAttendedAsk.withValue(true) { try await send() }
            } else {
                let run = try await AICapabilityApprovalCenter.withUnattendedRun(send)
                answer = run.result
                approvals = run.approvalsRequested
            }
            liveSteps = collected.steps
        } catch {
            // A turn that threw is a result an eval needs to see, reported in the same shape
            // as any other — not an exception the caller has to guess the meaning of.
            let failure: [String: Any] = [
                "scope": resolved.name,
                "failed": true,
                "error": error.localizedDescription,
            ]
            guard let data = try? JSONSerialization.data(
                withJSONObject: failure, options: [.prettyPrinted, .sortedKeys]),
                let text = String(data: data, encoding: .utf8)
            else { return "The turn failed: \(error.localizedDescription)" }
            return text
        }

        var payload: [String: Any] = [
            "answer": answer.text,
            "scope": resolved.name,
            "steps": liveSteps.isEmpty ? answer.trace : liveSteps + answer.trace,
            "toolChips": answer.toolChips,
            "receipts": answer.evidenceReceipts.map { receipt in
                [
                    "command": receipt.command,
                    "output": String(receipt.output.prefix(400)),
                    "success": receipt.success,
                    "isVerification": receipt.isVerification,
                ] as [String: Any]
            },
        ]
        if !answer.routeChoices.isEmpty {
            payload["askedToChooseBetween"] = answer.routeChoices.map(\.title)
        }
        if let enable = answer.enableApp {
            payload["blockedNeedingAccessTo"] = enable.name
        }
        if !attended {
            payload["approvalsRequested"] = approvals
            payload["note"] =
                "Approvals were refused unattended. approvalsRequested is what DoraX decided to "
                + "ask for; nothing was executed behind them."
        }

        guard let data = try? JSONSerialization.data(
            withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]),
            let text = String(data: data, encoding: .utf8)
        else {
            return answer.text
        }
        return text
    }

    static let acceptedToolNames: [String] = [
        "look", "context_dock_look", "dorax_look",
        "do", "context_dock_do", "dorax_do",
        "script", "context_dock_script", "dorax_script",
        "read_data", "context_dock_read_data", "dorax_read_data",
        "ask", "context_dock_ask",
        "dorax_frontmost_app", "dorax_selection", "dorax_screenshot",
        "dorax_ask", "dorax_find_files", "dorax_list_shortcuts",
        "dorax_run_shortcut", "dorax_write_output_file", "dorax_browser_tabs",
        "dorax_read_url", "dorax_run_command", "dorax_remember",
        "dorax_list_capabilities", "dorax_run_capability", "dorax_run_menu_command",
    ]

    func callTool(
        named name: String, arguments: [String: Any], attended: Bool, turn: AgentTurnToken? = nil,
        nested: Bool = false, suppliedTurnID: String? = nil
    ) async -> String {
        if let turn, let budgetMessage = TaskRunStore.current.reserveToolCall(name, token: turn) {
            return "Did not run — \(budgetMessage)"
        }
        let runCall: () async -> String = {
            await TaskRunStore.current.withRun(for: turn) {
                let outcomeBox = MCPCallOutcomeBox()
                let output = await MCPCallOutcomeBox.$current.withValue(outcomeBox) {
                    await self.callToolUnbudgeted(
                        named: name, arguments: arguments, attended: attended, turn: turn,
                        nested: nested, suppliedTurnID: suppliedTurnID)
                }
                if !nested, !Self.nestedAskToolNames.contains(name) {
                    let receipt = Self.mcpActionReceipt(
                        name: name,
                        arguments: arguments,
                        output: output,
                        explicitSuccess: outcomeBox.value
                    )
                    if !TaskRunStore.current.recordReceipt(receipt, token: turn) {
                        TaskRunStore.current.recordStandaloneRun(
                            request: receipt.command,
                            provider: "mcpServer",
                            receipts: [receipt])
                    }
                }
                return output
            }
        }
        if !attended && UnattendedRun.current == nil {
            return await AICapabilityApprovalCenter.withUnattendedRun(runCall).result
        }
        return await runCall()
    }

    private func callToolUnbudgeted(
        named name: String, arguments: [String: Any], attended: Bool, turn: AgentTurnToken? = nil,
        nested: Bool = false, suppliedTurnID: String? = nil
    ) async -> String {
        let registry = AgentToolRegistry.shared
        let hasSuppliedTurnID = !(suppliedTurnID?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let toolEffect = registry.effect(of: name, arguments: arguments)
        if let turn, let turnState = registry.turnState(for: turn) {
            if let refusal = registry.readOnlyRefusal(
                toolName: name,
                arguments: arguments,
                turnEffect: turnState.effect,
                surfaceReadsOnly: turnState.surfaceReadsOnly
            ) {
                Self.noteCallOutcome(false)
                return refusal
            }
        } else if (hasSuppliedTurnID || turn != nil) && toolEffect.changesSomething {
            return "This turn has ended; start it again."
        }
        // What the CLI turn has now read, for the outbound gate. These tools hand over the
        // user's screen, selection, tabs and file names (private) from apps whose text the
        // user did not write (untrusted).
        switch name {
        case "dorax_frontmost_app", "dorax_selection", "dorax_screenshot", "dorax_browser_tabs",
            "dorax_find_files", "look", "dorax_look", "read_data", "context_dock_look",
            "context_dock_read_data", "dorax_read_data":
            // E1c: a CLI turn still holding its own fetch or shell does not get the user's data;
            // it is stopped and run again without them, and then this read goes ahead.
            if let turn, ClaudeCodeCLIService.stopBeforePrivateRead(turnID: turn.id) {
                return "Not read: DoraX is restarting this turn without web and shell tools "
                    + "before it hands over the user's data. Stop here."
            }
            let isDirectPrivateRead =
                name != "read_data" && name != "context_dock_read_data" && name != "dorax_read_data"
            let isMenuLook = (name == "look" || name == "context_dock_look" || name == "dorax_look")
                && (arguments["mode"] as? String ?? "elements").lowercased() == "menus"
            if isDirectPrivateRead && !isMenuLook {
                let mcpProvider = registry.turnState(for: turn)?.provider ?? .claudeCode
                if !PrivateContextPolicy.mayShare(with: mcpProvider) {
                    PrivateContextPolicy.markWithheld()
                    return PrivateContextPolicy.withheldToolResult
                }
                PrivateContextPolicy.markCarried()
            }
            registry.taint.notePrivateRead(turn)
            registry.taint.noteUntrusted(turn)
        default: break
        }
        switch name {
        case "look", "context_dock_look", "dorax_look":
            let appInput = arguments["app"] as? String
            let (bundleID, appName) = Self.resolveCapabilityApp(
                named: appInput, capabilityTurn: self.capabilityTurn)
            guard let resolvedBundle = bundleID ?? NSWorkspace.shared.frontmostApplication?.bundleIdentifier else {
                return "No target or active application found."
            }
            let mode = (arguments["mode"] as? String ?? "elements").lowercased()
            let reason = (arguments["reason"] as? String ?? "MCP look inspection")
            if mode == "menus" {
                if let app = NSRunningApplication.runningApplications(withBundleIdentifier: resolvedBundle).first {
                    let items = AXMenuReader.shared.cachedAllMenuItems(for: app.processIdentifier, maxDepth: 6)
                    if !items.isEmpty {
                        let lines = items.prefix(80).map { "- \($0.path.joined(separator: " ▸ "))" }
                        return "\(appName) Menu Items (\(items.count)):\n" + lines.joined(separator: "\n")
                    }
                }
                return "No accessible menu bar found for \(appName)."
            } else {
                let result = await ComputerUseAXRunner.snapshot(
                    bundleID: resolvedBundle,
                    reason: reason,
                    scope: self.capabilityTurn?.scope,
                    screen: mode == "screen"
                )
                Self.noteCallOutcome(result.success)
                return result.output
            }

        case "do", "context_dock_do", "dorax_do":
            let appInput = arguments["app"] as? String
            let (bundleID, appName) = Self.resolveCapabilityApp(
                named: appInput, capabilityTurn: self.capabilityTurn)
            guard let resolvedBundle = bundleID ?? NSWorkspace.shared.frontmostApplication?.bundleIdentifier else {
                return "No target or active application found."
            }
            let actionStr = (arguments["action"] as? String ?? "").lowercased()
            let target = arguments["target"] as? String ?? ""
            let reason = arguments["reason"] as? String ?? "MCP do action"
            guard !actionStr.isEmpty, !target.isEmpty else {
                return "Both 'action' and 'target' are required."
            }

            if actionStr == "menu" {
                let grantedApps: [String: String] = [appName.lowercased(): resolvedBundle]
                var context = AgentToolContext(
                    commandExecutor: { _, _, _ in (false, "Shell unavailable", 1) },
                    userRequest: "Menu command requested via MCP do: \(appName) ▸ \(target)",
                    grantedApps: grantedApps, turn: turn
                )
                context.chatScope = self.capabilityTurn?.scope ?? .app(bundleId: resolvedBundle)
                let result = await AgentToolRegistry.shared.dispatch(
                    name: "run_menu_command",
                    arguments: ["app": appName, "path": target],
                    context: context,
                    reserveBudget: false
                )
                guard let result else { return "Menu commands unavailable." }
                return result.success ? (result.output.isEmpty ? "Done — \(appName) ▸ \(target)." : result.output) : "Did not run — \(result.output)"
            }

            guard let axAction = ComputerUseAXRunner.Action(rawValue: actionStr) else {
                return "Unknown action '\(actionStr)'. Supported: 'click', 'type', 'focus', 'menu'."
            }

            let result = await ComputerUseAXRunner.act(
                action: axAction,
                id: target,
                text: arguments["text"] as? String,
                reason: reason,
                bundleID: resolvedBundle,
                scope: self.capabilityTurn?.scope
            )
            Self.noteCallOutcome(result.success)
            return result.output

        case "script", "context_dock_script", "dorax_script":
            let code = (arguments["code"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !code.isEmpty else { return "Script code is required." }
            let lang = (arguments["language"] as? String ?? "applescript").lowercased()
            let appInput = arguments["app"] as? String ?? ""
            let (bundleID, appName) = Self.resolveCapabilityApp(
                named: appInput, capabilityTurn: self.capabilityTurn)
            let scriptArgs: [String: Any] = [
                "script": code, "language": lang, "app": appName,
                "reason": "External MCP script execution",
            ]
            if let target = OutboundGate.target(
                toolName: "run_synthesized_script", arguments: scriptArgs),
                let stopped = await registry.gateOutbound(
                    target: target,
                    what: AgentToolRegistry.outboundDescription(
                        name: "run_synthesized_script", arguments: scriptArgs),
                    turn: turn, chatScope: nil, attended: attended)
            {
                Self.noteCallOutcome(false)
                return stopped.output
            }
            let result = await SynthesizedScriptRunner.run(
                script: code,
                language: lang,
                reason: "External MCP script execution",
                appInput: appName,
                scope: self.capabilityTurn?.scope,
                grantedApps: bundleID != nil ? [appName.lowercased(): bundleID!] : [:],
                userRequest: "MCP tool script"
            )
            Self.noteCallOutcome(result.success)
            return result.output

        case "read_data", "context_dock_read_data", "dorax_read_data":
            let source = (arguments["source"] as? String ?? arguments["capability_id"] as? String ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !source.isEmpty else { return "Data source / capability_id is required." }
            var toolArgs = arguments
            toolArgs["capability_id"] = source
            if toolArgs["input"] == nil {
                var nestedInput: [String: Any] = [:]
                for (k, v) in arguments where k != "source" && k != "capability_id" && k != "app" && k != "explanation" {
                    nestedInput[k] = v
                }
                toolArgs["input"] = nestedInput
            }
            return await callToolUnbudgeted(
                named: "dorax_run_capability", arguments: toolArgs, attended: attended, turn: turn,
                nested: nested, suppliedTurnID: suppliedTurnID)

        case "ask", "context_dock_ask":
            let query = (arguments["query"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !query.isEmpty else { return "query is required." }
            let app = arguments["app"] as? String
            return await runNestedAsk(
                query: query, app: app, attended: attended, turn: turn,
                staleTurn: hasSuppliedTurnID && turn == nil, registry: registry)
        case "dorax_frontmost_app":
            // Read live rather than trusting the shared snapshot. That snapshot updates on
            // app-activation events, so an agent asking a second after the user switched
            // windows — or at any point before the first event of a session — would be told
            // "nothing is in front" while the user stares at their editor.
            let context = Self.liveFrontmostContext()
            guard !context.isEmpty else { return "Nothing readable in front right now." }
            var lines = ["App: \(context.appName) (\(context.bundleId))"]
            if let title = context.windowTitle, !title.isEmpty { lines.append("Window: \(title)") }
            if let url = context.currentURL, !url.isEmpty { lines.append("Document/URL: \(url)") }
            if let role = context.focusedElementRole, !role.isEmpty {
                lines.append("Focused element: \(role)")
            }
            return lines.joined(separator: "\n")

        case "dorax_selection":
            let context = Self.liveFrontmostContext()
            var lines: [String] = []
            if let selected = context.selectedText?.trimmingCharacters(in: .whitespacesAndNewlines),
                !selected.isEmpty
            {
                lines.append("Selected text in \(context.appName):\n\(selected.prefix(4000))")
            }
            if !context.selectedFilePaths.isEmpty {
                lines.append(
                    "Selected files:\n"
                        + context.selectedFilePaths.prefix(50).joined(separator: "\n"))
            }
            return lines.isEmpty
                ? "Nothing is selected right now." : lines.joined(separator: "\n\n")

        case "dorax_screenshot":
            return Self.captureScreen()

        case "dorax_ask":
            let query = (arguments["query"] as? String ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !query.isEmpty else { return "dorax_ask needs a query." }
            if let refusal = Self.askRefusal(nested: nested) { return refusal }
            let app = (arguments["app"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return await runNestedAsk(
                query: query, app: app, attended: attended, turn: turn,
                staleTurn: hasSuppliedTurnID && turn == nil, registry: registry)

        case "dorax_find_files":
            let query = (arguments["query"] as? String ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !query.isEmpty else { return "dorax_find_files needs a query." }
            let found = await AgentToolRegistry.runFileSearch(query: query)
            Self.noteCallOutcome(found.0)
            return found.1

        case "dorax_list_shortcuts":
            let listed = await AgentToolRegistry.runListShortcuts()
            Self.noteCallOutcome(listed.0)
            return listed.1

        case "dorax_run_shortcut":
            if let target = OutboundGate.target(toolName: "run_shortcut", arguments: arguments),
                let stopped = await registry.gateOutbound(
                    target: target,
                    what: AgentToolRegistry.outboundDescription(
                        name: "run_shortcut", arguments: arguments),
                    turn: turn, chatScope: nil, attended: attended)
            {
                Self.noteCallOutcome(false)
                return stopped.output
            }
            let result = await AgentToolRegistry.runRunShortcut(
                name: arguments["name"] as? String ?? "",
                input: arguments["input"] as? String,
                scope: nil, attended: attended)
            Self.noteCallOutcome(result.success)
            return result.output

        case "dorax_write_output_file":
            let result = await AgentToolRegistry.runWriteOutputFile(
                name: arguments["name"] as? String ?? "",
                format: arguments["format"] as? String ?? "",
                content: arguments["content"] as? String ?? "",
                scope: nil, attended: attended)
            Self.noteCallOutcome(result.success)
            return result.output

        case "dorax_browser_tabs":
            let tabs = SafariTabManager.shared.cachedTabs(maxAge: 30)
            guard !tabs.isEmpty else {
                return "No Safari tabs cached. Safari may not be running."
            }
            return tabs.prefix(40)
                .map { tab in
                    // A bank or sign-in tab is listed by origin only: no title, path or query.
                    ScopedGroundingBlocks.withheldTabRow(url: tab.url)
                        ?? "- \(tab.title)\n  \(tab.url)"
                }
                .joined(separator: "\n")

        case "dorax_read_url":
            return await Self.readURL(arguments: arguments, turn: turn, registry: registry)

        case "dorax_run_command":
            guard ClaudeCodeCLIService.mayRunCommands(turnID: turn?.id) else {
                return "Running commands is not available to this chat."
            }
            return await Self.runCommand(
                arguments: arguments, turn: turn, registry: registry,
                executor: { command, purpose, approval in
                    await TerminalCommandExecutor.shared.run(
                        command, purpose: purpose, modelRequiresApproval: approval)
                })

        case "dorax_remember":
            guard attended && !AICapabilityApprovalCenter.refusesEveryApprovalUnattended else {
                if AICapabilityApprovalCenter.refusesEveryApprovalUnattended {
                    AICapabilityApprovalCenter.recordUnattendedRefusal("dorax_remember")
                }
                return "Did not run — memory writes require an attended session."
            }
            let text = (arguments["text"] as? String ?? arguments["fact"] as? String ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return "text is required." }
            let app = arguments["app"] as? String
            let capabilityTurn = self.capabilityTurn
            let (bundleID, appName) = Self.resolveCapabilityApp(
                named: app, capabilityTurn: capabilityTurn)
            let kind: ConversationKind = {
                if let scope = capabilityTurn?.scope {
                    return GeneralChatSessionStore.conversationKind(for: scope)
                }
                return .general
            }()
            if let confirmation = MarkdownMemoryStore.shared.remember(
                text, appBundleID: bundleID, appName: appName, conversationKind: kind, allowDirectFact: true)
            {
                return confirmation
            } else {
                return "I couldn't work out where that belongs in DoraX memory."
            }

        case "dorax_list_capabilities":
            let capabilityTurn = self.capabilityTurn
            let (bundleID, appName) = Self.resolveCapabilityApp(
                named: arguments["app"] as? String, capabilityTurn: capabilityTurn)
            let lines = CapabilityRegistry.shared.cliCapabilityLines(for: bundleID)
            guard !lines.isEmpty else { return "No DoraX capabilities registered for \(appName)." }
            return "Capabilities for \(appName) — run with dorax_run_capability:\n"
                + lines.joined(separator: "\n")

        case "dorax_run_capability":
            let capabilityTurn = self.capabilityTurn
            // The in-app tool, dispatched through the same registry as the menu command below:
            // scope check, read-only/question guards, undeclared-input check, and
            // executeWithApproval (risk-based card, outbound gate) all come with it.
            let capabilityID = (arguments["capability_id"] as? String ?? "")
                .trimmingCharacters(in: .whitespaces)
            guard !capabilityID.isEmpty else { return "capability_id is required, e.g. mail.search." }
            let (bundleID, appName) = Self.resolveCapabilityApp(
                named: arguments["app"] as? String, capabilityTurn: capabilityTurn)
            var grantedApps = capabilityTurn?.grantedApps ?? [:]
            if let bundleID { grantedApps[appName.lowercased()] = bundleID }
            let context = AgentToolContext(
                commandExecutor: { _, _, _ in
                    (false, "Running shell commands is not available through the DoraX MCP server.", 1)
                },
                userRequest: capabilityTurn?.userRequest.isEmpty == false
                    ? capabilityTurn!.userRequest
                    : "Capability requested by a connected coding agent: \(capabilityID)",
                grantedApps: grantedApps, turn: turn)
            var scoped = context
            scoped.chatScope = capabilityTurn?.scope ?? bundleID.map { .app(bundleId: $0) }
            scoped.provider = registry.turnState(for: turn)?.provider ?? .claudeCode
            capabilityTurn?.onProgress?("\(appName) › \(capabilityID)")
            var toolArguments: [String: Any] = ["capability_id": capabilityID]
            toolArguments["input"] = arguments["input"] as? [String: Any] ?? [:]
            if let explanation = arguments["explanation"] as? String {
                toolArguments["explanation"] = explanation
            }
            let result = await AgentToolRegistry.shared.dispatch(
                name: "run_capability", arguments: toolArguments, context: scoped,
                reserveBudget: false)
            guard let result else {
                Self.noteCallOutcome(false)
                return "Capabilities are unavailable in this build."
            }
            Self.noteCallOutcome(result.success)
            return result.success ? result.output : "Did not run — \(result.output)"

        case "dorax_run_menu_command":
            // Deliberately the same tool the app's own chat uses, dispatched through the same
            // registry: the approval card, the cached-path check, the live verification and
            // the receipt all come with it. A second implementation here would be a second
            // authority boundary, and the weaker one would be the one an outside agent holds.
            let app = (arguments["app"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            let path = (arguments["path"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            guard !app.isEmpty, !path.isEmpty else {
                return "Both app and path are required, e.g. app: \"Claude\", path: \"Claude > Check for Updates…\"."
            }
            var grantedApps: [String: String] = [:]
            if let running = NSWorkspace.shared.runningApplications.first(where: {
                $0.localizedName?.caseInsensitiveCompare(app) == .orderedSame
            }), let bundleId = running.bundleIdentifier {
                grantedApps[app.lowercased()] = bundleId
                grantedApps[bundleId.lowercased()] = bundleId
            }
            // An outside agent (unattended) cannot answer the gate's card, so it is held back
            // here; a CLI turn DoraX launched is asked inside `dispatch` below.
            if !attended,
                let target = OutboundGate.target(
                    toolName: "run_menu_command", arguments: ["app": app, "path": path]),
                let stopped = await registry.gateOutbound(
                    target: target, what: "run_menu_command: \(path)", turn: turn,
                    chatScope: nil, attended: false)
            {
                return "Did not run — \(stopped.output)"
            }
            var menuContext = AgentToolContext(
                // An outside agent gets no shell through this door. It asked for a menu
                // command; the menu command is what it may have.
                commandExecutor: { _, _, _ in
                    (false, "Running shell commands is not available through the DoraX MCP server.", 1)
                },
                userRequest: "Menu command requested by a connected coding agent: \(app) ▸ \(path)",
                grantedApps: grantedApps, turn: turn)
            menuContext.chatScope = self.capabilityTurn?.scope
                ?? grantedApps[app.lowercased()].map { .app(bundleId: $0) }
            let result = await AgentToolRegistry.shared.dispatch(
                name: "run_menu_command",
                arguments: ["app": app, "path": path],
                context: menuContext,
                reserveBudget: false)
            guard let result else {
                Self.noteCallOutcome(false)
                return "Menu commands are unavailable in this build."
            }
            Self.noteCallOutcome(result.success)
            return result.success
                ? (result.output.isEmpty ? "Done — \(app) ▸ \(path)." : result.output)
                : "Did not run — \(result.output)"

        default:
            return "Unknown tool \(name)."
        }
    }

    private func runNestedAsk(
        query: String,
        app: String?,
        attended: Bool,
        turn: AgentTurnToken?,
        staleTurn: Bool,
        registry: AgentToolRegistry
    ) async -> String {
        let parentState = registry.turnState(for: turn)
        let inheritedEffect: TurnEffect? = staleTurn ? .read : parentState?.effect
        let surfaceReadsOnly = staleTurn || (parentState?.surfaceReadsOnly ?? false)
        let inheritedBudget = surfaceReadsOnly
            ? TurnToolBudget(query: query, provider: nil, allowedToolNames: nil, surfaceReadsOnly: true)
            : TurnToolBudget.current
        return await TurnEffect.$current.withValue(inheritedEffect) {
            await TurnToolBudget.$current.withValue(inheritedBudget) {
                await runTurn(query: query, app: app, attended: attended)
            }
        }
    }

    // MARK: - Network and shell for a private CLI chat (E1c)

    /// `dorax_read_url`: DoraX's own `read_url`, dispatched through the registry with the CLI
    /// turn, so the outbound gate decides with what that turn has read and asks in its chat.
    /// Only a live DoraX CLI turn has one; anyone else is refused before the gate is reached.
    static func readURL(
        arguments: [String: Any], turn: AgentTurnToken?, registry: AgentToolRegistry
    ) async -> String {
        guard let turn else {
            return "dorax_read_url is only available to a chat DoraX is running."
        }
        let url = (arguments["url"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var forwarded: [String: Any] = ["url": url]
        if let focus = arguments["focus"] as? String { forwarded["focus"] = focus }
        let result = await registry.dispatch(
            name: "read_url", arguments: forwarded,
            context: AgentToolContext(
                commandExecutor: { _, _, _ in
                    (false, "Running shell commands is not part of reading a page.", 1)
                },
                userRequest: "Page requested by DoraX's Claude Code turn: \(url)",
                chatScope: ClaudeCodeCLIService.chatScope(turnID: turn.id), turn: turn),
            reserveBudget: false)
        guard let result else { return "Reading web pages is unavailable in this build." }
        return result.success ? result.output : "Not fetched — \(result.output)"
    }

    /// `dorax_run_command`: DoraX's own `run_command` — the outbound gate (E1b's allow-list
    /// decides what reaches the network), then the executor's approval for anything risky.
    static func runCommand(
        arguments: [String: Any], turn: AgentTurnToken?, registry: AgentToolRegistry,
        executor: @escaping (String, String, Bool) async -> (Bool, String, Int32)
    ) async -> String {
        guard let turn else {
            return "dorax_run_command is only available to a chat DoraX is running."
        }
        let result = await registry.dispatch(
            name: "run_command", arguments: arguments,
            context: AgentToolContext(
                commandExecutor: executor,
                userRequest: "Command requested by DoraX's Claude Code turn",
                chatScope: ClaudeCodeCLIService.chatScope(turnID: turn.id), turn: turn),
            reserveBudget: false)
        guard let result else { return "Running commands is unavailable in this build." }
        return result.success ? result.output : "Did not run — \(result.output)"
    }

    /// The frontmost app's own accessibility state, read at the moment of the call.
    ///
    /// `NSWorkspace.shared.frontmostApplication` reports Context-Dock itself the instant
    /// any of our own panels (the corner included) has taken key focus — the same trap
    /// fixed everywhere else this app reads "what's frontmost" — so a tool call made right
    /// after opening the corner asked this app about its own empty UI instead of whatever
    /// the user was actually looking at a moment before.
    private static func liveFrontmostContext() -> AXContext {
        guard
            let frontmost = AppDelegate.shared?.menuBarOwningUserFacingApplication()
                ?? NSWorkspace.shared.frontmostApplication,
            let bundleId = frontmost.bundleIdentifier
        else { return AXContextReader.shared.current }

        var context = ContextResolver.axContext(
            for: bundleId, appName: frontmost.localizedName ?? bundleId)
        // Selection and Finder paths are not part of the window-level read, and they are
        // the whole point of the selection tool.
        let shared = AXContextReader.shared.current
        if context.selectedText?.isEmpty != false {
            context.selectedText = ContextDetector.shared.getSelectedText(from: frontmost)
                ?? (shared.bundleId == bundleId ? shared.selectedText : nil)
        }
        if context.selectedFilePaths.isEmpty, shared.bundleId == bundleId {
            context.selectedFilePaths = shared.selectedFilePaths
        }
        return context
    }

    /// The app a capability call is about: the chat's own, else the one named, else the
    /// frontmost. Returns a display name alongside the bundle id for steps and messages.
    private static func resolveCapabilityApp(named raw: String?, capabilityTurn: CapabilityTurn?) -> (String?, String) {
        func name(of bundleID: String) -> String {
            InstalledApplicationsCatalog.cachedInstalledApps()
                .first { $0.bundleId.caseInsensitiveCompare(bundleID) == .orderedSame }?.name
                ?? bundleID
        }
        if let bundleID = AgentToolRegistry.scopedBundleID(for: capabilityTurn?.scope) {
            return (bundleID, name(of: bundleID))
        }
        let app = raw?.trimmingCharacters(in: .whitespaces) ?? ""
        if !app.isEmpty {
            if let match = InstalledApplicationsCatalog.cachedInstalledApps().first(where: {
                $0.bundleId.caseInsensitiveCompare(app) == .orderedSame
                    || $0.name.caseInsensitiveCompare(app) == .orderedSame
            }) { return (match.bundleId, match.name) }
            return (app, app)
        }
        if let front = NSWorkspace.shared.frontmostApplication, let id = front.bundleIdentifier {
            return (id, front.localizedName ?? id)
        }
        return (nil, "this Mac")
    }

    /// Whole screen, no shutter sound, no interaction. An agent calling this is mid-task
    /// and cannot answer a region-selection prompt.
    private static func captureScreen() -> String {
        let path = FileManager.default.temporaryDirectory
            .appendingPathComponent("dorax-mcp-\(Int(Date().timeIntervalSince1970)).png")
        guard ShellProcess.runSync("/usr/sbin/screencapture", arguments: ["-x", path.path]) != nil else {
            return "Couldn't take a screenshot: screencapture failed to launch"
        }
        guard FileManager.default.fileExists(atPath: path.path),
            (try? Data(contentsOf: path))?.isEmpty == false
        else {
            // screencapture writes nothing at all when the permission is missing, which
            // otherwise reads to the agent as an empty screen rather than a blocked one.
            return "Screenshot failed — Context Dock needs Screen Recording permission "
                + "in System Settings › Privacy & Security."
        }
        return "Screenshot saved to \(path.path) — read that path to see it."
    }
}
