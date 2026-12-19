// AppScopeCard.swift
// Context-Dock
//
// The app's settings card: what DoraX can do in the app in front, what the next question
// will carry from it, and what it is allowed to do there. Opened from the app chip in the
// Corner's field (owner 2026-09-28: layout C, a narrow card anchored to the chip, in the
// glass-menu style of the iOS references).
//
// Nothing here is a second inventory. "Can do" is `ScopeInventory.app`, the list the Dock's
// app panel shows; "Allowed" reads the same stores Settings writes.

import AppKit
import SwiftUI

// MARK: - In the board

enum AppScopeBoardMetrics {
    static let height: CGFloat = 360

    /// A compact card over the right half of the shell — the result sheet's own right half,
    /// where it stands beside the list when there is one (owner 2026-10-08: "expand only on
    /// the right side"). Pure: the corner draws this frame and hit-tests the same number.
    static func size(shell: CGFloat) -> CGSize {
        CGSize(width: CornerBoardLayout.panelWidth(board: shell), height: height)
    }

    /// Where the card's centre sits from the field's leading edge: its trailing edge on the
    /// shell's, over the right half.
    static func anchorOffset(shell: CGFloat) -> CGFloat {
        shell - size(shell: shell).width / 2
    }
}

/// The app's card in the result board over the field, in the board's own glass — where the
/// chip opens it (owner 2026-10-07), rather than as a popover hanging off the chip.
struct AppScopeBoard: View {
    @ObservedObject var model: AppChatPromptModel

    private var size: CGSize {
        AppScopeBoardMetrics.size(shell: AppChatPromptMetrics.boardWidth(for: model))
    }

    private var appIcon: NSImage? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: model.appBundleID)
        else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }

    var body: some View {
        AppScopeCard(
            model: model, appIcon: appIcon, close: { model.isShowingScopeCard = false },
            width: size.width, maxScrollHeight: size.height - 70)
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .modifier(BoardGlass())
            .onHover { _ in model.touch() }
    }
}

// MARK: - Sees now (pure)

/// One line of what the next turn will carry from the app.
struct AppScopeContextLine: Identifiable, Equatable {
    var id: String { symbol + title }
    let symbol: String
    let title: String
    let detail: String
    /// DoraX will not read this (a bank page, a password page): shown, and why.
    var isRefused = false
}

enum AppScopeContext {
    /// What the next question in this app would carry: the open page (or why it will not be
    /// read), the selection, the attached files. Empty means it carries only the question.
    static func lines(
        isBrowser: Bool, page: BrowserPageSnapshot?, selection: AppChatSelectionScope?,
        attachments: [URL]
    ) -> [AppScopeContextLine] {
        var lines: [AppScopeContextLine] = []
        if isBrowser {
            if let page {
                let title = page.title.isEmpty ? (URL(string: page.url)?.host ?? "This page") : page.title
                if let reason = page.refusal?.message {
                    lines.append(AppScopeContextLine(
                        symbol: "lock.fill", title: title, detail: reason, isRefused: true))
                } else {
                    lines.append(AppScopeContextLine(
                        symbol: "doc.richtext", title: title,
                        detail: "This page, when a question is about it"))
                }
            } else {
                lines.append(AppScopeContextLine(
                    symbol: "doc.richtext", title: "No readable page",
                    detail: "Turn on the Context Dock Safari extension to read pages"))
            }
        }
        if let selection {
            let detail: String
            switch selection.kind {
            case .text(let characters): detail = "\(characters) characters of selected text"
            case .files(let count): detail = count == 1 ? "1 selected file" : "\(count) selected files"
            }
            lines.append(AppScopeContextLine(symbol: selection.icon, title: "Selection", detail: detail))
        }
        if !attachments.isEmpty {
            let names = attachments.prefix(2).map(\.lastPathComponent).joined(separator: ", ")
            let more = attachments.count > 2 ? " +\(attachments.count - 2)" : ""
            lines.append(AppScopeContextLine(
                symbol: "paperclip", title: "Attached", detail: names + more))
        }
        return lines
    }
}

// MARK: - Shortcut keys (pure)

/// The keys shown beside each of the card's actions (#134, owner 2026-10-20: "keys inside
/// the card" means the action's existing shortcut, not API keys and not ↑↓/↩/Esc). An
/// action that presses a menu item has that item's own binding, read from the menu cache
/// the field already searches; nothing else has a binding, so nothing else shows one.
enum AppScopeActionKeys {
    nonisolated static func display(
        for action: AdapterAction,
        bundleID: String,
        record: ([String], String) -> AppMenuCapabilityRecord? = {
            AppMenuCapabilityCache.shared.record(path: $0, bundleIdentifier: $1)
        }
    ) -> String? {
        guard action.type == .menubar, !bundleID.isEmpty,
              let path = action.menuPath, !path.isEmpty,
              let item = record(path, bundleID) else { return nil }
        return MenuShortcutFormatter.display(
            char: item.shortcutChar, modifiers: item.shortcutModifiers)
    }
}

// MARK: - The card

struct AppScopeCard: View {
    @ObservedObject var model: AppChatPromptModel
    let appIcon: NSImage?
    let close: () -> Void
    /// The card's width: the board's, now that it opens in the result board.
    var width: CGFloat = 300
    var maxScrollHeight: CGFloat = 420
    /// Another app's card — an app row in Global or a "/" list (owner 2026-10-16) — rather
    /// than the field's own app. What only the field's app has (its actions to run and pin,
    /// what it sees now) is left out; its inventory and permissions are any app's.
    var subject: (bundleID: String, name: String)? = nil

    @State private var expanded: Set<String> = []
    @ObservedObject private var packRegistry = DoraxPackV3Registry.shared
    @ObservedObject private var attention = AttentionLifecycleManager.shared

    private var bundleID: String { subject?.bundleID ?? model.appBundleID }
    private var name: String { subject?.name ?? model.appName }
    private var isOtherApp: Bool { subject != nil && subject?.bundleID != model.appBundleID }

    private var inventory: ScopeInventory {
        ScopeInventory.app(bundleId: bundleID, appName: name)
    }

    var body: some View {
        let inventory = inventory
        VStack(alignment: .leading, spacing: 12) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    canDo(inventory)
                    if !inventory.knowsGroups.isEmpty {
                        AppScopeSection("Knows") {
                            AppScopeInventoryGroups(groups: inventory.knowsGroups, expanded: $expanded)
                        }
                    }
                    if !isOtherApp {
                        AppScopeSection("Sees now") { AppScopeSeesNowList(lines: seesNowLines) }
                    }
                    if let pack = appPack {
                        packSection(pack)
                    }
                    AppScopeSection("Allowed") { AppScopeAllowedList(bundleID: bundleID) }
                }
            }
            .frame(maxHeight: maxScrollHeight)
        }
        .padding(14)
        .frame(width: width)
    }

    private var appPack: DoraxPackV2? {
        let registered = packRegistry.packs.first { pack in
            pack.metadata.effectiveScope.matchesBundleID(bundleID)
        }
        if let registered { return registered }
        return FirstPartyPacks.allPacks().first { pack in
            pack.metadata.effectiveScope.matchesBundleID(bundleID)
        }
    }

    private func packSection(_ pack: DoraxPackV2) -> some View {
        let config = packRegistry.packConfig(for: pack.id)
        let snapshot = attention.snapshot(for: pack.id)
        return AppScopeSection("Pack & Transport") {
            HStack(spacing: 8) {
                Image(systemName: pack.metadata.icon).frame(width: 16)
                VStack(alignment: .leading, spacing: 2) {
                    Text(pack.name).fontWeight(.medium)
                    Text("MCP stdio · CLI fallback · Attention (\(snapshot.status.rawValue))")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("", isOn: Binding(
                    get: { config.hooksEnabled },
                    set: { enabled in
                        var updated = config
                        updated.hooksEnabled = enabled
                        packRegistry.setPackConfig(updated, for: pack.id)
                        attention.setEnabled(enabled, packID: pack.id)
                    }))
                .labelsHidden()
                .accessibilityLabel("Enable \(pack.name)")
            }
            if let observedAt = snapshot.observedAt {
                Text("Updated \(observedAt.formatted(date: .omitted, time: .shortened))")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 11.5))
    }

    private var header: some View {
        HStack(spacing: 8) {
            if let appIcon {
                Image(nsImage: appIcon).resizable().frame(width: 22, height: 22)
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.system(size: 13, weight: .semibold))
                // Whether it is open, as every app panel says (owner 2026-10-16).
                let running = AppResultActions.runningApp(bundleID) != nil
                HStack(spacing: 5) {
                    Circle().fill(running ? Color.green : Color.secondary.opacity(0.5))
                        .frame(width: 6, height: 6)
                    Text(running ? "Running · What DoraX can do here" : "Not running · What DoraX can do here")
                }
                .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: Can do

    private func canDo(_ inventory: ScopeInventory) -> some View {
        AppScopeSection("Can do") {
            let actions = isOtherApp ? [] : model.adapterActions
            if actions.isEmpty && inventory.canDoGroups.isEmpty {
                Text("Nothing for \(name) yet — its menus are searchable from the field.")
                    .font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
            if !actions.isEmpty {
                AppScopeDisclosure(
                    id: "actions", symbol: "bolt.fill", title: "Actions",
                    count: model.adapterActions.count, expanded: $expanded
                ) {
                    ForEach(model.adapterActions) { action in
                        actionRow(action)
                    }
                }
            }
            // Everything else the Dock's panel lists, but actions (drawn above, runnable) —
            // another app's actions are listed with the rest, not run from here.
            AppScopeInventoryGroups(
                groups: inventory.canDoGroups.filter { isOtherApp || $0.title != "Actions" },
                expanded: $expanded)
        }
    }

    private func actionRow(_ action: AdapterAction) -> some View {
        let row = AppChatRow.action(action)
        let pinned = model.isPinnedToApp(row)
        return HStack(spacing: 8) {
            Button {
                close()
                model.runAdapterAction(action)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: action.icon).frame(width: 16)
                        .foregroundStyle(.secondary)
                    Text(action.name).lineLimit(1)
                    Spacer(minLength: 0)
                    if let keys = AppScopeActionKeys.display(for: action, bundleID: bundleID) {
                        Text(keys)
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("Shortcut \(keys)")
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(action.description)
            Button { model.toggleAppPin(row) } label: {
                Image(systemName: pinned ? "pin.fill" : "pin")
                    .foregroundStyle(pinned ? Color.accentColor : .secondary)
            }
            .buttonStyle(.plain)
            .help(pinned ? "Unpin from \(model.appName)" : "Pin to \(model.appName)")
        }
        .font(.system(size: 12))
        .padding(.leading, 24)
        .padding(.vertical, 2)
    }

    // MARK: Sees now

    private var seesNowLines: [AppScopeContextLine] {
        let isBrowser = ScopedAppPromptBuilder.isBrowserBundle(bundleID)
        return AppScopeContext.lines(
            isBrowser: isBrowser,
            page: isBrowser ? BrowserPageReader.current(bundleId: bundleID) : nil,
            selection: model.selection, attachments: model.attachments)
    }
}
