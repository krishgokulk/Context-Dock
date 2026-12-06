// MCPServerAddEditSheet.swift
// Add or edit an MCP server. Supports stdio (command + args) and HTTP+SSE (URL + bearer token).
// Bearer token is handled via SecureField and stored in Keychain by the caller.

import AppKit
import SwiftUI

enum MCPPreset: Equatable {
    case rexCommunity
}

struct MCPServerAddEditSheet: View {
    let editing: MCPServerConfig?
    let initialPreset: MCPPreset?
    let onSave: (MCPServerConfig, String?) -> Void
    let onDismiss: () -> Void

    @State private var name: String = ""
    @State private var command: String = ""
    @State private var argsText: String = ""
    @State private var argsModified: Bool = false
    @State private var url: String = ""
    @State private var token: String = ""
    @State private var transportKind: MCPTransport = .stdio
    @State private var validationResult: MCPValidationResult?
    @State private var isValidating: Bool = false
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
            // Header
            HStack {
                Text(editing == nil ? "Add MCP Server" : "Edit MCP Server")
                    .font(.headline)
                Spacer()
                Button("Cancel") {
                    validationTask?.cancel()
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
                    // Transport picker
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Transport")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Picker("Transport", selection: $transportKind) {
                            Text("stdio").tag(MCPTransport.stdio)
                            Text("HTTP + SSE").tag(MCPTransport.httpSSE)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .accessibilityLabel("MCP Transport")
                        .onChange(of: transportKind) { _, _ in invalidateValidation() }
                    }

                    // Name (always shown)
                    labeledField("Name") {
                        TextField("Server name", text: $name)
                            .textFieldStyle(.roundedBorder)
                            .accessibilityLabel("Server Name")
                            .onChange(of: name) { _, _ in invalidateValidation() }
                    }

                    if transportKind == .stdio {
                        stdioFields
                    } else {
                        httpFields
                    }

                    // Validate
                    VStack(alignment: .leading, spacing: 6) {
                        Button {
                            validateAction()
                        } label: {
                            Label(isValidating ? "Validating…" : "Test Connection", systemImage: "checkmark.shield")
                        }
                        .disabled(isValidating || isSaveDisabled)

                        if let result = validationResult {
                            validationResultView(result)
                        }
                    }
                }
                .padding(20)
            }
        }
        .frame(width: 460)
        .onAppear(perform: populateInitialState)
        .onDisappear { validationTask?.cancel() }
    }

    // MARK: stdio fields

    private var stdioFields: some View {
        VStack(alignment: .leading, spacing: 14) {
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
            // Rex preset
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Button {
                        applyRexPreset(openDocs: false)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "star.fill")
                                .foregroundStyle(.orange)
                            Text("Use Rex Community MCP Preset")
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    if showsRexNote,
                        let docsURL = URL(string: "https://www.superlogical.com/rex/docs/beta/community-mcp")
                    {
                        Button("Open Docs") {
                            NSWorkspace.shared.open(docsURL)
                        }
                        .buttonStyle(.link)
                        .controlSize(.small)
                    }
                }

                if showsRexNote {
                    Text("Name this server “superlogical”, not “rex”, to avoid conflicts with Rex skills.")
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

            labeledField("Bearer Token (stored in Keychain)") {
                SecureField("Optional bearer token", text: $token)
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
        name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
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

    private func invalidateValidation() {
        validationTask?.cancel()
        isValidating = false
        validationResult = nil
    }

    private func saveAction() {
        validationTask?.cancel()
        let trimmedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveToken = (transportKind == .httpSSE && !trimmedToken.isEmpty) ? trimmedToken : nil
        onSave(builtConfig, effectiveToken)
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

    private func applyRexPreset(openDocs: Bool) {
        transportKind = .httpSSE
        name = "superlogical"
        url = "https://superlogical.com/rex/api/mcp"
        showsRexNote = true
        invalidateValidation()
        if openDocs, let docsURL = URL(string: "https://www.superlogical.com/rex/docs/beta/community-mcp") {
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
            token = MCPServerManager.shared.bearerToken(for: e.id) ?? ""
            showsRexNote = e.name == "superlogical"
            validationResult = nil
        } else if initialPreset == .rexCommunity {
            applyRexPreset(openDocs: false)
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
                Text("Paste a JSON configuration with a top-level mcpServers object (supports both stdio command/args and HTTP+SSE url/headers).")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                TextEditor(text: $jsonText)
                    .font(.system(size: 11, design: .monospaced))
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
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Bearer Token (stored in Keychain)")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                        SecureField("Optional bearer token", text: $bearerToken)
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

            if let errorText {
                Text(errorText)
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Add to \(appName)") { addServer() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(!canAdd)
            }
        }
        .padding(20)
        .frame(width: 460)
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

    private func addServer() {
        switch mode {
        case .json:
            let count = mcpManager.addFromJSON(jsonText, linkedTo: bundleId)
            if count == 0 {
                errorText = "No MCP servers found. Expected a { \"mcpServers\": { … } } object."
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
