// Context-Dock/UI/Settings/Integrations/AppIntegrationLiveActionsSection.swift
// Context-Dock
//
// Per-app Packs overview and Live App Actions inspector for Settings ▸ Apps & Integrations.
// Surfaces `.doraxpack` v3 packs targeting an app alongside dynamically discovered commands
// (`DoraxDynamicActionStore`: e.g. Rex's `init.lua`, live sessions, and 230+ palette actions),
// letting the user inspect visibility tiers, promote any command to Global, hide noisy items,
// or test-run headless actions directly from Settings.

import SwiftUI

// MARK: - Linked Packs Overview (Per-App)

struct AppIntegrationPacksSection: View {
    let bundleID: String
    let appName: String

    @ObservedObject private var packRegistry = DoraxPackV3Registry.shared
    @ObservedObject private var dynamicStore = DoraxDynamicActionStore.shared

    private var matchingPacks: [DoraxPackV2] {
        guard !bundleID.isEmpty else { return [] }
        return packRegistry.packs.filter {
            $0.metadata.effectiveScope.matchesBundleID(bundleID)
        }
    }

    var body: some View {
        if !matchingPacks.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Installed Packs · \(matchingPacks.count)")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Packages providing commands, live action catalogs, and skills for \(appName).")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                VStack(spacing: 0) {
                    ForEach(Array(matchingPacks.enumerated()), id: \.element.id) { index, pack in
                        if index > 0 { Divider() }
                        packRow(pack)
                    }
                }
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color(NSColor.controlBackgroundColor)))
            }
        }
    }

    private func packRow(_ pack: DoraxPackV2) -> some View {
        let isUserPack = pack.folderURL.path.contains("/Application Support/Context-Dock/plugins/")
        let cmdCount = pack.metadata.commands?.count ?? 0
        let catalogCount = pack.metadata.actionCatalogs?.count ?? 0
        let liveCount = dynamicStore.actions(forPackID: pack.id).count
        let capCount = pack.metadata.capabilities.count
        let surfaces = pack.metadata.effectiveScope.surfaces
            .map { $0 == "appPet" ? "App Pet" : $0.capitalized }
            .joined(separator: " · ")

        var parts: [String] = []
        if liveCount > 0 {
            parts.append("\(liveCount) live action\(liveCount == 1 ? "" : "s")")
        } else if catalogCount > 0 {
            parts.append("\(catalogCount) live catalog")
        }
        if cmdCount > 0 {
            parts.append("\(cmdCount) sheet\(cmdCount == 1 ? "" : "s")")
        }
        if capCount > 0 {
            parts.append("\(capCount) capabilit\(capCount == 1 ? "y" : "ies")")
        }
        if !surfaces.isEmpty {
            parts.append(surfaces)
        }

        return HStack(spacing: 10) {
            Image(systemName: pack.metadata.icon)
                .font(.system(size: 13))
                .foregroundStyle(.indigo)
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(pack.name)
                        .font(.system(size: 12, weight: .medium))
                    Text("v\(pack.metadata.version)")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Text(isUserPack ? "User Pack" : "Built-in Pack")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(isUserPack ? .purple : .indigo)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(
                            (isUserPack ? Color.purple : Color.indigo).opacity(0.14),
                            in: Capsule())
                }
                Text(pack.metadata.description)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                if !parts.isEmpty {
                    Text(parts.joined(separator: " · "))
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            if catalogCount > 0 {
                Button {
                    dynamicStore.refreshIfNeeded(pack: pack, force: true)
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11))
                }
                .buttonStyle(.plain)
                .help("Refresh live action catalog for \(pack.name)")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }
}

// MARK: - Live App Actions Inspector (Per-App)

struct AppIntegrationLiveActionsSection: View {
    let bundleID: String
    let appName: String

    @ObservedObject private var packRegistry = DoraxPackV3Registry.shared
    @ObservedObject private var dynamicStore = DoraxDynamicActionStore.shared

    enum ScopeFilter: String, CaseIterable, Identifiable {
        case all = "All"
        case global = "Global"
        case frontmost = "Frontmost"
        case palette = "Palette"
        case hidden = "Hidden"

        var id: String { rawValue }
    }

    @State private var isExpanded = true
    @State private var scopeFilter: ScopeFilter = .all
    @State private var searchText = ""
    @State private var showAllMatches = false
    @State private var runningActionID: String?

    private struct Entry: Identifiable {
        let pack: DoraxPackV2
        let action: DoraxDynamicAction
        let effectiveVisibility: DoraxDynamicActionVisibility
        let isHidden: Bool
        var id: String { "\(pack.id)::\(action.id)" }
    }

    private var allEntries: [Entry] {
        dynamicStore.actions(forBundleID: bundleID, packs: packRegistry.packs).map { pair in
            Entry(
                pack: pair.pack,
                action: pair.action,
                effectiveVisibility: dynamicStore.effectiveVisibility(for: pair.action, packID: pair.pack.id),
                isHidden: dynamicStore.isHidden(actionID: pair.action.id, packID: pair.pack.id))
        }
    }

    private var catalogSourcesSummary: String {
        let cliNames = packRegistry.packs
            .filter { $0.metadata.effectiveScope.matchesBundleID(bundleID) }
            .flatMap { $0.metadata.cliTools ?? [] }
            .map(\.name)
        let unique = Array(NSOrderedSet(array: cliNames)).compactMap { $0 as? String }
        if unique.isEmpty {
            return "Discovered live from \(appName)'s pack catalog"
        }
        return "Discovered live from \(appName) via `\(unique.joined(separator: ", "))` CLI"
    }

    private func count(for filter: ScopeFilter, in entries: [Entry]) -> Int {
        switch filter {
        case .all:
            return entries.filter { !$0.isHidden }.count
        case .global:
            return entries.filter { !$0.isHidden && $0.effectiveVisibility == .global }.count
        case .frontmost:
            return entries.filter { !$0.isHidden && $0.effectiveVisibility == .contextual }.count
        case .palette:
            return entries.filter { !$0.isHidden && $0.effectiveVisibility == .paletteOnly }.count
        case .hidden:
            return entries.filter(\.isHidden).count
        }
    }

    private func filteredEntries(from entries: [Entry]) -> [Entry] {
        let byScope: [Entry] = entries.filter { entry in
            switch scopeFilter {
            case .all: return !entry.isHidden
            case .global: return !entry.isHidden && entry.effectiveVisibility == .global
            case .frontmost: return !entry.isHidden && entry.effectiveVisibility == .contextual
            case .palette: return !entry.isHidden && entry.effectiveVisibility == .paletteOnly
            case .hidden: return entry.isHidden
            }
        }
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let matched: [Entry]
        if q.isEmpty {
            matched = byScope
        } else {
            let words = q.split(whereSeparator: \.isWhitespace).map(String.init)
            matched = byScope.filter { entry in
                let hay = "\(entry.action.title) \(entry.action.subtitle ?? "") \(entry.action.category ?? "") \(entry.action.keywords.joined(separator: " "))".lowercased()
                return words.allSatisfy { hay.contains($0) }
            }
        }
        return matched.sorted { a, b in
            if a.action.enabled != b.action.enabled { return a.action.enabled }
            let rank: (DoraxDynamicActionVisibility) -> Int = {
                switch $0 {
                case .global: return 0
                case .contextual: return 1
                case .paletteOnly: return 2
                }
            }
            let ra = rank(a.effectiveVisibility)
            let rb = rank(b.effectiveVisibility)
            if ra != rb { return ra < rb }
            return a.action.title.localizedCaseInsensitiveCompare(b.action.title) == .orderedAscending
        }
    }

    var body: some View {
        let entries = allEntries
        if !entries.isEmpty {
            let visibleCount = entries.filter { !$0.isHidden }.count
            let hiddenCount = entries.count - visibleCount
            let filtered = filteredEntries(from: entries)
            let displayLimit = showAllMatches ? filtered.count : min(25, filtered.count)

            DisclosureGroup(
                isExpanded: $isExpanded,
                content: {
                    VStack(alignment: .leading, spacing: 8) {
                        // Filter bar: inline search + scope pills + refresh
                        HStack(spacing: 8) {
                            HStack(spacing: 6) {
                                Image(systemName: "magnifyingglass")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                TextField("Filter \(visibleCount) live actions…", text: $searchText)
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 11.5))
                                if !searchText.isEmpty {
                                    Button {
                                        searchText = ""
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.system(size: 11))
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(Color(NSColor.textBackgroundColor), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(Color.secondary.opacity(0.22), lineWidth: 1))

                            Button {
                                dynamicStore.refreshIfStale(forBundleID: bundleID, force: true)
                            } label: {
                                Label("Refresh", systemImage: "arrow.clockwise")
                                    .font(.system(size: 11))
                            }
                            .controlSize(.small)
                            .help("Re-scan live commands from \(appName)")
                        }

                        // Visibility scope filter capsules
                        HStack(spacing: 6) {
                            ForEach(ScopeFilter.allCases) { filter in
                                if filter == .hidden && hiddenCount == 0 { EmptyView() } else {
                                    let c = count(for: filter, in: entries)
                                    let selected = scopeFilter == filter
                                    Button {
                                        scopeFilter = filter
                                        showAllMatches = false
                                    } label: {
                                        Text("\(filter.rawValue) · \(c)")
                                            .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                                            .foregroundStyle(selected ? Color.white : Color.secondary)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 3)
                                            .background(
                                                selected ? Color.accentColor : Color.secondary.opacity(0.14),
                                                in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            Spacer()
                        }

                        // Action rows card
                        if filtered.isEmpty {
                            Text("No live actions match this filter.")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .padding(12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(Color(NSColor.controlBackgroundColor)))
                        } else {
                            VStack(spacing: 0) {
                                ForEach(Array(filtered.prefix(displayLimit).enumerated()), id: \.element.id) { index, entry in
                                    if index > 0 { Divider() }
                                    actionRow(entry)
                                }

                                if filtered.count > displayLimit {
                                    Divider()
                                    Button {
                                        showAllMatches = true
                                    } label: {
                                        HStack {
                                            Spacer()
                                            Text("Show all \(filtered.count) matching actions")
                                                .font(.system(size: 11, weight: .medium))
                                                .foregroundStyle(Color.accentColor)
                                            Spacer()
                                        }
                                        .padding(.vertical, 8)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Color(NSColor.controlBackgroundColor)))
                        }
                    }
                    .padding(.top, 8)
                },
                label: {
                    HStack(spacing: 6) {
                        Image(systemName: "bolt.horizontal.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.indigo)
                        Text("Live App Actions · \(visibleCount)")
                            .font(.system(size: 12, weight: .semibold))
                        Text(catalogSourcesSummary)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                })
        }
    }

    private func actionRow(_ entry: Entry) -> some View {
        let action = entry.action
        let isWrite = action.safety.lowercased() != "read"
        let scopeMeta = Self.scopeBadge(for: entry.effectiveVisibility, isHidden: entry.isHidden)

        return HStack(spacing: 8) {
            Image(systemName: action.icon ?? "terminal")
                .font(.system(size: 11.5))
                .foregroundStyle(scopeMeta.color)
                .frame(width: 18)

            VStack(alignment: .leading, spacing: 1) {
                Text(action.title)
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)
                Text(action.disabledReason != nil && !action.enabled
                     ? (action.disabledReason ?? "")
                     : (action.subtitle ?? action.category ?? entry.pack.name))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if !action.enabled, let reason = action.disabledReason, !reason.isEmpty {
                Text(reason)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Color.secondary.opacity(0.14), in: Capsule())
            } else if action.hasRequiredArgs {
                Text("Args")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.teal)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Color.teal.opacity(0.14), in: Capsule())
            }

            // Clickable scope control: promote any command to Global, keep Frontmost/Palette, or hide.
            Menu {
                Button {
                    dynamicStore.setVisibilityOverride(.global, for: action.id, packID: entry.pack.id)
                } label: {
                    Label("Global (usable from any app)", systemImage: "globe")
                }
                Button {
                    dynamicStore.setVisibilityOverride(.contextual, for: action.id, packID: entry.pack.id)
                } label: {
                    Label("Frontmost (in \(appName) or `\(entry.pack.id) …`)", systemImage: "macwindow")
                }
                Button {
                    dynamicStore.setVisibilityOverride(.paletteOnly, for: action.id, packID: entry.pack.id)
                } label: {
                    Label("Palette Only (typing in \(appName))", systemImage: "command")
                }
                Divider()
                Button {
                    dynamicStore.setActionHidden(!entry.isHidden, for: action.id, packID: entry.pack.id)
                } label: {
                    Label(entry.isHidden ? "Unhide Action" : "Hide from Launcher", systemImage: entry.isHidden ? "eye" : "eye.slash")
                }
                if dynamicStore.visibilityOverrides[DoraxDynamicActionStore.overrideKey(packID: entry.pack.id, actionID: action.id)] != nil {
                    Button("Reset to Pack Default") {
                        dynamicStore.setVisibilityOverride(nil, for: action.id, packID: entry.pack.id)
                    }
                }
            } label: {
                HStack(spacing: 3) {
                    Text(scopeMeta.label)
                        .font(.system(size: 9.5, weight: .semibold))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 7.5, weight: .bold))
                }
                .foregroundStyle(scopeMeta.color)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(scopeMeta.color.opacity(0.14), in: Capsule())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Choose where “\(action.title)” appears in DoraX")

            Text(isWrite ? "Write" : "Read")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(isWrite ? .orange : .green)
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(
                    (isWrite ? Color.orange : Color.green).opacity(0.14),
                    in: Capsule())

            if action.enabled && !action.hasRequiredArgs && !action.runArgv.isEmpty {
                Button {
                    runFromSettings(entry)
                } label: {
                    if runningActionID == entry.id {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "play.fill")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
                .frame(width: 18)
                .disabled(runningActionID != nil)
                .help("Run “\(action.title)” now")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .opacity((action.enabled && !entry.isHidden) ? 1 : 0.5)
    }

    private func runFromSettings(_ entry: Entry) {
        runningActionID = entry.id
        let bound = DoraxBoundDynamicAction(
            pack: entry.pack,
            action: entry.action,
            sectionTitle: entry.pack.name,
            isContextual: true,
            score: 0)
        Task { @MainActor in
            defer { runningActionID = nil }
            let result = await dynamicStore.execute(bound)
            switch result {
            case .success:
                AppToast.show(
                    "Ran \(entry.action.title)",
                    icon: entry.action.icon ?? "checkmark.circle.fill",
                    tint: .green)
            case .failure(let err):
                AppToast.show(
                    err.message,
                    icon: "exclamationmark.triangle",
                    tint: .orange)
            }
        }
    }

    private static func scopeBadge(
        for visibility: DoraxDynamicActionVisibility,
        isHidden: Bool
    ) -> (label: String, color: Color) {
        if isHidden { return ("Hidden", .secondary) }
        switch visibility {
        case .global: return ("Global", .indigo)
        case .contextual: return ("Frontmost", .blue)
        case .paletteOnly: return ("Palette", .secondary)
        }
    }
}
