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
/// 1. Capabilities & Skills
/// 2. Agent (AGENT.md)
/// 3. Access & Permissions
struct AppIntegrationDetailView: View {
    let summary: AppIntegrationSummary
    @Binding var selectedTab: IntegrationDetailTab

    @ObservedObject private var adapterManager = AppAdapterManager.shared
    @State private var editingAction: AdapterAction?
    @State private var showActionEditor = false
    @State private var mcpTarget: MCPSetupTarget?

    private struct MCPSetupTarget: Identifiable {
        let id: String
        let appName: String
    }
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
            Picker("Section", selection: appTabBinding) {
                ForEach(AppDetailTab.allCases) { tab in
                    Text(tab.title).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .accessibilityLabel("Integration section")

            Divider()
            tabContent
        }
        .sheet(item: $mcpTarget) { target in
            AddMCPServerSheet(appName: target.appName, bundleId: target.id)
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
                    .font(.system(size: 18, weight: .semibold))
                Text(summary.bundleID)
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

            Button {
                selectedTab = .actions
                mcpTarget = MCPSetupTarget(id: summary.bundleID, appName: summary.appName)
            } label: {
                Label("Add MCP Server", systemImage: "server.rack")
            }
            .buttonStyle(.bordered)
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
        case .access:
            AppIntegrationAccessView(summary: summary)
        }
    }
}
