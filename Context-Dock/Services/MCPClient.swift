// MCPClient.swift
// Minimal Model Context Protocol client over the stdio transport. Spawns the server process,
// performs the JSON-RPC 2.0 handshake (initialize → notifications/initialized), lists tools,
// and calls them. Newline-delimited JSON messages, matched to requests by id.

import Foundation

struct MCPTool: Identifiable, Hashable {
    var id: String { name }
    let name: String
    let description: String
    let inputSchema: [String: Any]
    let readOnlyHint: Bool?
    let destructiveHint: Bool?

    init(
        name: String,
        description: String,
        inputSchema: [String: Any],
        readOnlyHint: Bool? = nil,
        destructiveHint: Bool? = nil
    ) {
        self.name = name
        self.description = description
        self.inputSchema = inputSchema
        self.readOnlyHint = readOnlyHint
        self.destructiveHint = destructiveHint
    }

    static func == (lhs: MCPTool, rhs: MCPTool) -> Bool { lhs.name == rhs.name }
    func hash(into hasher: inout Hasher) { hasher.combine(name) }
}

enum MCPClientError: Error, LocalizedError {
    case spawnFailed(String)
    case notConnected
    case timeout
    case rpcError(String)

    var errorDescription: String? {
        switch self {
        case .spawnFailed(let m): return "Failed to start MCP server: \(m)"
        case .notConnected: return "MCP server not connected"
        case .timeout: return "MCP server timed out"
        case .rpcError(let m): return "MCP error: \(m)"
        }
    }
}

actor MCPClient {
    let config: MCPServerConfig
    private let tokenOverride: String?

    private var process: Process?
    private var stdin: FileHandle?
    private var httpEndpoint: URL?
    private var httpBearerToken: String?
    private var httpSessionID: String?
    private var buffer = Data()
    private var nextID = 0
    private var pending: [Int: CheckedContinuation<Any, Error>] = [:]
    private(set) var tools: [MCPTool] = []
    private var connected = false

    init(config: MCPServerConfig, tokenOverride: String? = nil) {
        self.config = config
        self.tokenOverride = tokenOverride
    }

    var isConnected: Bool { connected }

    // MARK: - Lifecycle

    func connect(discoverTools: Bool = true) async throws {
        guard !connected else { return }
        guard config.isEnabled else {
            throw MCPClientError.rpcError("MCP server '\(config.name)' is disabled")
        }

        if config.transportKind == .httpSSE {
            let raw = config.url.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let endpoint = URL(string: raw),
                let scheme = endpoint.scheme?.lowercased(),
                scheme == "http" || scheme == "https"
            else {
                throw MCPClientError.rpcError("Invalid HTTP/HTTPS URL for MCP server '\(config.name)'")
            }
            httpEndpoint = endpoint
            if let override = tokenOverride?.trimmingCharacters(in: .whitespacesAndNewlines), !override.isEmpty {
                httpBearerToken = override
            } else {
                httpBearerToken = await MainActor.run { MCPServerManager.shared.bearerToken(for: config.id) }
            }
        } else {
            let trimmedCommand = config.command.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedCommand.isEmpty else {
                throw MCPClientError.spawnFailed("Empty command")
            }
            let proc = Process()
            // Resolve via login shell so PATH-based commands (npx, uvx, node) resolve.
            proc.executableURL = URL(fileURLWithPath: "/bin/zsh")
            // Single-quote any part containing spaces (e.g. "/Applications/Safari Technology
            // Preview.app/Contents/MacOS/safaridriver") so the login shell keeps it as one word.
            let argv = ([trimmedCommand] + config.args)
                .map { part in
                    part.contains(" ") ? "'\(part.replacingOccurrences(of: "'", with: "'\\''"))'" : part
                }
                .joined(separator: " ")
            proc.arguments = ["-lc", argv]

            let inPipe = Pipe()
            let outPipe = Pipe()
            proc.standardInput = inPipe
            proc.standardOutput = outPipe
            proc.standardError = Pipe()  // discard stderr noise

            outPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
                let data = handle.availableData
                guard !data.isEmpty else { return }
                Task { await self?.ingest(data) }
            }

            do {
                try proc.run()
            } catch {
                throw MCPClientError.spawnFailed(error.localizedDescription)
            }
            process = proc
            stdin = inPipe.fileHandleForWriting
        }

        // initialize handshake
        let initResult = try await request(
            method: "initialize",
            params: [
                "protocolVersion": "2024-11-05",
                "capabilities": [:],
                "clientInfo": ["name": "Context-Dock", "version": "1.0"],
            ])
        _ = initResult
        await notify(method: "notifications/initialized", params: [:])
        connected = true

        // list tools
        if discoverTools { await refreshTools() }
    }

    func refreshTools() async {
        _ = try? await discoverToolCount()
    }

    func discoverToolCount() async throws -> Int {
        guard let result = try await request(method: "tools/list", params: [:]) as? [String: Any],
            let list = result["tools"] as? [[String: Any]]
        else { throw MCPClientError.rpcError("Invalid tools/list response") }
        tools = list.compactMap { entry in
            guard let name = entry["name"] as? String else { return nil }
            let annotations = entry["annotations"] as? [String: Any]
            return MCPTool(
                name: name,
                description: (entry["description"] as? String) ?? "",
                inputSchema: (entry["inputSchema"] as? [String: Any]) ?? [:],
                readOnlyHint: annotations?["readOnlyHint"] as? Bool,
                destructiveHint: annotations?["destructiveHint"] as? Bool)
        }
        MCPToolSafety.recordAnnotations(for: tools)
        return tools.count
    }

    func callTool(name: String, arguments: [String: Any]) async throws -> String {
        let result = try await request(
            method: "tools/call",
            params: ["name": name, "arguments": arguments])
        // MCP returns { content: [ { type:"text", text:"..." }, ... ], isError? }
        guard let dict = result as? [String: Any],
            let content = dict["content"] as? [[String: Any]]
        else { return String(describing: result) }
        let text = content.compactMap { block -> String? in
            if let t = block["text"] as? String { return t }
            if let type = block["type"] as? String { return "[\(type) content]" }
            return nil
        }.joined(separator: "\n")
        return text.isEmpty ? "(no output)" : text
    }

    func shutdown() {
        process?.terminate()
        process = nil
        stdin = nil
        httpEndpoint = nil
        httpBearerToken = nil
        httpSessionID = nil
        connected = false
        for (_, cont) in pending { cont.resume(throwing: MCPClientError.notConnected) }
        pending.removeAll()
    }

    // MARK: - JSON-RPC

    private func request(method: String, params: [String: Any]) async throws -> Any {
        nextID += 1
        let id = nextID
        var msg: [String: Any] = ["jsonrpc": "2.0", "id": id, "method": method]
        if !params.isEmpty { msg["params"] = params }
        guard let data = try? JSONSerialization.data(withJSONObject: msg) else {
            throw MCPClientError.rpcError("encode failed")
        }

        if config.transportKind == .httpSSE {
            return try await requestHTTP(body: data, expectedID: id)
        }

        guard let stdin else { throw MCPClientError.notConnected }
        var line = data
        line.append(0x0A)  // newline-delimited
        stdin.write(line)

        // The deadline resumes the waiter rather than racing it.
        //
        // This was a task group: one child parked on the continuation, one slept 30s and
        // threw. A group cannot unwind until every child finishes, and a server that never
        // answers leaves the parked child parked — so the timeout threw into a group that
        // then waited forever for the thing it had just given up on. Every enclosing
        // timeout inherited that wait, which is how a chat turn stalled with no error and
        // no answer.
        let deadline = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 30_000_000_000)
            await self?.failPending(id: id, with: .timeout)
        }
        defer { deadline.cancel() }
        return try await awaitResponse(id: id)
    }

    private func awaitResponse(id: Int) async throws -> Any {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                if Task.isCancelled {
                    cont.resume(throwing: MCPClientError.timeout)
                } else {
                    pending[id] = cont
                }
            }
        } onCancel: {
            Task { await self.failPending(id: id, with: .timeout) }
        }
    }

    /// Ends one outstanding request. Safe to call after the reply landed: the entry is
    /// gone by then, and resuming a continuation twice would trap.
    private func failPending(id: Int, with error: MCPClientError) {
        guard let cont = pending.removeValue(forKey: id) else { return }
        cont.resume(throwing: error)
    }

    private func notify(method: String, params: [String: Any]) async {
        var msg: [String: Any] = ["jsonrpc": "2.0", "method": method]
        if !params.isEmpty { msg["params"] = params }
        guard let data = try? JSONSerialization.data(withJSONObject: msg) else { return }

        if config.transportKind == .httpSSE {
            guard let endpoint = httpEndpoint else { return }
            var req = makeHTTPRequest(url: endpoint, body: data)
            req.timeoutInterval = 10
            _ = try? await URLSession.shared.data(for: req)
            return
        }

        guard let stdin else { return }
        var line = data
        line.append(0x0A)
        stdin.write(line)
    }

    // MARK: - Streamable HTTP + SSE JSON-RPC

    private func makeHTTPRequest(url: URL, body: Data) -> URLRequest {
        var req = URLRequest(url: url, timeoutInterval: 30)
        req.httpMethod = "POST"
        req.httpBody = body
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        if let token = httpBearerToken, !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let sessionID = httpSessionID, !sessionID.isEmpty {
            req.setValue(sessionID, forHTTPHeaderField: "Mcp-Session-Id")
        }
        return req
    }

    private func requestHTTP(body: Data, expectedID: Int, allowSessionRetry: Bool = true) async throws -> Any {
        guard let endpoint = httpEndpoint else { throw MCPClientError.notConnected }
        let req = makeHTTPRequest(url: endpoint, body: body)
        let (bytes, response) = try await URLSession.shared.bytes(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw MCPClientError.rpcError("Invalid HTTP response")
        }
        if http.statusCode == 404, httpSessionID != nil, allowSessionRetry {
            // Streamable HTTP session expired; re-initialize once and retry.
            httpSessionID = nil
            connected = false
            try await connect(discoverTools: false)
            return try await requestHTTP(body: body, expectedID: expectedID, allowSessionRetry: false)
        }
        if let sid = http.value(forHTTPHeaderField: "Mcp-Session-Id")
            ?? http.value(forHTTPHeaderField: "mcp-session-id"),
            !sid.isEmpty
        {
            httpSessionID = sid
        }
        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode == 401 || http.statusCode == 403 {
                throw MCPClientError.rpcError("Unauthorized (HTTP \(http.statusCode)) — check bearer token")
            }
            throw MCPClientError.rpcError("HTTP \(http.statusCode)")
        }
        let contentType = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        let obj: [String: Any]
        if contentType.contains("text/event-stream") {
            var dataLines: [String] = []
            var matched: [String: Any]?
            for try await rawLine in bytes.lines {
                let line = rawLine.trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
                if line.isEmpty {
                    if !dataLines.isEmpty {
                        let joined = dataLines.joined(separator: "\n")
                        dataLines.removeAll(keepingCapacity: true)
                        if let eventData = joined.data(using: .utf8),
                            let candidate = try? JSONSerialization.jsonObject(with: eventData) as? [String: Any],
                            (candidate["id"] as? Int) == expectedID
                        {
                            matched = candidate
                            break
                        }
                    }
                } else if line.hasPrefix("data:") {
                    var value = String(line.dropFirst(5))
                    if value.hasPrefix(" ") { value.removeFirst() }
                    dataLines.append(value)
                }
            }
            if matched == nil, !dataLines.isEmpty {
                let joined = dataLines.joined(separator: "\n")
                if let eventData = joined.data(using: .utf8),
                    let candidate = try? JSONSerialization.jsonObject(with: eventData) as? [String: Any],
                    (candidate["id"] as? Int) == expectedID
                {
                    matched = candidate
                }
            }
            guard let parsed = matched else {
                throw MCPClientError.rpcError("No JSON-RPC response found in SSE stream")
            }
            obj = parsed
        } else {
            var data = Data()
            let maxBytes = 4 * 1024 * 1024
            for try await byte in bytes {
                data.append(byte)
                if data.count > maxBytes {
                    throw MCPClientError.rpcError("MCP HTTP response exceeded 4 MiB limit")
                }
            }
            if let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                obj = parsed
            } else if let sseParsed = Self.parseSSEMessage(data: data, matchingID: expectedID) {
                obj = sseParsed
            } else {
                throw MCPClientError.rpcError("Invalid JSON-RPC HTTP response")
            }
        }
        if let error = obj["error"] as? [String: Any] {
            let m = (error["message"] as? String) ?? "unknown"
            throw MCPClientError.rpcError(m)
        }
        return obj["result"] ?? [:]
    }

    /// Extracts a JSON-RPC response object from a `text/event-stream` payload.
    nonisolated static func parseSSEMessage(data: Data, matchingID: Int?) -> [String: Any]? {
        guard let rawText = String(data: data, encoding: .utf8) else { return nil }
        let normalized = rawText
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var dataLines: [String] = []
        var candidates: [[String: Any]] = []

        func flushEvent() {
            guard !dataLines.isEmpty else { return }
            let joined = dataLines.joined(separator: "\n")
            dataLines.removeAll(keepingCapacity: true)
            guard let eventData = joined.data(using: .utf8),
                let obj = try? JSONSerialization.jsonObject(with: eventData) as? [String: Any]
            else { return }
            candidates.append(obj)
        }

        for line in normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
            if line.isEmpty {
                flushEvent()
            } else if line.hasPrefix("data:") {
                var value = String(line.dropFirst(5))
                if value.hasPrefix(" ") { value.removeFirst() }
                dataLines.append(value)
            }
        }
        flushEvent()

        if let matchingID {
            return candidates.first(where: { ($0["id"] as? Int) == matchingID })
        }
        return candidates.last(where: { $0["result"] != nil || $0["error"] != nil })
    }

    private func ingest(_ data: Data) {
        buffer.append(data)
        while let nl = buffer.firstIndex(of: 0x0A) {
            let lineData = buffer.subdata(in: buffer.startIndex..<nl)
            buffer.removeSubrange(buffer.startIndex...nl)
            guard !lineData.isEmpty,
                let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any]
            else { continue }
            handleMessage(obj)
        }
    }

    private func handleMessage(_ obj: [String: Any]) {
        guard let id = obj["id"] as? Int, let cont = pending.removeValue(forKey: id) else {
            return  // notification or unmatched
        }
        if let error = obj["error"] as? [String: Any] {
            let m = (error["message"] as? String) ?? "unknown"
            cont.resume(throwing: MCPClientError.rpcError(m))
        } else {
            cont.resume(returning: obj["result"] ?? [:])
        }
    }
}
