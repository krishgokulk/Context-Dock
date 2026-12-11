// Context-Dock
//
// Plugins are Global Context's one extension system (decision 16822896), so they get their own
// page rather than a corner of the AI provider settings. It manages: what is installed (edit,
// open as a window, remove), the shipped examples to try, and what the two systems Plugins
// replaces would become. Looking at a plugin is the Creator's job — it draws every host from
// the same renderer and can run the data script — so nothing is previewed here twice.

import SwiftUI

@MainActor
struct PluginsSettingsPage: View {
    @ObservedObject private var registry = PluginRegistry.shared
    @ObservedObject private var globalExtensions = UserGlobalExtensionStore.shared
    @ObservedObject private var pins = DockPinStore.shared
    @ObservedObject private var adapterManager = AppAdapterManager.shared
    @ObservedObject private var commandsObserver = SystemCommandsRegistryObserver.shared
    @ObservedObject private var skillStore = SkillStore.shared
    @ObservedObject private var mcpManager = MCPServerManager.shared
    @ObservedObject private var v3Registry = DoraxPackV3Registry.shared
    @State private var showsMigrated = false
    @State private var installMessage: String?
    @State private var removeMessage: String?
    @State private var boundBanner: StorePackBindResult?

    /// Everything previewable, in one list: the shipped examples, anything actually installed,
    /// and every Global Command and Global Extension as it would arrive after migration.
    private var migrated: [MigratedPlugin] {
        PluginMigration.migrateAll(
            commands: SystemCommandsRegistry.shared.commands,
            extensions: globalExtensions.extensions)
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        if let banner = boundBanner {
                            bindingConfirmationBanner(banner)
                        }
                        if showsOnboardingCard {
                            onboardingCard(scrollProxy: proxy)
                        }
                        storeCatalogSection
                            .id("storeCatalog")
                        Divider()
                        appAndSystemPacksSection
                        Divider()
                        installed
                        Divider()
                        legacy
                    }
                    .padding(24)
                    .frame(maxWidth: 780, alignment: .leading)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
    }

    // MARK: Onboarding card

    private var hasUserInstalledPack: Bool {
        let firstPartyPath = FirstPartyPacks.resolvePacksDirectory()?.standardizedFileURL.path
        return v3Registry.packs.contains { pack in
            guard let firstPartyPath else { return true }
            return !pack.folderURL.standardizedFileURL.path.hasPrefix(firstPartyPath)
        }
    }

    private var showsOnboardingCard: Bool {
        registry.plugins.isEmpty && mcpManager.servers.isEmpty && !hasUserInstalledPack
    }

    private func onboardingCard(scrollProxy: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Get started with extensions")
                .font(.headline)
            HStack(spacing: 12) {
                onboardingTile(
                    icon: "server.rack",
                    label: "Add an MCP Server",
                    color: .orange
                ) {
                    NotificationCenter.default.post(
                        name: .openSettingsPage,
                        object: nil,
                        userInfo: ["page": SettingsPage.mcpServers.rawValue])
                }
                onboardingTile(
                    icon: "bag.fill",
                    label: "Browse Store Packs",
                    color: .indigo
                ) {
                    withAnimation { scrollProxy.scrollTo("storeCatalog", anchor: .top) }
                }
                onboardingTile(
                    icon: "sparkles",
                    label: "Build with AI",
                    color: .purple
                ) {
                    GeneralChatWindowController.shared.showCreator()
                }
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.secondary.opacity(0.2))
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.secondary.opacity(0.04))
                )
        )
    }

    private func onboardingTile(icon: String, label: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.title3)
                    .foregroundStyle(color)
                    .accessibilityHidden(true)
                Text(label)
                    .font(.footnote.weight(.medium))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
        }
        .buttonStyle(.bordered)
        .controlSize(.regular)
    }

    // MARK: Header

    private var headerBar: some View {
        HStack(spacing: 12) {
            SettingsPageHeader(page: .plugins)
            Spacer(minLength: 0)
            Button {
                GeneralChatWindowController.shared.showCreator()
            } label: {
                Label("+ Create Pack", systemImage: "sparkles")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
            .padding(.trailing, 24)
            .help("Synthesize a pack with AI using local sdef, menu hierarchy, and OpenAPI/UTCP specs")
            .accessibilityLabel("Create Pack")
        }
        .background(Color(NSColor.controlBackgroundColor))
    }

    private func bindingConfirmationBanner(_ result: StorePackBindResult) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(result.isGlobal
                    ? "Installed to Global Context"
                    : "Installed & automatically bound to \(result.appName)")
                    .font(.footnote.weight(.semibold))
                Text("\(result.registeredCapabilityIDs.count) capabilities · \(result.registeredUTCPConnectionIDs.count) UTCP endpoints · \(result.registeredSkillIDs.count) skills")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            Spacer()
            if let bundleID = result.boundBundleID {
                Button("Open in Apps →") {
                    let dest = IntegrationDestination(scope: .apps, bundleID: bundleID, tab: .actions)
                    NotificationCenter.default.post(
                        name: .openSettingsPage,
                        object: nil,
                        userInfo: SettingsRouteResolver.notificationPayload(for: dest))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityLabel("Open \(result.appName) in Apps")
            }
            Button {
                boundBanner = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.semibold))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss installation notification")
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.green.opacity(0.10)))
    }

    // MARK: Store / Community Packs

    private var storeCatalogSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Store Packs", systemImage: "bag.fill")
                    .font(.headline)
                Spacer()
                Text("Automatic app binding on install")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text("Installing an app pack binds its capabilities, UTCP endpoints, and skills directly to the matching app in Extensions › Apps.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 0) {
                ForEach(Array(StorePackCatalog.all.enumerated()), id: \.element.id) { index, pack in
                    if index > 0 { Divider() }
                    storePackRow(pack)
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(NSColor.controlBackgroundColor)))
        }
    }

    private func storePackRow(_ pack: PluginManifest) -> some View {
        let isInstalled: Bool = {
            if registry.plugins.contains(where: { $0.id == pack.id }) { return true }
            if let bundleID = pack.targetApp?.bundleId,
               let adapter = adapterManager.adapters.first(where: { $0.bundleId == bundleID }) {
                let prefix = "pack.\(pack.id)."
                return adapter.actions.contains { $0.id.hasPrefix(prefix) }
            }
            return false
        }()
        let capCount = (pack.capabilities ?? []).count
        let utcpCount = (pack.utcpEndpoints ?? []).count
        let skillCount = (pack.skills ?? []).count
        let scopeBadge = pack.targetApp.map { "App: \($0.name)" } ?? "Global Context"

        return HStack(spacing: 12) {
            Image(systemName: pack.icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 28, height: 28)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(pack.name).font(.body.weight(.semibold))
                    Text(scopeBadge)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(pack.targetApp != nil ? .teal : .indigo)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(
                            (pack.targetApp != nil ? Color.teal : Color.indigo).opacity(0.14),
                            in: Capsule())
                }
                Text(pack.description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("\(capCount) capabilit\(capCount == 1 ? "y" : "ies") · \(utcpCount) UTCP endpoint\(utcpCount == 1 ? "" : "s") · \(skillCount) skill\(skillCount == 1 ? "" : "s")")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .accessibilityElement(children: .combine)

            Spacer(minLength: 8)

            Button("Edit in Creator") {
                GeneralChatWindowController.shared.showCreator(editing: pack)
            }
            .buttonStyle(.borderless)
            .font(.caption)
            .accessibilityLabel("Edit \(pack.name) in Creator")

            if isInstalled, let bundleID = pack.targetApp?.bundleId {
                Button("View in Apps") {
                    let dest = IntegrationDestination(scope: .apps, bundleID: bundleID, tab: .actions)
                    NotificationCenter.default.post(
                        name: .openSettingsPage,
                        object: nil,
                        userInfo: SettingsRouteResolver.notificationPayload(for: dest))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityLabel("View \(pack.name) in Apps")
            } else {
                let actionTitle = isInstalled ? "Reinstall" : "Install"
                Button(actionTitle) {
                    if let result = try? StorePackInstaller.install(pack) {
                        boundBanner = result
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .accessibilityLabel("\(actionTitle) \(pack.name)")
                .accessibilityInputLabels([actionTitle, "\(actionTitle) \(pack.name)"])
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    // MARK: App & System Packs

    private var appAndSystemPacksSection: some View {
        let _ = commandsObserver.revision
        let packs = AppPacks.all(
            adapters: adapterManager.adapters,
            commands: SystemCommandsRegistry.shared.commands,
            resources: AppPackLiveResources.resources(for:))
        return VStack(alignment: .leading, spacing: 10) {
            Label("Installed App & System Packs", systemImage: "shippingbox.fill")
                .font(.headline)
            Text("Toggle an entire app pack or system command group on or off.")
                .font(.caption)
                .foregroundStyle(.secondary)

            if packs.isEmpty {
                Text("No packs configured yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(packs.enumerated()), id: \.element.id) { index, pack in
                        if index > 0 { Divider().padding(.leading, 44) }
                        HStack(spacing: 12) {
                            AppPackIcon(pack: pack, size: 24)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(pack.name).font(.body.weight(.medium))
                                    if pack.sendsDataOut { AppPackSendsDataOutLabel() }
                                }
                                Text(pack.counts.summary)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .accessibilityElement(children: .combine)
                            Spacer()
                            Button("Configure") {
                                AppPackLiveResources.openEditor(for: pack)
                            }
                            .buttonStyle(.borderless)
                            .font(.caption)
                            .accessibilityLabel("Configure \(pack.name)")
                            Toggle("Enable \(pack.name)", isOn: Binding(
                                get: { pack.isEnabled },
                                set: { AppPackLiveResources.setEnabled($0, pack: pack) }))
                                .toggleStyle(.switch)
                                .controlSize(.mini)
                                .labelsHidden()
                                .accessibilityLabel("\(pack.name) enabled")
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                    }
                }
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color(NSColor.controlBackgroundColor)))
            }
        }
    }

    // MARK: Installed

    private var installed: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Installed", systemImage: "shippingbox")
                    .font(.headline)
                Spacer(minLength: 0)
                Button {
                    GeneralChatWindowController.shared.showCreator()
                } label: {
                    Label("Create…", systemImage: "sparkles")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Describe a plugin and draft it with AI")
            }

            if registry.plugins.isEmpty {
                Text("No custom plugins installed yet. Click + Create Pack to build one with AI.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(registry.plugins) { plugin in
                    row(
                        icon: plugin.manifest.icon, name: plugin.manifest.name,
                        detail: plugin.manifest.description,
                        badge: plugin.hasErrors ? "Has errors" : nil,
                        enabled: plugin.isEnabled
                    ) {
                        // Where a plugin appears: the strip, when pinned; search always.
                        if isPinned(plugin.id) {
                            Image(systemName: "pin.fill")
                                .font(.caption2).foregroundStyle(.secondary)
                                .help("In the corner dock")
                                .accessibilityLabel("Pinned to corner dock")
                        }
                        if editedShipped.contains(plugin.id) {
                            // Edited built-ins are never overwritten by a new build, so this
                            // is the only way the newer shipped version ever arrives — by
                            // being asked for.
                            Image(systemName: "pencil.circle")
                                .font(.caption2).foregroundStyle(.orange)
                                .help("You edited this built-in — a newer version ships with "
                                    + "the app. Reset from the ••• menu to take it.")
                                .accessibilityLabel("Edited built-in plugin, reset available in actions menu")
                        }
                        Toggle("Enable \(plugin.manifest.name)", isOn: Binding(
                            get: { plugin.isEnabled },
                            set: { registry.setEnabled($0, pluginID: plugin.id) }))
                            .toggleStyle(.switch).controlSize(.mini).labelsHidden()
                            .accessibilityLabel("\(plugin.manifest.name) enabled")
                        Menu {
                            Button("Edit in Creator") {
                                GeneralChatWindowController.shared.showCreator(editing: plugin.manifest)
                            }
                            if !plugin.manifest.declaredPresentations.isEmpty {
                                Button("Open as Window") {
                                    PluginWindowManager.shared.open(plugin.manifest)
                                }
                            }
                            if isPinned(plugin.id) {
                                Button("Unpin from Dock") { setPinned(plugin, false) }
                            } else {
                                Button("Pin to Dock") { setPinned(plugin, true) }
                            }
                            if editedShipped.contains(plugin.id) {
                                Divider()
                                Button("Reset to the built-in version") { reset(plugin) }
                            }
                            Divider()
                            Button("Remove…", role: .destructive) { remove(plugin) }
                        } label: {
                            Image(systemName: "ellipsis.circle").foregroundStyle(.secondary)
                        }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .accessibilityLabel("Actions for \(plugin.manifest.name)")
                    }
                }
            }

            if let removeMessage {
                Text(removeMessage).font(.caption).foregroundStyle(.secondary)
            }

            ForEach(registry.rootErrors, id: \.self) { error in
                Text(error).font(.caption2).foregroundStyle(.orange)
            }
        }
    }

    // MARK: What migration would produce

    private var legacy: some View {
        let items = migrated
        let broken = items.filter { !PluginSchema.validate($0.manifest)
            .filter { $0.severity == .error }.isEmpty }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Your existing extensions", systemImage: "arrow.triangle.2.circlepath")
                    .font(.headline)
                Spacer()
                Text("\(items.count)").font(.caption).foregroundStyle(.secondary)
                Button("Install all that convert") { installAll(items) }
                    .buttonStyle(.borderless).font(.caption)
                    .disabled(items.isEmpty)
                Button(showsMigrated ? "Hide" : "Show") {
                    withAnimation(.smooth(duration: 0.2)) { showsMigrated.toggle() }
                }
                .buttonStyle(.borderless).font(.caption)
                .accessibilityLabel(showsMigrated ? "Hide converted extensions" : "Show converted extensions")
                .accessibilityValue(showsMigrated ? "Expanded" : "Collapsed")
            }

            Text("Every Global Command and Global Extension, converted to a plugin manifest. "
                + "Nothing is replaced yet — this is what the cut-over would produce; open "
                + "one in the Creator to see what it would draw."
                + (broken.isEmpty
                    ? ""
                    : " \(broken.count) do not convert cleanly and are marked."))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let installMessage {
                Text(installMessage).font(.caption).foregroundStyle(.secondary)
            }

            if showsMigrated {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(items) { item in
                        let errors = PluginSchema.validate(item.manifest)
                            .filter { $0.severity == .error }
                        row(
                            icon: item.manifest.icon, name: item.manifest.name,
                            detail: item.source.rawValue,
                            badge: errors.isEmpty ? nil : errors[0].message,
                            enabled: item.isEnabled
                        ) {
                            Button("Open in Creator") {
                                GeneralChatWindowController.shared.showCreator(editing: item.manifest)
                            }
                            .buttonStyle(.borderless).font(.caption)
                        }
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private func isPinned(_ pluginID: String) -> Bool {
        pins.pins.contains { $0.kind.pluginID == pluginID }
    }

    private func setPinned(_ plugin: InstalledPlugin, _ pinned: Bool) {
        if pinned {
            _ = pins.pin(
                .globalCommand(id: "plugin:\(plugin.id)"), title: plugin.manifest.name,
                documentID: "plugin:\(plugin.id)")
        } else {
            for pin in pins.pins where pin.kind.pluginID == plugin.id { pins.unpin(pin.id) }
        }
    }

    /// Built-in plugins the person has edited. Seeding leaves these alone, so the badge and
    /// the reset are how a newer shipped version ever reaches them.
    private var editedShipped: [String] {
        PluginShipped.editedShippedPlugins(installedIn: PluginInstaller.userRoot)
    }

    private func reset(_ plugin: InstalledPlugin) {
        do {
            try PluginEssentials.reset(pluginID: plugin.id, in: PluginInstaller.userRoot)
            registry.reload()
            removeMessage = "\(plugin.manifest.name) is back to the version that ships with the app."
        } catch {
            removeMessage = "Could not reset \(plugin.manifest.name): \(error)"
        }
    }

    private func remove(_ plugin: InstalledPlugin) {
        let alert = NSAlert()
        alert.messageText = "Remove \"\(plugin.manifest.name)\"?"
        alert.informativeText = "Its folder is deleted and it leaves the dock and search. "
            + "What it remembered is kept for a reinstall."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            try registry.uninstall(pluginID: plugin.id)
            removeMessage = "Removed \(plugin.manifest.name)."
        } catch {
            removeMessage = "Could not remove: \(error.localizedDescription)"
        }
    }

    /// Writes every cleanly-converting item into the user's plugin folder, where the registry
    /// reads it. This is the cut-over made real for the ones that are ready, and it refuses
    /// the rest by name rather than installing something that cannot work.
    private func installAll(_ items: [MigratedPlugin]) {
        // Each installed plugin remembers the legacy item it stands in for, so the launcher
        // can hide that original for exactly as long as the plugin is installed.
        let clean = items.compactMap { item -> PluginManifest? in
            var manifest = item.manifest
            guard PluginSchema.validate(manifest).filter({ $0.severity == .error }).isEmpty
            else { return nil }
            manifest.keywords.append(PluginSupersession.keyword(forLegacyID: item.legacyID))
            return manifest
        }
        guard !clean.isEmpty else {
            installMessage = "None of them convert cleanly yet, so nothing was installed."
            return
        }
        do {
            _ = try PluginInstaller.install(
                clean, into: PluginInstaller.userRoot,
                packID: "migrated", packName: "Migrated from Global Context")
            registry.reload()
            let skipped = items.count - clean.count
            installMessage = "Installed \(clean.count)"
                + (skipped > 0 ? ", skipped \(skipped) that do not convert cleanly." : ".")
        } catch {
            installMessage = "Could not install: \(error)"
        }
    }

    private func row<Trailing: View>(
        icon: String, name: String, detail: String, badge: String?, enabled: Bool?,
        @ViewBuilder trailing: () -> Trailing = { EmptyView() }
    ) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .frame(width: 20)
                .foregroundStyle(badge == nil ? Color.accentColor : Color.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.system(size: 13, weight: .medium))
                Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            if let badge {
                Text(badge).font(.caption2).foregroundStyle(.orange).lineLimit(1)
            }
            if let enabled {
                Text(enabled ? "On" : "Off").font(.caption2).foregroundStyle(.secondary)
            }
            trailing()
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
    }
}
