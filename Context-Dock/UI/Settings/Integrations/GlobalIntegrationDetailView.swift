import Combine
import SwiftUI

/// Capabilities that belong to no single app.
///
/// Global uses the same section grammar as an app integration, but its contents are only
/// what the user deliberately granted: commands they wrote, selection actions they created,
/// and CLI tools they pinned. Nothing discovered on PATH appears here on its own.
struct GlobalIntegrationDetailView: View {
    let summary: GlobalIntegrationSummary
    @Binding var selectedTab: IntegrationDetailTab

    @ObservedObject private var commandsRegistry = SystemCommandsRegistryObserver.shared
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var pkgMgr = TerminalPackageManager.shared
    @ObservedObject private var solvedSkillStore = SolvedSkillStore.shared
    @ObservedObject private var v3Registry = DoraxPackV3Registry.shared
    @State private var expandedPackIDs: Set<String> = []
    @State private var packActionError: String? = nil

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            Picker("Section", selection: $selectedTab) {
                // Every tab but Agent: a global capability belongs to no app, so it has no
                // AGENT.md to write.
                ForEach(IntegrationDetailTab.allCases.filter { $0 != .agent && $0 != .connections }) { tab in
                    Text(tab.title).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .accessibilityLabel("Global section")

            Divider()
            tabContent
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.indigo.gradient)
                    .frame(width: 38, height: 38)
                Image(systemName: "globe")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("Global")
                    .font(.system(size: 18, weight: .semibold))
                Text("Available everywhere, regardless of which app is in front.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    @ViewBuilder
    private var tabContent: some View {
        switch selectedTab {
        case .overview:
            overview
        case .actions:
            actions
        case .resources:
            resources
        case .access:
            access
        // A global capability has no app to write a profile for; the tab is hidden for it
        // rather than shown empty, and this case exists so the compiler keeps that true.
        case .agent, .connections:
            EmptyView()
        }
    }

    // MARK: - Overview

    private var overview: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Only capabilities you granted globally appear here.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)

                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 170), spacing: 8)],
                    alignment: .leading,
                    spacing: 8
                ) {
                    countTile("Commands", summary.commands.count, "globe")
                    countTile("Packs (.doraxpack v3)", v3Registry.packs.count, "puzzlepiece.extension")
                    countTile("Selection actions", summary.selectionExtensions.count, "selection.pin.in.out")
                    countTile("Legacy selection rules", summary.selectionRules.count, "scope")
                    countTile("CLI tools", summary.cliTools.count, "terminal")
                }
            }
            .frame(maxWidth: 760, alignment: .leading)
            .padding(20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func countTile(_ title: String, _ value: Int, _ icon: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 11))
                .foregroundStyle(value == 0 ? .tertiary : .secondary)
                .frame(width: 16)
            Text(title)
                .font(.system(size: 12))
            Spacer(minLength: 6)
            Text("\(value)")
                .font(.system(size: 12, weight: .medium))
                .monospacedDigit()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color(NSColor.controlBackgroundColor)))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
        .accessibilityValue("\(value)")
    }

    // MARK: - Actions

    private var actions: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                IntegrationResourceSection(
                    title: "Commands",
                    icon: "globe",
                    count: summary.commands.count,
                    emptyMessage: "No global commands yet.",
                    items: summary.commands
                ) { command in
                    row(
                        title: command.name,
                        subtitle: command.description.isEmpty
                            ? command.scriptType
                            : command.description,
                        icon: command.icon,
                        tint: .indigo,
                        isOn: Binding(
                            get: { command.isEnabled },
                            set: { newValue in
                                var updated = command
                                updated.isEnabled = newValue
                                SystemCommandsRegistry.shared.update(updated)
                                commandsRegistry.reload()
                            }),
                        trailing: {
                            AnyView(Button(role: .destructive) {
                                SystemCommandsRegistry.shared.remove(command)
                                commandsRegistry.reload()
                            } label: { Image(systemName: "trash") }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Remove \(command.name)"))
                        })
                }

                IntegrationResourceSection(
                    title: "Extensions & Packs (.doraxpack v3)",
                    icon: "puzzlepiece.extension",
                    count: v3Registry.packs.count,
                    emptyMessage: "No .doraxpack v3 extensions installed.",
                    items: v3Registry.packs.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
                ) { pack in
                    let editor = DoraxPackV3EditorService.shared
                    let cmds = pack.metadata.commands ?? []
                    let isOverride = editor.isUserOverride(packID: pack.id)
                    let isShipped = editor.hasShippedDefault(packID: pack.id)
                    let isExpanded = expandedPackIDs.contains(pack.id)
                    row(
                        title: pack.name,
                        subtitle: "\(cmds.count) command\(cmds.count == 1 ? "" : "s") · \(pack.metadata.bundleId ?? "Global")\(isOverride ? " · Modified" : "")",
                        detail: cmds.isEmpty ? nil : AnyView(packCommandsDetail(pack: pack, cmds: cmds, isExpanded: isExpanded)),
                        icon: pack.metadata.icon,
                        tint: .purple,
                        isOn: cmds.isEmpty ? nil : Binding(
                            get: { cmds.allSatisfy { v3Registry.commandConfig(packID: pack.id, commandID: $0.id).isEnabled } },
                            set: { newValue in
                                for cmd in cmds {
                                    v3Registry.updateCommandConfig(packID: pack.id, commandID: cmd.id) { $0.isEnabled = newValue }
                                }
                            }),
                        trailing: {
                            AnyView(HStack(spacing: 8) {
                                if !cmds.isEmpty {
                                    Button(isExpanded ? "Hide" : "Commands") {
                                        if isExpanded { expandedPackIDs.remove(pack.id) }
                                        else { expandedPackIDs.insert(pack.id) }
                                    }
                                    .controlSize(.mini)
                                }
                                if isOverride && isShipped {
                                    Button("Reset") {
                                        _ = try? editor.resetToDefault(packID: pack.id)
                                    }
                                    .controlSize(.mini)
                                }
                                if !isShipped {
                                    Button(role: .destructive) {
                                        do {
                                            try editor.uninstallUserPack(packID: pack.id)
                                            packActionError = nil
                                        } catch {
                                            packActionError = error.localizedDescription
                                        }
                                    } label: { Image(systemName: "trash") }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("Uninstall \(pack.name)")
                                }
                            })
                        })
                }

                if let packActionError {
                    Text(packActionError)
                        .font(.system(size: 11))
                        .foregroundStyle(.red)
                        .padding(.bottom, 6)
                }

                IntegrationResourceSection(
                    title: "Selection Actions",
                    icon: "selection.pin.in.out",
                    count: summary.selectionExtensions.count,
                    emptyMessage: "No selection actions yet.",
                    items: summary.selectionExtensions
                ) { item in
                    row(
                        title: item.name,
                        subtitle: item.description.isEmpty
                            ? "Selection Scope extension"
                            : item.description,
                        icon: item.icon,
                        tint: .teal,
                        isOn: nil,
                        trailing: { AnyView(EmptyView()) })
                }

                // Kept as its own group: legacy rules are a different model with different
                // execution semantics, and merging them would blur which engine runs what.
                IntegrationResourceSection(
                    title: "Legacy Selection Rules",
                    icon: "scope",
                    count: summary.selectionRules.count,
                    emptyMessage: "No legacy selection rules.",
                    items: summary.selectionRules
                ) { rule in
                    row(
                        title: rule.name,
                        subtitle: "\(rule.conditions.count) condition\(rule.conditions.count == 1 ? "" : "s") · \(rule.pills.count) pill\(rule.pills.count == 1 ? "" : "s")",
                        icon: rule.pills.first?.icon ?? "scope",
                        tint: .red,
                        isOn: Binding(
                            get: { rule.isEnabled },
                            set: { newValue in
                                guard let index = settings.axTriggerRules
                                    .firstIndex(where: { $0.id == rule.id }) else { return }
                                settings.axTriggerRules[index].isEnabled = newValue
                            }),
                        trailing: { AnyView(EmptyView()) })
                }
            }
            .frame(maxWidth: 760, alignment: .leading)
            .padding(20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: - Resources

    private var resources: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                IntegrationResourceSection(
                    title: "CLI Tools",
                    icon: "terminal",
                    count: summary.cliTools.count,
                    emptyMessage: "No CLI tools pinned for global use.",
                    items: summary.cliTools
                ) { package in
                    row(
                        title: package.name,
                        subtitle: globalCLISubtitle(package),
                        detail: AnyView(learnedCLIDetail(package)),
                        icon: "terminal",
                        tint: package.isInstalled ? .blue : .orange,
                        isOn: nil,
                        trailing: {
                            AnyView(Group {
                                // Only a pin can be undone here. Global scope earned through
                                // an adapter link is unpinned where that link lives.
                                if settings.isCLIToolPinned(package.command) {
                                    Button("Unpin") {
                                        settings.unpinCLITool(package.command)
                                    }
                                    .controlSize(.small)
                                    .accessibilityLabel("Unpin \(package.name)")
                                }
                            })
                        })
                }

                mcpNote
                globalMadeByDoraXSection
            }
            .frame(maxWidth: 760, alignment: .leading)
            .padding(20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private var globalMadeByDoraXSection: some View {
        // Global learned skills are those with no bundle id (cross-app) plus selection-scoped
        // skills (H3 #410), which also apply across apps whenever the selection type matches.
        let learnedSkills = solvedSkillStore.skills.filter {
            $0.bundleId.isEmpty || $0.selectionType != nil
        }
        if !learnedSkills.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Made by DoraX · \(learnedSkills.count)")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Read skills DoraX learned from your cross-app usage.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                VStack(spacing: 0) {
                    ForEach(Array(learnedSkills.enumerated()), id: \.element.id) { index, skill in
                        if index > 0 { Divider() }
                        HStack(spacing: 10) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 12))
                                .foregroundStyle(.teal)
                                .frame(width: 22)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(skill.queryTemplate)
                                    .font(.system(size: 12, weight: .medium))
                                    .lineLimit(1)
                                HStack(spacing: 6) {
                                    Text("\(skill.runCount) run\(skill.runCount == 1 ? "" : "s")")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.secondary)
                                    if skill.runCount > 0 {
                                        Text("·")
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(.secondary)
                                        let rate = Int(Double(skill.successCount) / Double(skill.runCount) * 100)
                                        Text("\(rate)% success")
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }

                            Spacer(minLength: 8)

                            Button(role: .destructive) {
                                solvedSkillStore.delete(skill.id)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.plain)
                            .help("Delete this learned skill")
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                    }
                }
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color(NSColor.controlBackgroundColor)))
            }
        }
    }

    private func globalCLISubtitle(_ package: TerminalPackage) -> String {
        let state = package.isInstalled ? "installed" : "not installed"
        let reason = settings.isCLIToolPinned(package.command) ? "pinned" : "linked by an app"
        return "\(package.command) · \(state) · \(reason)"
    }

    /// What the owner reviews after a CLI is learned (§6.1): "Learned 14 commands: 6 read,
    /// 8 write, 1 sends mail. Enable reads? Writes ask each time." — and the button that
    /// produces it.
    ///
    /// The review belongs HERE, next to the pinned tool, because this is where the owner
    /// added it. It used to live only in the legacy automation screen, which the app no
    /// longer renders — so the one place that names what a learned CLI can do was a place
    /// the owner could not reach.
    /// The learned review and scan control — the shared row (see `LearnedCLIDetailRow`).
    private func learnedCLIDetail(_ package: TerminalPackage) -> some View {
        LearnedCLIDetailRow(package: package)
    }

    private var mcpNote: some View {
        IntegrationResourceSection(
            title: "MCP Servers",
            icon: "server.rack",
            count: summary.mcpServers.count,
            emptyMessage: "MCP servers are linked to an app, not to Global. Add one from an app's Resources.",
            items: summary.mcpServers
        ) { server in
            row(
                title: server.name,
                subtitle: "\(server.transportKind == .stdio ? "stdio" : "HTTP+SSE") · \(server.endpointDisplay)",
                icon: "server.rack",
                tint: .orange,
                isOn: nil,
                trailing: { AnyView(EmptyView()) })
        }
    }

    // MARK: - Access

    private var access: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Global capabilities run with the permissions you granted Context Dock itself.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Label(
                    "Commands and selection actions run shell, AppleScript, or JavaScript you wrote.",
                    systemImage: "terminal")
                    .font(.system(size: 12))
                Label(
                    "Pinned CLI tools can be called in any scope, including chat.",
                    systemImage: "terminal.fill")
                    .font(.system(size: 12))

                Button("Open Permissions…") {
                    NotificationCenter.default.post(
                        name: .openSettingsPage,
                        object: nil,
                        userInfo: ["page": SettingsPage.permissions.rawValue])
                }
                .padding(.top, 4)
            }
            .frame(maxWidth: 760, alignment: .leading)
            .padding(20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: - v3 Pack Command List

    @ViewBuilder
    private func packCommandsDetail(pack: DoraxPackV2, cmds: [DoraxPackCommand], isExpanded: Bool) -> some View {
        if isExpanded {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(cmds) { cmd in
                    let cfg = v3Registry.commandConfig(packID: pack.id, commandID: cmd.id)
                    HStack(spacing: 6) {
                        Image(systemName: cmd.icon)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .frame(width: 14)
                        Text(cmd.title)
                            .font(.system(size: 11))
                            .lineLimit(1)
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { cfg.isEnabled },
                            set: { v in v3Registry.updateCommandConfig(packID: pack.id, commandID: cmd.id) { $0.isEnabled = v } }
                        ))
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .labelsHidden()
                        if cmds.count > 1 {
                            Button(role: .destructive) {
                                do {
                                    _ = try DoraxPackV3EditorService.shared.removeCommand(commandID: cmd.id, from: pack)
                                    packActionError = nil
                                } catch {
                                    packActionError = error.localizedDescription
                                }
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 10.5))
                            }
                            .buttonStyle(.plain)
                            .help("Remove \(cmd.title) from \(pack.name)")
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            .padding(.top, 4)
        }
    }

    // MARK: - Row

    private func row(
        title: String,
        subtitle: String,
        detail: AnyView? = nil,
        icon: String,
        tint: Color,
        isOn: Binding<Bool>?,
        trailing: () -> AnyView
    ) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 12))
                .foregroundStyle(tint)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                Text(subtitle)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let detail {
                    detail
                }
            }

            Spacer(minLength: 8)

            if let isOn {
                Toggle("", isOn: isOn)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .labelsHidden()
                    .accessibilityLabel("\(title) enabled")
            }

            trailing()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }
}

/// `SystemCommandsRegistry` is not observable, so this publishes its changes to SwiftUI
/// without changing how the registry itself stores commands.
final class SystemCommandsRegistryObserver: ObservableObject {
    static let shared = SystemCommandsRegistryObserver()

    @Published private(set) var revision = 0

    private init() {}

    func reload() {
        revision &+= 1
    }
}
