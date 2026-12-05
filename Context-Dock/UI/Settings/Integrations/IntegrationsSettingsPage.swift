import SwiftUI

/// The one Settings destination for capabilities: Apps on one side of the scope switch,
/// Global on the other.
///
/// The page reads the existing managers and composes them into a snapshot once per body
/// evaluation; every display value below comes from that composition. The managers stay the
/// owners of persistence and mutation — this page only presents their editors.
struct IntegrationsSettingsPage: View {
    let destination: IntegrationDestination?

    @ObservedObject private var adapterManager = AppAdapterManager.shared
    @ObservedObject private var skillStore = SkillStore.shared
    @ObservedObject private var packageManager = TerminalPackageManager.shared
    @ObservedObject private var mcpManager = MCPServerManager.shared
    @ObservedObject private var apiStore = APIConnectionStore.shared
    @ObservedObject private var layeredExtensions = LayeredExtensionManager.shared
    @ObservedObject private var userExtensions = UserGlobalExtensionStore.shared
    @ObservedObject private var commandsObserver = SystemCommandsRegistryObserver.shared
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var computerUse = ComputerUseConsentStore.shared

    @State private var selection = IntegrationSelectionState()
    @State private var query = ""
    @State private var showBrowserInNarrowLayout = true
    @State private var pendingRemoval: AppIntegrationSummary?
    @State private var showComputerUseGrants = false

    // Creation flows, each presenting the editor that already owns that capability.
    @State private var showAdapterSheet = false
    @State private var showActionEditor = false
    @State private var showSkillEditor: AdapterSkill?
    @State private var showAppCLIPicker = false
    @State private var showGlobalCLIPicker = false
    @State private var showMCPSheet = false
    @State private var showShortcutPicker = false
    @State private var showAPIConnectSheet = false
    @State private var showCommandSheet = false
    @State private var showSelectionActionSheet = false
    @State private var importPreview: AdapterPackPreview?
    @State private var importError: String?

    var body: some View {
        let inventory = inventory
        let apps = IntegrationInventoryBuilder.filter(inventory.apps, query: query)
        let selectedApp = apps.first { $0.id == selection.selectedAppID }

        return VStack(spacing: 0) {
            headerBar
            Divider()

            GeometryReader { proxy in
                // Below this width the two columns cannot both be read, so the browser
                // collapses behind an explicit Back route rather than being clipped.
                let isNarrow = proxy.size.width < 980

                if isNarrow {
                    if showBrowserInNarrowLayout || selectedApp == nil && selection.scope == .apps {
                        browser(apps: apps, global: inventory.global)
                    } else {
                        VStack(spacing: 0) {
                            HStack {
                                Button {
                                    showBrowserInNarrowLayout = true
                                } label: {
                                    Label("All Integrations", systemImage: "chevron.left")
                                }
                                .buttonStyle(.plain)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 8)
                                .accessibilityLabel("Back to all integrations")
                                Spacer()
                            }
                            Divider()
                            detail(selectedApp: selectedApp, global: inventory.global)
                        }
                    }
                } else {
                    HStack(spacing: 0) {
                        browser(apps: apps, global: inventory.global)
                            .frame(width: 250)

                        Divider()

                        detail(selectedApp: selectedApp, global: inventory.global)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
        }
        .onAppear {
            if let destination { apply(destination) }
            selection.reconcile(availableAppIDs: apps.map(\.id))
        }
        .onChange(of: destination) { _, newValue in
            guard let newValue else { return }
            apply(newValue)
        }
        .onChange(of: selection.scope) { _, scope in
            showBrowserInNarrowLayout = scope == .apps
            if scope == .global && selection.tab == .connections {
                selection.tab = .overview
            }
        }
        .confirmationDialog(
            "Remove \(pendingRemoval?.appName ?? "") from Integrations?",
            isPresented: Binding(
                get: { pendingRemoval != nil },
                set: { if !$0 { pendingRemoval = nil } }),
            titleVisibility: .visible
        ) {
            Button("Remove Integration", role: .destructive) {
                guard let app = pendingRemoval else { return }
                pendingRemoval = nil
                Task {
                    await IntegrationRemovalService.removeAppIntegration(bundleId: app.bundleID)
                }
            }
            Button("Cancel", role: .cancel) { pendingRemoval = nil }
        } message: {
            Text(removalMessage)
        }
        .onChange(of: apps.map(\.id)) { _, ids in
            selection.reconcile(availableAppIDs: ids)
        }
        .modifier(IntegrationCreationSheets(
            bundleID: selectedApp?.bundleID,
            appName: selectedApp?.appName,
            linkedPackageIDs: Set((selectedApp?.cliTools ?? []).map(\.id)),
            linkedShortcutNames: Set((selectedApp?.shortcuts ?? [])
                .map { ($0.shortcutName ?? $0.name).lowercased() }),
            showAdapterSheet: $showAdapterSheet,
            showActionEditor: $showActionEditor,
            showSkillEditor: $showSkillEditor,
            showAppCLIPicker: $showAppCLIPicker,
            showGlobalCLIPicker: $showGlobalCLIPicker,
            showMCPSheet: $showMCPSheet,
            showShortcutPicker: $showShortcutPicker,
            showAPIConnectSheet: $showAPIConnectSheet,
            showCommandSheet: $showCommandSheet,
            showSelectionActionSheet: $showSelectionActionSheet,
            importPreview: $importPreview,
            importError: $importError,
            onAdapterCreated: { bundleID in selection.selectedAppID = bundleID }))
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 12) {
            SettingsPageHeader(page: .integrations)
            Spacer(minLength: 0)
            if selection.scope == .apps {
                computerUseMasterToggle
            }
            IntegrationAddMenu(
                actions: IntegrationAddAction.available(
                    scope: selection.scope,
                    tab: selection.tab),
                perform: perform)
                .padding(.trailing, 24)
        }
        .background(Color(NSColor.controlBackgroundColor))
    }

    /// The one global on/off for Computer Use, here in Apps because operating an app is an
    /// app-scoped decision — each app's own tier lives on its Access page; this is the master
    /// switch those pages point back to. Off here means no app is operated, whatever its tier.
    private var computerUseMasterToggle: some View {
        HStack(spacing: 8) {
            Image(systemName: "cursorarrow.click.2")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(computerUse.isMasterEnabled ? Color.orange : .secondary)
            VStack(alignment: .trailing, spacing: 1) {
                Text("Computer Use")
                    .font(.system(size: 12, weight: .medium))
                Text(computerUse.isMasterEnabled ? "Can operate apps" : "Off for all apps")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            Toggle("", isOn: $computerUse.isMasterEnabled)
                .labelsHidden()
                .controlSize(.small)
                .help("Let DoraX press an app's own menus when nothing it publishes can do the job. Each app's tier is set on its Access page.")

            // Every standing grant with its own Remove — including "Always for …" chosen in the
            // corner's Selection card, whose app may have no adapter and so no Access page of its
            // own to revoke it from. The master toggle only suspends grants; this revokes them.
            let granted = computerUse.grantedBundleIDs()
            if !granted.isEmpty {
                Button {
                    showComputerUseGrants = true
                } label: {
                    Text("\(granted.count)")
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.orange.opacity(0.16), in: Capsule())
                }
                .buttonStyle(.plain)
                .help("\(granted.count) app\(granted.count == 1 ? "" : "s") granted — view and revoke")
                .popover(isPresented: $showComputerUseGrants, arrowEdge: .bottom) {
                    computerUseGrantsPopover(granted)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.04), in: Capsule())
    }

    private func computerUseGrantsPopover(_ granted: [String]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Apps Granted Computer Use")
                .font(.system(size: 13, weight: .semibold))
            Text("Each app may also be set on its own Access page; apps granted from Selection Scope appear only here.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Divider()
            ForEach(granted, id: \.self) { bundleID in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(Self.computerUseAppName(bundleID))
                            .font(.system(size: 12, weight: .medium))
                        Text(computerUse.mode(for: bundleID).title)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 16)
                    Button("Remove") { computerUse.revoke(for: bundleID) }
                        .controlSize(.small)
                }
            }
            if granted.count > 1 {
                Divider()
                Button("Turn All Off", role: .destructive) {
                    for bundleID in granted { computerUse.revoke(for: bundleID) }
                    showComputerUseGrants = false
                }
                .controlSize(.small)
            }
        }
        .padding(14)
        .frame(width: 320)
    }

    private static func computerUseAppName(_ bundleID: String) -> String {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
            .map { FileManager.default.displayName(atPath: $0.path) }?
            .replacingOccurrences(of: ".app", with: "") ?? bundleID
    }

    // MARK: - Composition

    /// Global CLI scope is resolved here, by the manager that owns that meaning, so the pure
    /// builder never has to consult a store to tell app scope from global scope.
    private var inventory: IntegrationInventory {
        // Referenced so SwiftUI re-composes when the non-observable command registry changes.
        _ = commandsObserver.revision

        let packages = packageManager.packages
        // `isUserAddedGlobalScope` answers "did the user add this tool deliberately", which
        // is true of a tool wired into one app as well. Global here means the narrower thing:
        // granted to every scope — pinned, or attached to a CLI identity rather than an app.
        let globalPackageIDs = Set(
            packages
                .filter(packageManager.isUserAddedGlobalScope)
                .filter { package in
                    let command = package.command.trimmingCharacters(in: .whitespacesAndNewlines)
                    if settings.isCLIToolPinned(command) { return true }
                    let cliScopeIDs = Set(["cli://\(command)", "cli_\(command)", command])
                    return package.contextAppBundleIds.contains { cliScopeIDs.contains($0) }
                }
                .map(\.id))

        return IntegrationInventoryBuilder.build(from: IntegrationInventorySnapshot(
            adapters: adapterManager.adapters,
            skills: skillStore.skills,
            packages: packages,
            globalPackageIDs: globalPackageIDs,
            mcpServers: mcpManager.servers,
            apiConnections: apiStore.connections,
            extensions: layeredExtensions.allExtensions,
            selectionRules: settings.axTriggerRules,
            commands: SystemCommandsRegistry.shared.commands))
    }

    /// A deep link names one integration; an active search could hide it, so the query is
    /// cleared rather than letting reconciliation move the selection somewhere else.
    private func apply(_ destination: IntegrationDestination) {
        if destination.bundleID != nil { query = "" }
        selection.apply(destination)
        showBrowserInNarrowLayout = destination.bundleID == nil && destination.scope == .apps
    }

    // MARK: - Browser

    private func browser(
        apps: [AppIntegrationSummary],
        global: GlobalIntegrationSummary
    ) -> some View {
        IntegrationBrowserView(
            scope: $selection.scope,
            query: $query,
            selectedAppID: Binding(
                get: { selection.selectedAppID },
                set: { selection.selectedAppID = $0; showBrowserInNarrowLayout = false }),
            apps: apps,
            global: global,
            onRemove: { pendingRemoval = $0 })
    }

    private var removalMessage: String {
        guard let app = pendingRemoval else { return "" }
        let preview = IntegrationInventoryBuilder.removalPreview(for: app)
        var lines = [
            "Deletes \(preview.removedActionCount) action\(preview.removedActionCount == 1 ? "" : "s")."
        ]
        if preview.unlinkedCLIToolCount > 0 {
            lines.append(
                "Unlinks \(preview.unlinkedCLIToolCount) CLI tool\(preview.unlinkedCLIToolCount == 1 ? "" : "s") — the tools stay installed.")
        }
        var kept: [String] = []
        if preview.retainedSkillCount > 0 {
            kept.append("\(preview.retainedSkillCount) skill\(preview.retainedSkillCount == 1 ? "" : "s")")
        }
        if preview.retainedMCPCount > 0 {
            kept.append("\(preview.retainedMCPCount) MCP server\(preview.retainedMCPCount == 1 ? "" : "s")")
        }
        if preview.retainedAPIConnectionCount > 0 {
            kept.append(
                "\(preview.retainedAPIConnectionCount) API connection\(preview.retainedAPIConnectionCount == 1 ? "" : "s")")
        }
        if !kept.isEmpty { lines.append("Keeps \(kept.joined(separator: ", ")).") }
        return lines.joined(separator: " ")
    }

    // MARK: - Detail

    @ViewBuilder
    private func detail(
        selectedApp: AppIntegrationSummary?,
        global: GlobalIntegrationSummary
    ) -> some View {
        switch selection.scope {
        case .apps:
            if let selectedApp {
                AppIntegrationDetailView(summary: selectedApp, selectedTab: $selection.tab)
            } else {
                emptyDetail(
                    icon: "app.dashed",
                    title: "No integration selected",
                    message: "Choose an app on the left, or add one from the Add menu.")
            }
        case .global:
            GlobalIntegrationDetailView(summary: global, selectedTab: $selection.tab)
        }
    }

    private func emptyDetail(icon: String, title: String, message: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 26))
                .foregroundStyle(.tertiary)
            Text(title)
                .font(.system(size: 13, weight: .medium))
            Text(message)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    // MARK: - Add

    private func perform(_ action: IntegrationAddAction) {
        switch action {
        case .chooseApp:
            showAdapterSheet = true
        case .importIntegration:
            guard let url = AdapterPackImporter.shared.pickPack() else { return }
            do {
                importPreview = try AdapterPackImporter.shared.loadPreview(from: url)
            } catch {
                importError = error.localizedDescription
            }
        case .addAction:
            showActionEditor = true
        case .addSkill:
            guard let bundleID = selection.selectedAppID else { return }
            showSkillEditor = AdapterSkill(
                adapterBundleId: bundleID,
                name: "",
                instructions: "")
        case .addCLITool:
            if selection.scope == .global {
                showGlobalCLIPicker = true
            } else {
                showAppCLIPicker = true
            }
        case .addMCPServer:
            showMCPSheet = true
        case .connectAPI:
            showAPIConnectSheet = true
        case .linkShortcut:
            showShortcutPicker = true
        case .addCommand:
            showCommandSheet = true
        case .addSelectionAction:
            showSelectionActionSheet = true
        }
    }
}

/// Every creation editor the workspace can present, kept out of the page body so the page
/// stays readable. Each case hands off to the sheet that already owns that capability.
private struct IntegrationCreationSheets: ViewModifier {
    let bundleID: String?
    let appName: String?
    let linkedPackageIDs: Set<UUID>
    let linkedShortcutNames: Set<String>

    @Binding var showAdapterSheet: Bool
    @Binding var showActionEditor: Bool
    @Binding var showSkillEditor: AdapterSkill?
    @Binding var showAppCLIPicker: Bool
    @Binding var showGlobalCLIPicker: Bool
    @Binding var showMCPSheet: Bool
    @Binding var showShortcutPicker: Bool
    @Binding var showAPIConnectSheet: Bool
    @Binding var showCommandSheet: Bool
    @Binding var showSelectionActionSheet: Bool
    @Binding var importPreview: AdapterPackPreview?
    @Binding var importError: String?
    let onAdapterCreated: (String) -> Void

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $showAdapterSheet) {
                NewAdapterSheet { appName, bundleId, icon in
                    Task {
                        await AppAdapterManager.shared.createAdapter(
                            appName: appName,
                            bundleId: bundleId,
                            icon: icon)
                        await MainActor.run {
                            onAdapterCreated(bundleId)
                            showAdapterSheet = false
                        }
                    }
                }
            }
            .sheet(isPresented: $showActionEditor) {
                if let bundleID {
                    AdapterActionEditorSheet(bundleId: bundleID, existing: nil) {
                        showActionEditor = false
                    }
                }
            }
            .sheet(item: $showSkillEditor) { skill in
                SkillEditorSheet(skill: skill) { saved in
                    if let saved { SkillStore.shared.upsert(saved) }
                    showSkillEditor = nil
                }
            }
            .sheet(isPresented: $showAppCLIPicker) {
                if let bundleID {
                    AppCLIToolPickerSheet(
                        appName: appName ?? bundleID,
                        bundleId: bundleID,
                        alreadyLinked: linkedPackageIDs)
                }
            }
            .sheet(isPresented: $showGlobalCLIPicker) {
                GlobalCLIToolPickerSheet { package in
                    AppSettings.shared.pinCLITool(package.command)
                    showGlobalCLIPicker = false
                }
            }
            .sheet(isPresented: $showMCPSheet) {
                if let bundleID {
                    AddMCPServerSheet(appName: appName ?? bundleID, bundleId: bundleID)
                }
            }
            .sheet(isPresented: $showShortcutPicker) {
                if let bundleID {
                    AppShortcutPickerSheet(
                        appName: appName ?? bundleID,
                        bundleId: bundleID,
                        alreadyLinked: linkedShortcutNames,
                        onPick: { shortcut in linkShortcut(shortcut, to: bundleID) })
                }
            }
            .sheet(isPresented: $showAPIConnectSheet) {
                if let bundleID {
                    IntegrationAPIConnectSheet(
                        appName: appName ?? bundleID,
                        bundleID: bundleID,
                        onDone: { showAPIConnectSheet = false })
                }
            }
            .sheet(isPresented: $showCommandSheet) {
                SystemCommandCreateSheet { command in
                    SystemCommandsRegistry.shared.add(command)
                    SystemCommandsRegistryObserver.shared.reload()
                    showCommandSheet = false
                }
            }
            .sheet(isPresented: $showSelectionActionSheet) {
                UserGlobalExtensionCreateSheet { ext in
                    UserGlobalExtensionStore.shared.add(ext)
                    showSelectionActionSheet = false
                }
            }
            .sheet(item: $importPreview) { preview in
                AdapterPackImportPreviewSheet(
                    preview: preview,
                    onCancel: { importPreview = nil },
                    onImport: {
                        Task {
                            let ok = await AdapterPackImporter.shared.install(preview)
                            await MainActor.run {
                                importPreview = nil
                                if !ok { importError = "Couldn't install the integration." }
                            }
                        }
                    })
            }
            .alert(
                "Import failed",
                isPresented: Binding(
                    get: { importError != nil },
                    set: { if !$0 { importError = nil } })
            ) {
                Button("OK", role: .cancel) { importError = nil }
            } message: {
                Text(importError ?? "")
            }
    }

    /// Same shape the App Adapters page writes, so a shortcut linked from either place is
    /// the same record.
    private func linkShortcut(_ shortcut: MacShortcut, to bundleID: String) {
        let name = shortcut.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !linkedShortcutNames.contains(name.lowercased()) else { return }

        let action = AdapterAction(
            id: "shortcut-\(UUID().uuidString.prefix(8))",
            name: name,
            icon: shortcut.iconName,
            description: "Run the “\(name)” shortcut",
            triggers: [name],
            type: .shortcut,
            shortcutName: name,
            accentColor: shortcut.accentColor)
        Task { await AppAdapterManager.shared.appendAction(action, to: bundleID) }
    }
}

/// Connects an API to one app integration. The key never lands in Context Dock's settings
/// files — `APIConnectionStore` writes it to the Keychain.
struct IntegrationAPIConnectSheet: View {
    let appName: String
    let bundleID: String
    let onDone: () -> Void

    @State private var name = ""
    @State private var baseURL = ""
    @State private var apiKey = ""
    @State private var specText = ""
    @State private var showSpecInput = false

    private var detectedToolCount: Int? {
        let trimmed = specText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return (try? UTCPManualParser.parse(text: trimmed))?.tools.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Connect an API to \(appName)")
                .font(.system(size: 15, weight: .semibold))
            Text("Scoped chat can call this service directly via UTCP. The key is stored in your Keychain.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)

            TextField("Name", text: $name)
            TextField("Base URL", text: $baseURL)
            SecureField("API Key", text: $apiKey)

            DisclosureGroup("UTCP Manual or OpenAPI Spec (Optional)", isExpanded: $showSpecInput) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Paste a UTCP manual or OpenAPI 3.x JSON specification to generate direct, zero-daemon tools.")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    TextEditor(text: $specText)
                        .font(.system(size: 11, design: .monospaced))
                        .frame(height: 90)
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(Color.secondary.opacity(0.3), lineWidth: 1)
                        )
                    if let count = detectedToolCount {
                        Text("✓ \(count) direct tool\(count == 1 ? "" : "s") detected")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.green)
                    } else if !specText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text("Invalid UTCP / OpenAPI specification JSON")
                            .font(.system(size: 10))
                            .foregroundStyle(.red)
                    }
                }
                .padding(.top, 4)
            }

            HStack {
                Spacer()
                Button("Cancel") { onDone() }
                Button("Connect") {
                    let trimmedSpec = specText.trimmingCharacters(in: .whitespacesAndNewlines)
                    _ = APIConnectionStore.shared.connect(
                        name: name.trimmingCharacters(in: .whitespaces),
                        baseURL: baseURL.trimmingCharacters(in: .whitespaces),
                        apiKey: apiKey,
                        bundleId: bundleID,
                        specText: trimmedSpec.isEmpty ? nil : trimmedSpec)
                    onDone()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(
                    name.trimmingCharacters(in: .whitespaces).isEmpty
                        || baseURL.trimmingCharacters(in: .whitespaces).isEmpty
                        || apiKey.isEmpty)
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(20)
        .frame(width: 440)
    }
}
