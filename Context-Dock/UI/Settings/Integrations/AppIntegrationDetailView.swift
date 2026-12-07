import SwiftUI

/// Whether the app an integration was written for is still on this Mac.
///
/// An adapter outlives the app it targets: uninstalling leaves the integration behind, and
/// nothing removes it. The list says so rather than presenting a dead row as healthy.
enum IntegrationAppPresence {
    static func isInstalled(bundleID: String) -> Bool {
        guard !bundleID.hasPrefix("cli://") else { return true }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
    }
}

/// The real app icon, falling back to the adapter's SF Symbol when the app is not installed
/// on this Mac — an adapter can outlive the app it was written for.
struct IntegrationAppIcon: View {
    let bundleID: String
    let fallbackSymbol: String

    var body: some View {
        let image = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
            .map { NSWorkspace.shared.icon(forFile: $0.path) }

        Group {
            if let image {
                Image(nsImage: image).resizable().interpolation(.high)
            } else {
                Image(systemName: fallbackSymbol).resizable()
            }
        }
        .aspectRatio(contentMode: .fit)
    }
}

/// One app integration: its identity, its enabled state, and the three user-facing sections
/// everything it can do is filed under:
/// Tools & Skills, Connections, Agent, and Access & Permissions.
struct AppIntegrationDetailView: View {
    let summary: AppIntegrationSummary
    @Binding var selectedTab: IntegrationDetailTab

    @ObservedObject private var adapterManager = AppAdapterManager.shared
    @State private var editingAction: AdapterAction?
    @State private var showActionEditor = false
    @State private var pendingRemoval: AdapterAction?

    init(summary: AppIntegrationSummary, selectedTab: Binding<IntegrationDetailTab>) {
        self.summary = summary
        self._selectedTab = selectedTab
    }

    private var appTabBinding: Binding<AppDetailTab> {
        Binding(
            get: { selectedTab.appTab },
            set: { selectedTab = IntegrationDetailTab(appTab: $0) }
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ViewThatFits(in: .horizontal) {
                Picker("Section", selection: appTabBinding) {
                    ForEach(AppDetailTab.allCases) { tab in Text(tab.title).tag(tab) }
                }
                .pickerStyle(.segmented)
                .fixedSize(horizontal: true, vertical: false)
                Picker("Section", selection: appTabBinding) {
                    ForEach(AppDetailTab.allCases) { tab in Text(tab.title).tag(tab) }
                }
                .pickerStyle(.menu)
            }
            .labelsHidden()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .accessibilityLabel("Integration section")

            Divider()
            tabContent
        }
        .sheet(isPresented: $showActionEditor) {
            AdapterActionEditorSheet(bundleId: summary.bundleID, existing: editingAction) {
                showActionEditor = false
                editingAction = nil
            }
        }
        .confirmationDialog(
            "Remove “\(pendingRemoval?.name ?? "")”?",
            isPresented: Binding(
                get: { pendingRemoval != nil },
                set: { if !$0 { pendingRemoval = nil } }),
            titleVisibility: .visible
        ) {
            Button("Remove Capability", role: .destructive) {
                guard let action = pendingRemoval else { return }
                pendingRemoval = nil
                Task { await adapterManager.deleteAction(id: action.id, from: summary.bundleID) }
            }
            Button("Cancel", role: .cancel) { pendingRemoval = nil }
        } message: {
            Text("This deletes the capability from \(summary.appName). It cannot be undone.")
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            IntegrationAppIcon(bundleID: summary.bundleID, fallbackSymbol: summary.icon)
                .frame(width: 38, height: 38)

            VStack(alignment: .leading, spacing: 2) {
                Text(summary.appName)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .font(.system(size: 18, weight: .semibold))
                Text(summary.bundleID)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }

            Spacer()

            if let adapter = summary.adapter {
                Toggle("Enabled", isOn: Binding(
                    get: { adapter.isEnabled },
                    set: { adapterManager.setEnabled($0, for: summary.bundleID) }))
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .accessibilityLabel("\(summary.appName) integration enabled")

            }

        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    @ViewBuilder
    private var tabContent: some View {
        switch selectedTab.appTab {
        case .capabilities:
            AppIntegrationCapabilitiesView(
                summary: summary,
                onAddCapability: {
                    editingAction = nil
                    showActionEditor = true
                },
                onEditCapability: { action in
                    editingAction = action
                    showActionEditor = true
                },
                onRemoveCapability: { action in
                    pendingRemoval = action
                })
        case .agent:
            AppIntegrationAgentView(summary: summary)
        case .connections:
            AppConnectionsView(summary: summary).id(summary.bundleID)
        case .access:
            AppIntegrationAccessView(summary: summary)
        }
    }
}

private struct AppConnectionsView: View {
    let summary: AppIntegrationSummary
    @ObservedObject private var mcp = MCPServerManager.shared
    @ObservedObject private var api = APIConnectionStore.shared
    @State private var addingMCP = false
    @State private var addingAPI = false
    @State private var testing: Set<UUID> = []
    @State private var signingIn: Set<UUID> = []
    @State private var results: [UUID: String] = [:]
    @State private var removal: Removal?

    private struct Removal {
        let name: String
        let perform: () -> Void
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                connectionSection("MCP Servers", icon: "server.rack",
                                  description: "Connect a local stdio command or HTTP + SSE server to make its tools available to this app.",
                                  action: "Add MCP Server") { addingMCP = true } rows: {
                    let servers = mcp.servers(forBundleId: summary.bundleID, includeDisabled: true)
                    if servers.isEmpty { emptyRow("No MCP servers added") }
                    ForEach(servers) { server in
                        let statusLabel = server.isEnabled
                            ? "Registered · \(server.transportKind == .stdio ? "stdio" : "HTTP+SSE")"
                            : "Disabled · \(server.transportKind == .stdio ? "stdio" : "HTTP+SSE")"
                        SettingsPageRow(icon: "server.rack", iconColor: .accentColor, title: server.name,
                                        subtitle: results[server.id] ?? "\(statusLabel) · \(server.endpointDisplay)") {
                            Toggle("Enabled", isOn: Binding(
                                get: { server.isEnabled },
                                set: { enabled in
                                    mcp.setEnabled(enabled, serverID: server.id)
                                    if !enabled { results.removeValue(forKey: server.id) }
                                }
                            ))
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                            .labelsHidden()
                            .accessibilityLabel("\(server.name) enabled")

                            if server.transportKind == .httpSSE,
                                (!server.hasCustomToken || (results[server.id]?.localizedCaseInsensitiveContains("unauthorized") == true))
                            {
                                Button(signingIn.contains(server.id) ? "Signing In…" : "Sign In…") {
                                    signIn(server)
                                }
                                .disabled(!server.isEnabled || signingIn.contains(server.id))
                            }

                            Button(testing.contains(server.id) ? "Testing…" : "Test Connection") {
                                test(server)
                            }
                            .disabled(!server.isEnabled || testing.contains(server.id) || signingIn.contains(server.id))
                            removeButton(server.name) {
                                mcp.unlink(id: server.id, from: summary.bundleID)
                                results.removeValue(forKey: server.id)
                            }
                        }
                    }
                }
                connectionSection("UTCP / OpenAPI", icon: "link",
                                  description: "Connect an HTTP API using its UTCP manual or OpenAPI specification.",
                                  action: "Connect API") { addingAPI = true } rows: {
                    let connections = api.connections(for: summary.bundleID)
                    if connections.isEmpty { emptyRow("No APIs connected") }
                    ForEach(connections) { connection in
                        SettingsPageRow(icon: "link", iconColor: .accentColor, title: connection.name,
                                        subtitle: "\(connection.status == .connected ? "Configured" : "Disconnected") · \(connection.toolCount) endpoints") {
                            removeButton(connection.name) { api.disconnect(id: connection.id) }
                        }
                    }
                }
            }
            .frame(maxWidth: 760, alignment: .leading)
            .padding(20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .sheet(isPresented: $addingMCP) {
            AddMCPServerSheet(appName: summary.appName, bundleId: summary.bundleID)
        }
        .sheet(isPresented: $addingAPI) {
            IntegrationAPIConnectSheet(appName: summary.appName, bundleID: summary.bundleID) {
                addingAPI = false
            }
        }
        .confirmationDialog("Remove \(removal?.name ?? "connection")?", isPresented: Binding(
            get: { removal != nil }, set: { if !$0 { removal = nil } }
        ), titleVisibility: .visible) {
            Button("Remove Connection", role: .destructive) {
                removal?.perform()
                removal = nil
            }
        }
    }

    private func connectionSection<Rows: View>(
        _ title: String, icon: String, description: String, action: String,
        add: @escaping () -> Void, @ViewBuilder rows: () -> Rows
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Label(title, systemImage: icon).font(.headline)
                    Text(description).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button(action, action: add)
            }
            VStack(spacing: 0, content: rows)
                .padding(.horizontal, 12)
                .background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private func emptyRow(_ message: String) -> some View {
        Text(message).font(.caption).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 12)
    }

    private func removeButton(_ name: String, action: @escaping () -> Void) -> some View {
        Button(role: .destructive) { removal = Removal(name: name, perform: action) } label: {
            Image(systemName: "trash")
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("Remove \(name)")
    }

    private func test(_ server: MCPServerConfig) {
        guard testing.insert(server.id).inserted else { return }
        Task { @MainActor in
            let client = MCPClient(config: server)
            let result: String
            do {
                try await client.connect(discoverTools: false)
                let count = try await client.discoverToolCount()
                result = "Connected · \(count) tools found"
            } catch {
                result = "Connection failed · \(error.localizedDescription)"
            }
            await client.shutdown()
            results[server.id] = result
            testing.remove(server.id)
        }
    }

    private func signIn(_ server: MCPServerConfig) {
        guard signingIn.insert(server.id).inserted else { return }
        results[server.id] = "Waiting for browser OAuth sign-in…"
        Task { @MainActor in
            do {
                try await mcp.signInWithOAuth(for: server.id)
                signingIn.remove(server.id)
                if let refreshed = mcp.servers.first(where: { $0.id == server.id }) {
                    test(refreshed)
                }
            } catch {
                results[server.id] = "Sign-in failed · \(error.localizedDescription)"
                signingIn.remove(server.id)
            }
        }
    }
}
