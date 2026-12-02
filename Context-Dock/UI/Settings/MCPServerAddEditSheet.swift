// MCPServerAddEditSheet.swift
// Add or edit an MCP server. Supports stdio (command + args) and HTTP+SSE (URL + bearer token).
// Bearer token is handled via SecureField and stored in Keychain by the caller (MCPServersSettingsPage).

import SwiftUI

struct MCPServerAddEditSheet: View {
    let editing: MCPServerConfig?
    let onSave: (MCPServerConfig, String?) -> Void
    let onDismiss: () -> Void

    @State private var name: String = ""
    @State private var command: String = ""
    @State private var argsText: String = ""
    @State private var url: String = ""
    @State private var token: String = ""
    @State private var transportKind: MCPTransport = .stdio
    @State private var validationResult: MCPValidationResult?
    @State private var isValidating: Bool = false
    @State private var showsRexNote: Bool = false

    init(
        editing: MCPServerConfig? = nil,
        onSave: @escaping (MCPServerConfig, String?) -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.editing = editing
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
                Button("Cancel", action: onDismiss)
                    .keyboardShortcut(.cancelAction)
                Button("Save") { saveAction() }
                    .keyboardShortcut(.defaultAction)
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
                        .onChange(of: transportKind) { _, _ in validationResult = nil }
                    }

                    // Name (always shown)
                    labeledField("Name") {
                        TextField("Server name", text: $name)
                            .textFieldStyle(.roundedBorder)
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
                            Label(isValidating ? "Validating…" : "Validate", systemImage: "checkmark.shield")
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
        .onAppear(perform: populateIfEditing)
    }

    // MARK: stdio fields

    private var stdioFields: some View {
        VStack(alignment: .leading, spacing: 14) {
            labeledField("Command") {
                HStack(spacing: 6) {
                    Image(systemName: "terminal")
                        .foregroundStyle(.secondary)
                        .font(.system(size: 12))
                    TextField("npx, node, python3, …", text: $command)
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: command) { _, _ in validationResult = nil }
                }
            }
            labeledField("Args") {
                TextField("Args (space-separated)", text: $argsText)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.body, design: .monospaced))
            }
        }
    }

    // MARK: HTTP + SSE fields

    private var httpFields: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Rex preset
            VStack(alignment: .leading, spacing: 8) {
                Button {
                    applyRexPreset()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "star.fill")
                            .foregroundStyle(.orange)
                        Text("Use Rex Community MCP Preset")
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                if showsRexNote {
                    Text("Name this server \u{201C}superlogical\u{201D}, not \u{201C}rex\u{201D}, to avoid conflicts with Rex skills.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            labeledField("URL") {
                TextField("https://example.com/mcp", text: $url)
                    .textFieldStyle(.roundedBorder)
                    .onChange(of: url) { _, _ in validationResult = nil }
            }

            labeledField("Bearer Token") {
                SecureField("Paste token here", text: $token)
                    .textFieldStyle(.roundedBorder)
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
        name.trimmingCharacters(in: .whitespaces).isEmpty ||
        (transportKind == .httpSSE && url.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    private var builtConfig: MCPServerConfig {
        var c = editing ?? MCPServerConfig(name: "", command: "")
        c.name = name.trimmingCharacters(in: .whitespaces)
        c.command = command.trimmingCharacters(in: .whitespaces)
        c.args = argsText.split(separator: " ").map(String.init)
        c.transportKind = transportKind
        c.url = url.trimmingCharacters(in: .whitespaces)
        c.hasCustomToken = !token.isEmpty
        return c
    }

    private func saveAction() {
        onSave(builtConfig, token.isEmpty ? nil : token)
    }

    private func validateAction() {
        let config = builtConfig
        isValidating = true
        Task {
            let result = await MCPServerManager.shared.validateServer(config)
            await MainActor.run {
                validationResult = result
                isValidating = false
            }
        }
    }

    private func applyRexPreset() {
        name = "superlogical"
        url = "https://superlogical.com/rex/api/mcp"
        showsRexNote = true
        NSWorkspace.shared.open(URL(string: "https://www.superlogical.com/rex/docs/beta/community-mcp")!)
    }

    private func populateIfEditing() {
        guard let e = editing else { return }
        name = e.name
        command = e.command
        argsText = e.argsDisplay
        url = e.url
        transportKind = e.transportKind
        token = MCPServerManager.shared.bearerToken(for: e.id) ?? ""
        showsRexNote = e.name == "superlogical"
    }
}
