// MCPServersSettingsPage.swift
// First-class settings page for all MCP servers. Shows status, transport, enable toggle,
// and surfaces add/edit/validate/link/remove per server. Empty state offers the Rex preset.

import SwiftUI

@MainActor
struct MCPServersSettingsPage: View {
    @ObservedObject private var mcpManager = MCPServerManager.shared
    @ObservedObject private var adapterManager = AppAdapterManager.shared
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor

    @State private var validationResults: [UUID: MCPValidationResult] = [:]
    @State private var validatingIDs: Set<UUID> = []
    @State private var signingInIDs: Set<UUID> = []
    @State private var addPreset: AddSheetRequest?
    @State private var editingConfig: MCPServerConfig?
    @State private var linkingConfig: MCPServerConfig?
    @State private var linkSelections: Set<String> = []
    @State private var pendingRemoval: MCPServerConfig?

    private struct AddSheetRequest: Identifiable {
        let id = UUID()
        let preset: MCPPreset?
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            if mcpManager.servers.isEmpty {
                emptyState
            } else {
                serverList
            }
        }
        .sheet(item: $addPreset) { req in
            MCPServerAddEditSheet(
                initialPreset: req.preset,
                onSave: { config, token in
                    let savedID = MCPServerManager.shared.addGlobal(config)
                    if let token {
                        MCPServerManager.shared.setBearerToken(token, for: savedID)
                    } else if config.transportKind == .stdio {
                        MCPServerManager.shared.setBearerToken(nil, for: savedID)
                    }
                    addPreset = nil
                },
                onDismiss: {
                    addPreset = nil
                }
            )
        }
        .sheet(item: $editingConfig) { editing in
            MCPServerAddEditSheet(
                editing: editing,
                onSave: { updated, token in
                    MCPServerManager.shared.update(updated)
                    MCPServerManager.shared.setBearerToken(token, for: updated.id)
                    validationResults.removeValue(forKey: updated.id)
                    editingConfig = nil
                },
                onDismiss: {
                    editingConfig = nil
                }
            )
        }
        .sheet(item: $linkingConfig) { config in
            linkAppsSheet(for: config)
        }
        .confirmationDialog(
            "Remove “\(pendingRemoval?.name ?? "server")”?",
            isPresented: Binding(
                get: { pendingRemoval != nil },
                set: { if !$0 { pendingRemoval = nil } }),
            titleVisibility: .visible
        ) {
            Button("Remove Server", role: .destructive) {
                if let server = pendingRemoval {
                    MCPServerManager.shared.remove(serverID: server.id)
                    validationResults.removeValue(forKey: server.id)
                }
                pendingRemoval = nil
            }
            Button("Cancel", role: .cancel) { pendingRemoval = nil }
        } message: {
            Text("This removes the MCP server and clears any stored Keychain token.")
        }
    }

    // MARK: Header

    private var headerBar: some View {
        HStack(spacing: 0) {
            SettingsPageHeader(page: .mcpServers)
            Spacer(minLength: 0)
            Button {
                addPreset = AddSheetRequest(preset: nil)
            } label: {
                Label("Add Server", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
            .padding(.trailing, 24)
        }
        .background(Color(NSColor.controlBackgroundColor))
    }

    // MARK: Empty state

    private var emptyState: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "server.rack")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(spacing: 6) {
                Text("No MCP servers yet.")
                    .font(.headline)
                Text("MCP servers extend Dora with live data, tools, and search over local stdio commands or remote HTTP + SSE endpoints.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
            }
            HStack(spacing: 12) {
                Button {
                    addPreset = AddSheetRequest(preset: .rexLocal)
                } label: {
                    Label("Add Rex Local MCP", systemImage: "terminal.fill")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)

                Button {
                    addPreset = AddSheetRequest(preset: .rexCommunity)
                } label: {
                    Label("Add Rex Docs MCP", systemImage: "star.fill")
                }
                .tint(.orange)
                .buttonStyle(.bordered)
                .controlSize(.regular)

                Button {
                    addPreset = AddSheetRequest(preset: nil)
                } label: {
                    Label("Add Custom Server", systemImage: "plus.circle")
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(28)
    }

    // MARK: Server list

    private var serverList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(mcpManager.servers.enumerated()), id: \.element.id) { idx, config in
                        if idx > 0 { Divider().padding(.leading, 48) }
                        serverRow(config)
                    }
                }
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color(NSColor.controlBackgroundColor))
                )
                .padding(24)
            }
            .frame(maxWidth: 780, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func serverRow(_ config: MCPServerConfig) -> some View {
        let isValidating = validatingIDs.contains(config.id)
        let isSigningIn = signingInIDs.contains(config.id)
        let validation = validationResults[config.id]

        return HStack(spacing: 12) {
            if differentiateWithoutColor {
                Image(systemName: MCPServerAccessibility.statusSymbol(
                    isEnabled: config.isEnabled,
                    validationResult: validation
                ))
                .font(.caption.weight(.semibold))
                .foregroundStyle(statusColor(for: config))
                .frame(width: 14)
                .padding(.leading, 10)
                .accessibilityHidden(true)
            } else {
                Circle()
                    .fill(statusColor(for: config))
                    .frame(width: 8, height: 8)
                    .padding(.leading, 12)
                    .accessibilityHidden(true)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(config.name)
                        .font(.body.weight(.medium))
                    transportBadge(config.transportKind)
                    if !config.bundleIds.isEmpty {
                        Text("\(config.bundleIds.count) \(config.bundleIds.count == 1 ? "app" : "apps")")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Text(subtitleText(for: config))
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(config.name)
            .accessibilityValue(MCPServerAccessibility.rowSummaryValue(
                config: config,
                isValidating: isValidating,
                isSigningIn: isSigningIn,
                validationResult: validation
            ))

            Spacer()

            Toggle("Enabled", isOn: Binding(
                get: { config.isEnabled },
                set: { MCPServerManager.shared.setEnabled($0, serverID: config.id) }
            ))
            .toggleStyle(.switch)
            .controlSize(.mini)
            .labelsHidden()
            .accessibilityLabel("\(config.name) enabled")

            contextMenu(for: config)
                .padding(.trailing, 8)
        }
        .padding(.vertical, 8)
    }

    private func subtitleText(for config: MCPServerConfig) -> String {
        if signingInIDs.contains(config.id) {
            return "Waiting for browser OAuth sign-in…"
        }
        if validatingIDs.contains(config.id) {
            return "Testing connection…"
        }
        if let result = validationResults[config.id] {
            switch result {
            case .valid(let detail): return "\(config.endpointDisplay) · \(detail)"
            case .invalid(let reason): return "\(config.endpointDisplay) · \(reason)"
            }
        }
        return config.endpointDisplay
    }

    private func transportBadge(_ transport: MCPTransport) -> some View {
        Text(transport == .stdio ? "stdio" : "HTTP+SSE")
            .font(.system(size: 10, weight: .medium))
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(
                Capsule()
                    .fill(transport == .stdio
                        ? Color.blue.opacity(0.12)
                        : Color.orange.opacity(0.12))
            )
            .foregroundStyle(transport == .stdio ? .blue : .orange)
    }

    private func contextMenu(for config: MCPServerConfig) -> some View {
        Menu {
            Button("Edit…") {
                editingConfig = config
            }
            if config.transportKind == .httpSSE {
                Button(signingInIDs.contains(config.id) ? "Waiting for Browser…" : "Sign in with Browser (OAuth)…") {
                    guard signingInIDs.insert(config.id).inserted else { return }
                    Task {
                        do {
                            try await MCPServerManager.shared.signInWithOAuth(for: config.id)
                            let updated = MCPServerManager.shared.servers.first(where: { $0.id == config.id }) ?? config
                            let result = await MCPServerManager.shared.validateServer(updated)
                            validationResults[config.id] = result
                        } catch {
                            validationResults[config.id] = .invalid(reason: error.localizedDescription)
                        }
                        signingInIDs.remove(config.id)
                    }
                }
                .disabled(signingInIDs.contains(config.id))
            }
            Button(validatingIDs.contains(config.id) ? "Testing…" : "Test Connection") {
                guard validatingIDs.insert(config.id).inserted else { return }
                Task {
                    let result = await MCPServerManager.shared.validateServer(config)
                    validationResults[config.id] = result
                    validatingIDs.remove(config.id)
                }
            }
            .disabled(validatingIDs.contains(config.id))
            Button("Link to Apps…") {
                linkSelections = Set(config.bundleIds.map { $0.lowercased() })
                linkingConfig = config
            }
            Divider()
            Button("Remove", role: .destructive) {
                pendingRemoval = config
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Actions for \(config.name)")
        .accessibilityHint("Edit, test connection, link to apps, or remove server")
    }

    // MARK: Link to Apps sheet

    private func linkAppsSheet(for config: MCPServerConfig) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text("Link “\(config.name)” to Apps")
                    .font(.headline)
                Spacer()
                Button("Cancel") {
                    linkingConfig = nil
                }
                .keyboardShortcut(.cancelAction)
                Button("Done") {
                    let canonicalByLower = Dictionary(
                        uniqueKeysWithValues: adapterManager.adapters.map { ($0.bundleId.lowercased(), $0.bundleId) }
                    )
                    let resolved = linkSelections.map { canonicalByLower[$0] ?? $0 }
                    MCPServerManager.shared.setLinkedApps(resolved, for: config.id)
                    linkingConfig = nil
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
            }
            .padding(16)
            Divider()
            if adapterManager.adapters.isEmpty {
                Text("No app adapters configured yet. Open Apps & Integrations to enable an app first.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(20)
                    .frame(maxWidth: .infinity, minHeight: 160)
            } else {
                List(adapterManager.adapters, id: \.bundleId) { adapter in
                    Toggle(isOn: Binding(
                        get: { linkSelections.contains(adapter.bundleId.lowercased()) },
                        set: { on in
                            let key = adapter.bundleId.lowercased()
                            if on { linkSelections.insert(key) }
                            else { linkSelections.remove(key) }
                        }
                    )) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(adapter.appName)
                            Text(adapter.bundleId)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(minHeight: 220)
            }
        }
        .frame(width: 380)
    }

    // MARK: Status helpers

    private func statusColor(for config: MCPServerConfig) -> Color {
        guard config.isEnabled else { return .secondary.opacity(0.45) }
        guard let result = validationResults[config.id] else { return .yellow }
        switch result {
        case .valid: return .green
        case .invalid: return .red
        }
    }
}

enum MCPServerAccessibility {
    static func statusDescription(
        isEnabled: Bool,
        isValidating: Bool,
        isSigningIn: Bool,
        validationResult: MCPValidationResult?
    ) -> String {
        guard isEnabled else { return "Disabled" }
        if isSigningIn { return "Waiting for browser sign-in" }
        if isValidating { return "Testing connection" }
        guard let validationResult else { return "Enabled, not tested" }
        switch validationResult {
        case .valid(let detail):
            return detail.isEmpty ? "Connected" : "Connected, \(detail)"
        case .invalid(let reason):
            return reason.isEmpty ? "Connection failed" : "Connection failed, \(reason)"
        }
    }

    static func statusSymbol(isEnabled: Bool, validationResult: MCPValidationResult?) -> String {
        guard isEnabled else { return "minus.circle" }
        guard let validationResult else { return "circle.dotted" }
        switch validationResult {
        case .valid: return "checkmark.circle.fill"
        case .invalid: return "exclamationmark.triangle.fill"
        }
    }

    static func rowSummaryValue(
        config: MCPServerConfig,
        isValidating: Bool,
        isSigningIn: Bool,
        validationResult: MCPValidationResult?
    ) -> String {
        let transport = config.transportKind == .stdio ? "stdio" : "HTTP+SSE"
        let status = statusDescription(
            isEnabled: config.isEnabled,
            isValidating: isValidating,
            isSigningIn: isSigningIn,
            validationResult: validationResult
        )
        var parts = [status, transport]
        if !config.bundleIds.isEmpty {
            let count = config.bundleIds.count
            parts.append("\(count) linked \(count == 1 ? "app" : "apps")")
        }
        if !config.endpointDisplay.isEmpty {
            parts.append(config.endpointDisplay)
        }
        return parts.joined(separator: " · ")
    }
}
