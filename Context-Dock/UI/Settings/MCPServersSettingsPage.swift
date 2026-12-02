// MCPServersSettingsPage.swift
// First-class settings page for all MCP servers. Shows status, transport, enable toggle,
// and surfaces add/edit/validate/link/remove per server. Empty state offers the Rex preset.

import SwiftUI

@MainActor
struct MCPServersSettingsPage: View {
    @ObservedObject private var mcpManager = MCPServerManager.shared
    @ObservedObject private var adapterManager = AppAdapterManager.shared

    @State private var validationResults: [UUID: MCPValidationResult] = [:]
    @State private var showsAddSheet = false
    @State private var addAsRexPreset = false
    @State private var editingConfig: MCPServerConfig?
    @State private var showsEditSheet = false
    @State private var linkingConfig: MCPServerConfig?
    @State private var showsLinkSheet = false
    @State private var linkSelections: Set<String> = []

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
        .sheet(isPresented: $showsAddSheet) {
            MCPServerAddEditSheet(
                onSave: { config, token in
                    MCPServerManager.shared.addGlobal(config)
                    if let token { MCPServerManager.shared.setBearerToken(token, for: config.id) }
                    showsAddSheet = false
                    addAsRexPreset = false
                },
                onDismiss: {
                    showsAddSheet = false
                    addAsRexPreset = false
                }
            )
        }
        .sheet(isPresented: $showsEditSheet) {
            if let editing = editingConfig {
                MCPServerAddEditSheet(
                    editing: editing,
                    onSave: { updated, token in
                        MCPServerManager.shared.update(updated)
                        MCPServerManager.shared.setBearerToken(token, for: updated.id)
                        showsEditSheet = false
                        editingConfig = nil
                    },
                    onDismiss: {
                        showsEditSheet = false
                        editingConfig = nil
                    }
                )
            }
        }
        .sheet(isPresented: $showsLinkSheet) {
            if let config = linkingConfig {
                linkAppsSheet(for: config)
            }
        }
    }

    // MARK: Header

    private var headerBar: some View {
        HStack(spacing: 0) {
            SettingsPageHeader(page: .mcpServers)
            Spacer(minLength: 0)
            Button {
                addAsRexPreset = false
                showsAddSheet = true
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
            VStack(spacing: 6) {
                Text("No MCP servers yet.")
                    .font(.headline)
                Text("MCP servers extend Dora with live data, tools, and search from any service that supports the protocol.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 400)
            }
            HStack(spacing: 12) {
                Button {
                    addAsRexPreset = true
                    showsAddSheet = true
                } label: {
                    Label("Add Rex Community MCP", systemImage: "star.fill")
                }
                .tint(.orange)
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)

                Button {
                    addAsRexPreset = false
                    showsAddSheet = true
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
        HStack(spacing: 12) {
            // Status dot
            Circle()
                .fill(statusColor(for: config.id))
                .frame(width: 8, height: 8)
                .padding(.leading, 12)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(config.name)
                        .font(.system(size: 13, weight: .medium))
                    transportBadge(config.transportKind)
                }
                Text(config.transportKind == .stdio ? config.command : config.url)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            Toggle("", isOn: Binding(
                get: { config.isEnabled },
                set: { MCPServerManager.shared.setEnabled($0, serverID: config.id) }
            ))
            .toggleStyle(.switch)
            .controlSize(.mini)
            .labelsHidden()

            contextMenu(for: config)
                .padding(.trailing, 8)
        }
        .padding(.vertical, 8)
    }

    private func transportBadge(_ transport: MCPTransport) -> some View {
        Text(transport == .stdio ? "stdio" : "HTTP")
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
                showsEditSheet = true
            }
            Button("Validate") {
                Task {
                    let result = await MCPServerManager.shared.validateServer(config)
                    validationResults[config.id] = result
                }
            }
            Button("Link to Apps…") {
                linkingConfig = config
                linkSelections = Set(config.bundleIds)
                showsLinkSheet = true
            }
            Divider()
            Button("Remove", role: .destructive) {
                MCPServerManager.shared.remove(serverID: config.id)
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    // MARK: Link to Apps sheet

    private func linkAppsSheet(for config: MCPServerConfig) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text("Link \"\(config.name)\" to Apps")
                    .font(.headline)
                Spacer()
                Button("Done") {
                    applyLinkSelections(for: config)
                    showsLinkSheet = false
                    linkingConfig = nil
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(16)
            Divider()
            List(adapterManager.adapters, id: \.bundleId) { adapter in
                HStack {
                    Toggle(isOn: Binding(
                        get: { linkSelections.contains(adapter.bundleId) },
                        set: { on in
                            if on { linkSelections.insert(adapter.bundleId) }
                            else { linkSelections.remove(adapter.bundleId) }
                        }
                    )) {
                        Text(adapter.appName)
                    }
                }
            }
            .frame(minHeight: 200)
        }
        .frame(width: 340)
    }

    private func applyLinkSelections(for config: MCPServerConfig) {
        // Unlink bundles that were deselected
        for bundleId in config.bundleIds where !linkSelections.contains(bundleId) {
            MCPServerManager.shared.unlink(id: config.id, from: bundleId)
        }
        // Link newly selected bundles
        for bundleId in linkSelections where !config.bundleIds.contains(bundleId) {
            MCPServerManager.shared.add(config, linkedTo: bundleId)
        }
    }

    // MARK: Status helpers

    private func statusColor(for id: UUID) -> Color {
        guard let result = validationResults[id] else { return .yellow }
        switch result {
        case .valid: return .green
        case .invalid: return .red
        }
    }
}
