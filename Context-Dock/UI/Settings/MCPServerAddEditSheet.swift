// MCPServerAddEditSheet.swift
// Add or edit an MCP server. Supports stdio (command + args), HTTP+SSE (URL + Keychain bearer token
// or 1-click OAuth 2.1 browser sign-in), and universal JSON paste (Claude Code, Antigravity, Cursor, VS Code).

import AppKit
import SwiftUI

enum MCPPreset: Equatable {
    case rexCommunity
    case rexLocal
}

struct MCPServerAddEditSheet: View {
    private enum InputTab: String, CaseIterable {
        case stdio = "stdio"
        case httpSSE = "HTTP + SSE"
        case json = "Paste JSON"
    }

    let editing: MCPServerConfig?
    let initialPreset: MCPPreset?
    let onSave: (MCPServerConfig, String?) -> Void
    let onDismiss: () -> Void

    @State private var inputTab: InputTab = .stdio
    @State private var jsonText: String = ""
    @State private var jsonError: String?
    @State private var name: String = ""
    @State private var command: String = ""
    @State private var argsText: String = ""
    @State private var argsModified: Bool = false
    @State private var url: String = ""
    @State private var token: String = ""
    @State private var transportKind: MCPTransport = .stdio
    @State private var validationResult: MCPValidationResult?
    @State private var isValidating: Bool = false
    @State private var isSigningInOAuth: Bool = false
    @State private var oauthTask: Task<Void, Never>?
    @State private var validationTask: Task<Void, Never>?
    @State private var showsRexNote: Bool = false

    init(
        editing: MCPServerConfig? = nil,
        initialPreset: MCPPreset? = nil,
        onSave: @escaping (MCPServerConfig, String?) -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.editing = editing
        self.initialPreset = initialPreset
        self.onSave = onSave
        self.onDismiss = onDismiss
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(editing == nil ? "Add MCP Server" : "Edit MCP Server")
                    .font(.headline)
                Spacer()
                Button("Cancel") {
                    cancelTasks()
                    onDismiss()
                }
                .keyboardShortcut(.cancelAction)
                Button("Save") { saveAction() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(isSaveDisabled)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Transport")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        let availableTabs: [InputTab] = editing == nil ? InputTab.allCases : [.stdio, .httpSSE]
                        Picker("Transport", selection: $inputTab) {
                            ForEach(availableTabs, id: \.self) { tab in
                                Text(tab.rawValue).tag(tab)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .accessibilityLabel("MCP Transport")
                        .onChange(of: inputTab) { _, newTab in
                            if newTab == .stdio { transportKind = .stdio }
                            else if newTab == .httpSSE { transportKind = .httpSSE }
                            jsonError = nil
                            invalidateValidation()
                        }
                    }

                    if inputTab == .json {
                        jsonFields
                    } else {
                        labeledField("Name") {
                            TextField("Server name", text: $name)
                                .textFieldStyle(.roundedBorder)
                                .accessibilityLabel("Server Name")
                                .onChange(of: name) { _, _ in invalidateValidation() }
                        }

                        if inputTab == .stdio {
                            stdioFields
                        } else {
                            httpFields
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 10) {
                                Button {
                                    validateAction()
                                } label: {
                                    Label(isValidating ? "Testing…" : "Test Connection", systemImage: "checkmark.shield")
                                }
                                .disabled(isValidating || isSigningInOAuth || isSaveDisabled)

                                if inputTab == .httpSSE {
                                    Button {
                                        signInOAuthAction()
                                    } label: {
                                        Label(
                                            isSigningInOAuth ? "Waiting for Browser…" : "Sign in with Browser (OAuth)…",
                                            systemImage: "person.badge.key.fill")
                                    }
                                    .disabled(isSigningInOAuth || url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                                }
                            }

                            if let result = validationResult {
                                validationResultView(result)
                            }
                        }
                    }
                }
                .padding(20)
            }
        }
        .frame(width: 480)
        .onAppear(perform: populateInitialState)
        .onDisappear(perform: cancelTasks)
    }

    // MARK: JSON paste fields

    private var jsonFields: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Paste any MCP config snippet (`mcpServers` or `servers`). If an app like Yosei doesn't list Context-Dock in its agent dropdown, select Antigravity, Claude Code, or Cursor, click Copy, and paste here.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            TextEditor(text: $jsonText)
                .font(.system(size: 11, design: .monospaced))
                .autocorrectionDisabled()
                .frame(height: 170)
                .padding(8)
                .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(Color.secondary.opacity(0.15)))
                .accessibilityLabel("MCP JSON Configuration")
                .onChange(of: jsonText) { _, _ in jsonError = nil }

            if let jsonError {
                Label(jsonError, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .font(.caption)
            }
        }
    }

    // MARK: stdio fields

    private var stdioFields: some View {
        VStack(alignment: .leading, spacing: 14) {
            if MCPServerManager.rexLocalMCPScriptPath() != nil {
                Button {
                    applyRexLocalPreset()
                } label: {
                    Label("Use Installed Rex Local MCP (Sessions, Tabs & Panes)", systemImage: "terminal.fill")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            labeledField("Command") {
                HStack(spacing: 6) {
                    Image(systemName: "terminal")
                        .foregroundStyle(.secondary)
                        .font(.system(size: 12))
                        .accessibilityHidden(true)
                    TextField("npx, uvx, node, python3, …", text: $command)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel("Executable Command")
                        .onChange(of: command) { _, _ in invalidateValidation() }
                }
            }
            labeledField("Args") {
                TextField("Args (space-separated)", text: $argsText)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.body, design: .monospaced))
                    .accessibilityLabel("Command Arguments")
                    .onChange(of: argsText) { oldVal, newVal in
                        if oldVal != newVal {
                            argsModified = true
                            invalidateValidation()
                        }
                    }
            }
        }
    }

    // MARK: HTTP + SSE fields

    private var httpFields: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Button {
                        applyRexPreset(openDocs: false)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "star.fill")
                                .foregroundStyle(.orange)
                            Text("Use Rex Community Docs MCP Preset")
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    if showsRexNote,
                        let docsURL = URL(string: MCPServerManager.rexCommunityMCPDocsURL)
                    {
                        Button("Open Docs") {
                            NSWorkspace.shared.open(docsURL)
                        }
                        .buttonStyle(.link)
                        .controlSize(.small)
                    }
                }

                if showsRexNote {
                    Text("Named “superlogical” (so it doesn't collide with local Rex skills). Click “Sign in with Browser (OAuth)…” below to authorize via Discord, then Save.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            labeledField("URL") {
                TextField("https://example.com/mcp", text: $url)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("MCP Server URL")
                    .onChange(of: url) { _, _ in invalidateValidation() }
            }

            labeledField("Bearer Token (stored in Keychain — or click Sign in with Browser below)") {
                SecureField("Optional bearer token (filled automatically on OAuth sign-in)", text: $token)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Bearer Token")
                    .onChange(of: token) { _, _ in invalidateValidation() }
            }
        }
    }

    // MARK: Helpers

    @ViewBuilder
    private func labeledField<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            content()
        }
    }

    @ViewBuilder
    private func validationResultView(_ result: MCPValidationResult) -> some View {
        switch result {
        case .valid(let detail):
            Label(detail, systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .font(.caption)
        case .invalid(let reason):
            Label(reason, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
                .font(.caption)
        }
    }

    private var isSaveDisabled: Bool {
        if inputTab == .json {
            return jsonText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            (transportKind == .stdio && command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) ||
            (transportKind == .httpSSE && url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    private var builtConfig: MCPServerConfig {
        let trimmedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        var c = editing ?? MCPServerConfig(name: "", command: "")
        c.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        c.command = transportKind == .stdio ? command.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        if transportKind == .stdio {
            if let editing, !argsModified {
                c.args = editing.args
            } else {
                c.args = argsText.split(separator: " ").map(String.init)
            }
        } else {
            c.args = []
        }
        c.transportKind = transportKind
        c.url = transportKind == .httpSSE ? url.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        c.hasCustomToken = transportKind == .httpSSE && !trimmedToken.isEmpty
        return c
    }

    private func cancelTasks() {
        validationTask?.cancel()
        oauthTask?.cancel()
        isValidating = false
        isSigningInOAuth = false
    }

    private func invalidateValidation() {
        validationTask?.cancel()
        isValidating = false
        validationResult = nil
    }

    private func saveAction() {
        cancelTasks()
        if inputTab == .json {
            let added = MCPServerManager.shared.addFromJSON(jsonText, linkedTo: "")
            if added == 0 {
                jsonError = "No MCP servers found. Paste a { \"mcpServers\": { … } } or { \"servers\": { … } } JSON block."
                return
            }
            onDismiss()
            return
        }
        let trimmedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveToken = (transportKind == .httpSSE && !trimmedToken.isEmpty) ? trimmedToken : nil
        onSave(builtConfig, effectiveToken)
    }

    private func signInOAuthAction() {
        oauthTask?.cancel()
        invalidateValidation()
        let targetURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
        isSigningInOAuth = true
        oauthTask = Task {
            do {
                let accessToken = try await MCPOAuthService.authorize(mcpURLString: targetURL)
                guard !Task.isCancelled else { return }
                token = accessToken
                isSigningInOAuth = false
                validateAction()
            } catch is CancellationError {
                isSigningInOAuth = false
            } catch {
                guard !Task.isCancelled else { return }
                isSigningInOAuth = false
                validationResult = .invalid(reason: error.localizedDescription)
            }
        }
    }

    private func validateAction() {
        validationTask?.cancel()
        let config = builtConfig
        let trimmedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveToken = (transportKind == .httpSSE && !trimmedToken.isEmpty) ? trimmedToken : nil
        isValidating = true
        validationTask = Task {
            let result = await MCPServerManager.shared.validateServer(
                config,
                tokenOverride: effectiveToken)
            guard !Task.isCancelled else { return }
            validationResult = result
            isValidating = false
        }
    }

    private func applyRexLocalPreset() {
        guard let script = MCPServerManager.rexLocalMCPScriptPath() else { return }
        inputTab = .stdio
        transportKind = .stdio
        name = "rex-local"
        command = "/usr/bin/python3"
        argsText = script
        argsModified = true
        showsRexNote = false
        invalidateValidation()
    }

    private func applyRexPreset(openDocs: Bool) {
        inputTab = .httpSSE
        transportKind = .httpSSE
        name = "superlogical"
        url = MCPServerManager.rexCommunityMCPURL
        showsRexNote = true
        invalidateValidation()
        if openDocs, let docsURL = URL(string: MCPServerManager.rexCommunityMCPDocsURL) {
            NSWorkspace.shared.open(docsURL)
        }
    }

    private func populateInitialState() {
        if let e = editing {
            name = e.name
            command = e.command
            argsText = e.argsDisplay
            argsModified = false
            url = e.url
            transportKind = e.transportKind
            inputTab = e.transportKind == .stdio ? .stdio : .httpSSE
            token = MCPServerManager.shared.bearerToken(for: e.id) ?? ""
            showsRexNote = e.name == "superlogical"
            validationResult = nil
        } else if initialPreset == .rexCommunity {
            applyRexPreset(openDocs: false)
        } else if initialPreset == .rexLocal {
            applyRexLocalPreset()
        }
    }
}

// MARK: - App-Scoped Add MCP Server Sheet

struct AddMCPServerSheet: View {
    let appName: String
    let bundleId: String
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var mcpManager = MCPServerManager.shared

    private enum Mode: String, CaseIterable {
        case manual = "stdio"
        case httpSSE = "HTTP + SSE"
        case json = "Paste JSON"
    }
    @State private var mode: Mode = .manual
    @State private var jsonText: String = ""
    @State private var name: String = ""
    @State private var command: String = ""
    @State private var argsText: String = ""
    @State private var urlText: String = ""
    @State private var bearerToken: String = ""
    @State private var errorText: String?
    @State private var statusText: String?
    @State private var isSigningInOAuth: Bool = false
    @State private var oauthTask: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "cpu")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.purple)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Add MCP Server")
                        .font(.system(size: 15, weight: .semibold))
                    Text("Linked to \(appName)")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            if isRexBundle {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        if let rexScript = MCPServerManager.rexLocalMCPScriptPath() {
                            Button {
                                mode = .manual
                                name = "rex-local"
                                command = "/usr/bin/python3"
                                argsText = rexScript
                                errorText = nil
                                statusText = "Local Rex MCP ready — controls sessions, tabs, and panes on this Mac."
                            } label: {
                                Label("Use Installed Rex Local MCP", systemImage: "terminal.fill")
                            }
                            .buttonStyle(.bordered)
                        }

                        Button {
                            mode = .httpSSE
                            name = "superlogical"
                            urlText = MCPServerManager.rexCommunityMCPURL
                            errorText = nil
                            statusText = "Rex Community Docs & Discord MCP — click “Sign in with Browser (OAuth)…” below."
                        } label: {
                            Label("Rex Community Docs MCP", systemImage: "star.fill")
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }

            if let melonCommand {
                Button {
                    mode = .manual
                    name = "melon"
                    command = melonCommand
                    argsText = ""
                    errorText = nil
                } label: {
                    Label("Use Installed Melon Server", systemImage: "server.rack")
                }
                .buttonStyle(.bordered)
            }

            if isSafariBundle, let safariDriver = safariMCPDriverPath {
                VStack(alignment: .leading, spacing: 6) {
                    Button {
                        mode = .manual
                        name = "safari"
                        command = safariDriver
                        argsText = "--mcp"
                    } label: {
                        Label("Use Safari Technology Preview MCP", systemImage: "safari")
                    }
                    .buttonStyle(.bordered)
                    Text("Requires Safari Technology Preview 247+. Enable Safari → Settings → Developer → “Enable remote automation and external agents”, then Add.")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Picker("Input Mode", selection: $mode) {
                ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityLabel("MCP Input Mode")

            if mode == .json {
                Text("Paste a JSON configuration (`mcpServers` or `servers`). Tip: if an app like Yosei doesn't list Context-Dock in its agent dropdown, select Antigravity, Claude Code, or Cursor, click Copy, and paste here.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                TextEditor(text: $jsonText)
                    .font(.system(size: 11, design: .monospaced))
                    .autocorrectionDisabled()
                    .frame(height: 180)
                    .padding(8)
                    .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(Color.secondary.opacity(0.15)))
                    .accessibilityLabel("MCP JSON Configuration")
            } else if mode == .httpSSE {
                VStack(alignment: .leading, spacing: 10) {
                    mcpField("Name", "my-remote-mcp", $name)
                    mcpField("URL", "https://example.com/mcp", $urlText)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Bearer Token (stored in Keychain)")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button {
                                signInOAuth()
                            } label: {
                                Label(
                                    isSigningInOAuth ? "Waiting for Browser…" : "Sign in with Browser (OAuth)…",
                                    systemImage: "person.badge.key.fill")
                            }
                            .controlSize(.small)
                            .disabled(isSigningInOAuth || urlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                        SecureField("Optional bearer token (or click Sign in with Browser)", text: $bearerToken)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12))
                            .accessibilityLabel("Bearer Token")
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    mcpField("Name", "my-server", $name)
                    mcpField("Command", "/path/to/server-cli", $command)
                    mcpField("Arguments (space-separated)", "--mcp", $argsText)
                }
            }

            if let statusText {
                Text(statusText)
                    .font(.system(size: 11))
                    .foregroundStyle(.green)
            }

            if let errorText {
                Text(errorText)
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("Cancel") {
                    oauthTask?.cancel()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                Button("Add to \(appName)") { addServer() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(!canAdd)
            }
        }
        .padding(20)
        .frame(width: 480)
        .onAppear {
            if bundleId == "app.yosei.mac" {
                mode = .json
            }
        }
        .onDisappear { oauthTask?.cancel() }
    }

    private var canAdd: Bool {
        switch mode {
        case .json:
            return !jsonText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .httpSSE:
            return !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !urlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .manual:
            return !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    private var isRexBundle: Bool {
        bundleId.caseInsensitiveCompare("com.superlogical.rex") == .orderedSame
    }

    private var melonCommand: String? {
        guard bundleId == "surf.melon.browser",
              let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId)
        else { return nil }
        let path = appURL.appendingPathComponent("Contents/Resources/melon-service/bin/melon-mcp").path
        return FileManager.default.isExecutableFile(atPath: path) ? path : nil
    }

    private var isSafariBundle: Bool {
        bundleId == "com.apple.Safari" || bundleId == "com.apple.SafariTechnologyPreview"
    }

    private var safariMCPDriverPath: String? {
        let stp = "/Applications/Safari Technology Preview.app/Contents/MacOS/safaridriver"
        return FileManager.default.isExecutableFile(atPath: stp) ? stp : nil
    }

    private func signInOAuth() {
        oauthTask?.cancel()
        errorText = nil
        statusText = nil
        let targetURL = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
        isSigningInOAuth = true
        oauthTask = Task {
            do {
                let token = try await MCPOAuthService.authorize(mcpURLString: targetURL)
                guard !Task.isCancelled else { return }
                bearerToken = token
                isSigningInOAuth = false
                statusText = "Signed in via browser — token ready to save in Keychain."
            } catch is CancellationError {
                isSigningInOAuth = false
            } catch {
                guard !Task.isCancelled else { return }
                isSigningInOAuth = false
                errorText = error.localizedDescription
            }
        }
    }

    private func addServer() {
        oauthTask?.cancel()
        switch mode {
        case .json:
            let count = mcpManager.addFromJSON(jsonText, linkedTo: bundleId)
            if count == 0 {
                errorText = "No MCP servers found. Expected a { \"mcpServers\": { … } } or { \"servers\": { … } } object."
                return
            }
        case .httpSSE:
            let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedURL = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedToken = bearerToken.trimmingCharacters(in: .whitespacesAndNewlines)
            let config = MCPServerConfig(
                name: trimmedName,
                command: "",
                args: [],
                transportKind: .httpSSE,
                url: trimmedURL,
                hasCustomToken: !trimmedToken.isEmpty
            )
            mcpManager.add(config, linkedTo: bundleId)
            if !trimmedToken.isEmpty,
                let saved = mcpManager.servers.first(where: {
                    $0.name.caseInsensitiveCompare(trimmedName) == .orderedSame && $0.url == trimmedURL
                })
            {
                mcpManager.setBearerToken(trimmedToken, for: saved.id)
            }
        case .manual:
            let args = argsText.split(separator: " ").map(String.init)
            mcpManager.add(
                MCPServerConfig(
                    name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                    command: command.trimmingCharacters(in: .whitespacesAndNewlines),
                    args: args),
                linkedTo: bundleId)
        }
        dismiss()
    }

    @ViewBuilder
    private func mcpField(_ label: String, _ placeholder: String, _ text: Binding<String>)
        -> some View
    {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            TextField(placeholder, text: text)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12, design: .monospaced))
                .accessibilityLabel(label)
        }
    }
}
