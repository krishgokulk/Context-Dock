// MCPOAuthService.swift
// Context-Dock
//
// Native Model Context Protocol OAuth 2.1 browser sign-in (RFC 9728 Protected Resource Metadata +
// RFC 8414 Authorization Server Metadata + RFC 7591 Dynamic Client Registration + PKCE S256).
// Binds an ephemeral loopback listener strictly to 127.0.0.1 so macOS Firewall never prompts,
// opens the user's default browser for OAuth consent (e.g. Superlogical Rex Discord OAuth, Linear,
// Notion, Sentry), and exchanges the authorization code for a Bearer token stored in Keychain.

import AppKit
import CryptoKit
import Darwin
import Foundation

enum MCPOAuthError: Error, LocalizedError {
    case invalidServerURL
    case metadataNotFound(String)
    case registrationFailed(String)
    case loopbackFailed(String)
    case authorizationDenied(String)
    case stateMismatch
    case tokenExchangeFailed(String)
    case timedOut

    var errorDescription: String? {
        switch self {
        case .invalidServerURL:
            return "Enter a valid HTTPS MCP server URL first."
        case .metadataNotFound(let detail):
            return "This server does not advertise MCP OAuth 2.1 metadata (\(detail)). Paste a Bearer token manually instead."
        case .registrationFailed(let detail):
            return "OAuth client registration failed: \(detail)"
        case .loopbackFailed(let detail):
            return "Could not open local OAuth callback port: \(detail)"
        case .authorizationDenied(let detail):
            return "Authorization declined: \(detail)"
        case .stateMismatch:
            return "OAuth state mismatch — please try signing in again."
        case .tokenExchangeFailed(let detail):
            return "OAuth token exchange failed: \(detail)"
        case .timedOut:
            return "Browser sign-in timed out after 3 minutes."
        }
    }
}

enum MCPOAuthService {

    struct AuthServerMetadata {
        let authorizationEndpoint: URL
        let tokenEndpoint: URL
        let registrationEndpoint: URL?
    }

    /// Performs end-to-end OAuth 2.1 PKCE browser authorization for `mcpURLString` and returns
    /// the issued `access_token`.
    static func authorize(mcpURLString: String) async throws -> String {
        let trimmed = mcpURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let mcpURL = URL(string: trimmed),
            let scheme = mcpURL.scheme?.lowercased(),
            (scheme == "https" || scheme == "http"),
            mcpURL.host != nil
        else {
            throw MCPOAuthError.invalidServerURL
        }

        // 1. Discover OAuth 2.1 authorization server & endpoints
        let metadata = try await discoverMetadata(for: mcpURL)

        // 2. Bind strict 127.0.0.1 loopback listener on an ephemeral port
        let listener = try LoopbackCallbackServer()
        defer { listener.closeSocket() }
        let redirectURI = "http://127.0.0.1:\(listener.port)/callback"

        // 3. Dynamic Client Registration (RFC 7591) when supported
        let clientID: String
        if let regURL = metadata.registrationEndpoint {
            clientID = try await registerClient(at: regURL, redirectURI: redirectURI)
        } else {
            clientID = "context-dock"
        }

        // 4. Generate S256 PKCE verifier/challenge and state
        let verifier = randomBase64URL(byteCount: 32)
        let challenge = sha256Base64URL(verifier)
        let expectedState = randomBase64URL(byteCount: 16)

        guard var comps = URLComponents(url: metadata.authorizationEndpoint, resolvingAgainstBaseURL: false) else {
            throw MCPOAuthError.metadataNotFound("invalid authorization_endpoint")
        }
        var items = comps.queryItems ?? []
        items.append(contentsOf: [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: expectedState),
            URLQueryItem(name: "resource", value: mcpURL.absoluteString),
        ])
        comps.queryItems = items
        guard let authorizeURL = comps.url else {
            throw MCPOAuthError.metadataNotFound("could not construct authorization URL")
        }

        // 5. Open browser and await loopback redirect
        _ = await MainActor.run { NSWorkspace.shared.open(authorizeURL) }
        let callback = try await listener.awaitCallback(timeoutSeconds: 180)
        if let err = callback.error {
            throw MCPOAuthError.authorizationDenied(callback.errorDescription ?? err)
        }
        guard callback.state == expectedState else {
            throw MCPOAuthError.stateMismatch
        }
        guard let code = callback.code, !code.isEmpty else {
            throw MCPOAuthError.authorizationDenied("No authorization code returned")
        }

        // 6. Exchange code for Bearer token
        return try await exchangeCodeForToken(
            tokenEndpoint: metadata.tokenEndpoint,
            code: code,
            redirectURI: redirectURI,
            clientID: clientID,
            codeVerifier: verifier,
            resource: mcpURL.absoluteString
        )
    }

    // MARK: - Discovery & Registration

    static func discoverMetadata(for mcpURL: URL) async throws -> AuthServerMetadata {
        var authIssuerURL: URL?

        // RFC 9728 Protected Resource Metadata candidates:
        // 1) https://host/.well-known/oauth-protected-resource/<path>
        // 2) https://host/.well-known/oauth-protected-resource
        for candidate in protectedResourceCandidates(for: mcpURL) {
            if let json = try? await fetchJSON(url: candidate),
                let servers = json["authorization_servers"] as? [String],
                let first = servers.first,
                let parsed = URL(string: first)
            {
                authIssuerURL = parsed
                break
            }
        }

        let issuer = authIssuerURL ?? mcpURL
        for candidate in authServerMetadataCandidates(for: issuer) {
            if let json = try? await fetchJSON(url: candidate),
                let authStr = json["authorization_endpoint"] as? String,
                let tokenStr = json["token_endpoint"] as? String,
                let authURL = URL(string: authStr),
                let tokenURL = URL(string: tokenStr)
            {
                let regURL = (json["registration_endpoint"] as? String).flatMap(URL.init(string:))
                return AuthServerMetadata(
                    authorizationEndpoint: authURL,
                    tokenEndpoint: tokenURL,
                    registrationEndpoint: regURL
                )
            }
        }
        throw MCPOAuthError.metadataNotFound(mcpURL.host ?? mcpURL.absoluteString)
    }

    static func protectedResourceCandidates(for mcpURL: URL) -> [URL] {
        guard var comps = URLComponents(url: mcpURL, resolvingAgainstBaseURL: false) else { return [] }
        let originalPath = comps.path
        comps.query = nil
        comps.fragment = nil

        var urls: [URL] = []
        if !originalPath.isEmpty && originalPath != "/" {
            comps.path = "/.well-known/oauth-protected-resource" + originalPath
            if let u = comps.url { urls.append(u) }
        }
        comps.path = "/.well-known/oauth-protected-resource"
        if let u = comps.url { urls.append(u) }
        return urls
    }

    static func authServerMetadataCandidates(for issuer: URL) -> [URL] {
        guard var comps = URLComponents(url: issuer, resolvingAgainstBaseURL: false) else { return [] }
        let issuerPath = comps.path.hasSuffix("/") ? String(comps.path.dropLast()) : comps.path
        comps.query = nil
        comps.fragment = nil

        var urls: [URL] = []
        // Path-appended style (used by Superlogical Rex Community MCP and MCP SDK routers)
        comps.path = issuerPath + "/.well-known/oauth-authorization-server"
        if let u = comps.url { urls.append(u) }
        // RFC 8414 root-inserted style
        if !issuerPath.isEmpty {
            comps.path = "/.well-known/oauth-authorization-server" + issuerPath
            if let u = comps.url { urls.append(u) }
        }
        return urls
    }

    private static func fetchJSON(url: URL) async throws -> [String: Any] {
        var req = URLRequest(url: url, timeoutInterval: 8)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
            let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            throw MCPOAuthError.metadataNotFound(url.absoluteString)
        }
        return obj
    }

    private static func registerClient(at url: URL, redirectURI: String) async throws -> String {
        let payload: [String: Any] = [
            "client_name": "Context-Dock",
            "redirect_uris": [redirectURI],
            "grant_types": ["authorization_code", "refresh_token"],
            "response_types": ["code"],
            "token_endpoint_auth_method": "none",
        ]
        var req = URLRequest(url: url, timeoutInterval: 10)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let clientID = json["client_id"] as? String, !clientID.isEmpty
        else {
            let msg = String(data: data, encoding: .utf8) ?? "HTTP error"
            throw MCPOAuthError.registrationFailed(String(msg.prefix(160)))
        }
        return clientID
    }

    private static func exchangeCodeForToken(
        tokenEndpoint: URL,
        code: String,
        redirectURI: String,
        clientID: String,
        codeVerifier: String,
        resource: String
    ) async throws -> String {
        var comps = URLComponents()
        comps.queryItems = [
            URLQueryItem(name: "grant_type", value: "authorization_code"),
            URLQueryItem(name: "code", value: code),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "code_verifier", value: codeVerifier),
            URLQueryItem(name: "resource", value: resource),
        ]
        let bodyString = comps.percentEncodedQuery ?? ""

        var req = URLRequest(url: tokenEndpoint, timeoutInterval: 15)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.httpBody = bodyString.data(using: .utf8)

        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let accessToken = json["access_token"] as? String, !accessToken.isEmpty
        else {
            let msg = String(data: data, encoding: .utf8) ?? "invalid token response"
            throw MCPOAuthError.tokenExchangeFailed(String(msg.prefix(160)))
        }
        return accessToken
    }

    // MARK: - PKCE Helpers

    static func randomBase64URL(byteCount: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        _ = SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes)
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func sha256Base64URL(_ input: String) -> String {
        let digest = SHA256.hash(data: Data(input.utf8))
        return Data(digest).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

// MARK: - Strict 127.0.0.1 Loopback HTTP Callback Listener

private final class LoopbackCallbackServer: @unchecked Sendable {
    struct CallbackParams: Sendable {
        let code: String?
        let state: String?
        let error: String?
        let errorDescription: String?
    }

    private var fd: Int32
    let port: UInt16
    private let lock = NSLock()

    init() throws {
        let sock = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard sock >= 0 else {
            throw MCPOAuthError.loopbackFailed("socket() failed (\(errno))")
        }
        var yes: Int32 = 1
        setsockopt(sock, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

        let bindRes = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(sock, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindRes == 0 else {
            Darwin.close(sock)
            throw MCPOAuthError.loopbackFailed("bind(127.0.0.1) failed (\(errno))")
        }
        guard Darwin.listen(sock, 4) == 0 else {
            Darwin.close(sock)
            throw MCPOAuthError.loopbackFailed("listen() failed (\(errno))")
        }

        var bound = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameRes = withUnsafeMutablePointer(to: &bound) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.getsockname(sock, $0, &len)
            }
        }
        guard nameRes == 0 else {
            Darwin.close(sock)
            throw MCPOAuthError.loopbackFailed("getsockname() failed")
        }
        self.fd = sock
        self.port = UInt16(bigEndian: bound.sin_port)
    }

    func closeSocket() {
        lock.lock()
        defer { lock.unlock() }
        if fd >= 0 {
            Darwin.shutdown(fd, SHUT_RDWR)
            Darwin.close(fd)
            fd = -1
        }
    }

    func awaitCallback(timeoutSeconds: Double) async throws -> CallbackParams {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<CallbackParams, Error>) in
                let resumed = AtomicOnce()
                DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + timeoutSeconds) { [weak self] in
                    if resumed.tryClaim() {
                        self?.closeSocket()
                        cont.resume(throwing: MCPOAuthError.timedOut)
                    }
                }
                DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                    guard let self else { return }
                    while true {
                        let currentFD: Int32 = {
                            self.lock.lock()
                            defer { self.lock.unlock() }
                            return self.fd
                        }()
                        guard currentFD >= 0 else {
                            if resumed.tryClaim() {
                                cont.resume(throwing: CancellationError())
                            }
                            return
                        }
                        var clientAddr = sockaddr_in()
                        var clientLen = socklen_t(MemoryLayout<sockaddr_in>.size)
                        let clientFD = withUnsafeMutablePointer(to: &clientAddr) { ptr in
                            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                                Darwin.accept(currentFD, $0, &clientLen)
                            }
                        }
                        guard clientFD >= 0 else {
                            if resumed.tryClaim() {
                                cont.resume(throwing: CancellationError())
                            }
                            return
                        }
                        var buf = [UInt8](repeating: 0, count: 8192)
                        let n = Darwin.read(clientFD, &buf, buf.count)
                        guard n > 0,
                            let requestText = String(bytes: buf[0..<n], encoding: .utf8),
                            let firstLine = requestText.components(separatedBy: "\r\n").first
                        else {
                            Darwin.close(clientFD)
                            continue
                        }
                        let parts = firstLine.split(separator: " ")
                        guard parts.count >= 2, parts[1].hasPrefix("/callback") else {
                            let notFound = "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                            _ = notFound.withCString { Darwin.write(clientFD, $0, strlen($0)) }
                            Darwin.close(clientFD)
                            continue
                        }
                        let comps = URLComponents(string: "http://127.0.0.1" + String(parts[1]))
                        let q = Dictionary(
                            (comps?.queryItems ?? []).map { ($0.name, $0.value ?? "") },
                            uniquingKeysWith: { first, _ in first }
                        )
                        let html = """
                        <!doctype html><html><head><meta charset="utf-8"><title>Context-Dock</title></head>
                        <body style="font-family:-apple-system,system-ui,sans-serif;padding:48px;text-align:center;">
                        <h2>Connected to Context-Dock</h2>
                        <p>You can close this browser tab and return to Context-Dock.</p>
                        </body></html>
                        """
                        let resp = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(html.utf8.count)\r\nConnection: close\r\n\r\n\(html)"
                        _ = resp.withCString { Darwin.write(clientFD, $0, strlen($0)) }
                        Darwin.close(clientFD)
                        self.closeSocket()
                        if resumed.tryClaim() {
                            cont.resume(returning: CallbackParams(
                                code: q["code"],
                                state: q["state"],
                                error: q["error"],
                                errorDescription: q["error_description"]
                            ))
                        }
                        return
                    }
                }
            }
        } onCancel: { [weak self] in
            self?.closeSocket()
        }
    }
}

private final class AtomicOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false
    func tryClaim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !claimed else { return false }
        claimed = true
        return true
    }
}
