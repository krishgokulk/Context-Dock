// GlobalContextRow.swift
// Context-Dock
//
// Global Context in the corner: the dock's own index, not a second one.
//
// The first attempt at this scanned running apps' cached menus and ranked them — which is a
// slice of Global Context, and not the layer. The real thing is `GlobalSearchService`:
// running apps, installed apps, pinned and recent items, CLI tools, system commands, browser
// URLs and cached menus, each carrying the action that runs it. `GlobalContextSearchCoordinator`
// is what the dock queries, and it is what the corner queries now — so both surfaces rank the
// same machine the same way.

import AppKit
import Foundation

enum GlobalContextRow {

    /// What the corner offers for a typed query.
    ///
    /// Empty until something is typed, deliberately: Global Context is a search over the
    /// whole machine, and a resting list of "everything" is the one thing it cannot usefully
    /// show. The dock's own global bar rests empty behind its placeholder for the same
    /// reason.
    static func documents(for query: String, limit: Int)
        -> [GlobalSearchService.SearchDocument]
    {
        let typed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { return [] }
        return Array(
            GlobalContextSearchCoordinator.shared
                .snapshot(query: typed, limit: limit, includeRunningCachedMenus: true)
                .documents
                .prefix(limit))
    }

    /// What the row says under its title — where this result comes from, in the user's words.
    static func subtitle(for doc: GlobalSearchService.SearchDocument) -> String {
        // An app document's own subtitle is its install path — useful for matching and
        // de-duplication, never for showing under the name the user already sees the icon
        // for. "Terminal" does not need "/System/Applications/Utilities/Terminal.app"
        // written underneath it; the row already answers "what is this" with the icon.
        if case .launchPath = doc.action { return "Application" }
        if case .launchBundleId = doc.action { return "Application" }
        // A tool's subtitle is its scope id, "cli://tailscale" — an internal name, never the
        // user's words (owner 2026-10-17). Where it lives says more, when it is known.
        if case .cliScope = doc.action {
            return doc.filePath.map { ($0 as NSString).abbreviatingWithTildeInPath } ?? "Command-line tool"
        }
        if case .systemCommandScope = doc.action { return "System command" }
        if doc.subtitle.hasPrefix("syscmd://") { return "System command" }
        if doc.subtitle.hasPrefix("cli://") { return "Command-line tool" }
        if !doc.subtitle.isEmpty { return doc.subtitle }
        switch doc.action {
        case .activatePID: return "Running app"
        case .launchPath, .launchBundleId: return "Application"
        case .cliScope: return "Command-line tool"
        case .systemCommandScope: return "System command"
        case .cachedMenu(_, let appName, let path, _, _):
            return ([appName] + path.dropLast()).joined(separator: " › ")
        case .adapterAction(_, let appName, _): return "\(appName) · App action"
        case .userExtension: return "Global Extension"
        case .plugin: return "Plugin"
        case .browserURL(_, let browserName, _, _, let domain):
            return domain.isEmpty ? browserName : "\(domain) · \(browserName)"
        }
    }

    /// The symbol shown when a document has no icon of its own.
    static func symbol(for doc: GlobalSearchService.SearchDocument) -> String {
        switch doc.action {
        case .activatePID, .launchPath, .launchBundleId: return "app"
        case .cliScope: return "terminal"
        case .systemCommandScope: return "slider.horizontal.3"
        case .cachedMenu(_, _, let path, _, _):
            return SFSymbolResolver.menuSymbol(
                title: doc.title,
                path: path,
                isAppleMenu: path.first?.lowercased() == "apple"
            )
        case .adapterAction(let bundleId, let appName, let actionId):
            if let icon = MainActor.assumeIsolated({
                AppAdapterManager.shared.adapter(for: bundleId)?
                    .actions.first(where: { $0.id == actionId })?.icon
            }), !icon.isEmpty {
                return SFSymbolResolver.validSymbol(icon, fallback: "bolt.circle")
            }
            return SFSymbolResolver.menuSymbol(
                title: doc.title,
                path: [appName, doc.title],
                isAppleMenu: false
            )
        case .userExtension: return "puzzlepiece.extension"
        case .plugin: return "puzzlepiece.extension.fill"
        case .browserURL: return "safari"
        }
    }

    /// VoiceOver label for a Global Context search document, pairing the title with its
    /// human-readable source without repeating redundant kind words (e.g. `"Application"`).
    static func accessibilityLabel(
        for doc: GlobalSearchService.SearchDocument,
        kind: String? = nil
    ) -> String {
        let sub = subtitle(for: doc)
        let redundantKind = kind?.caseInsensitiveCompare(sub) == .orderedSame
            || sub == "Application"
            || sub == "Running app"
        return CornerAccessibility.rowLabel(
            title: doc.title,
            subtitle: redundantKind ? nil : sub
        )
    }

    /// VoiceOver state value for a Global Context search document, ensuring the green running-app
    /// indicator and menu shortcut are always spoken even when the row is focused.
    static func accessibilityValue(
        for doc: GlobalSearchService.SearchDocument,
        kind: String? = nil,
        isRunningApp: Bool = false,
        shortcut: String? = nil
    ) -> String {
        let resolvedKind: String? = {
            if let kind, !kind.isEmpty { return kind }
            switch doc.action {
            case .activatePID: return "Running app"
            case .launchPath, .launchBundleId: return "Application"
            case .cliScope: return "Command-line tool"
            case .systemCommandScope: return "System command"
            case .cachedMenu: return "Menu"
            case .adapterAction: return "App action"
            case .userExtension: return "Global Extension"
            case .plugin: return "Plugin"
            case .browserURL: return "Web page"
            }
        }()
        return CornerAccessibility.rowValue(
            kind: resolvedKind,
            isRunning: isRunningApp,
            isEnabled: true,
            statusBadge: nil,
            shortcut: shortcut
        )
    }

    /// VoiceOver hint describing whether Return executes directly or Tab/Right Arrow steps in.
    static func accessibilityHint(
        for doc: GlobalSearchService.SearchDocument,
        verb: String = "Open",
        stepsIn: Bool = false
    ) -> String {
        if stepsIn {
            return "Press Return or Tab to step in"
        }
        let cleanVerb = verb.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleanVerb.isEmpty ? "" : "Press Return to \(cleanVerb.lowercased())"
    }

    /// Run what the row stands for.
    ///
    /// Launching, activating and opening are done here because they are unambiguous. A menu
    /// command goes through `MenuExecutionCoordinator` and an adapter action through
    /// `AppAdapterManager`, so their consent and verification still apply — the corner is a
    /// place to choose, never a second way to run.
    ///
    /// A CLI tool and a system command are *scopes* rather than one-shot actions: choosing
    /// one means "now work inside it", which is the dock's job and not something to fake
    /// here. Those hand over to the dock rather than half-running in the corner.
    /// What came of the row, said where the user is. Launches and activations posted nothing
    /// before — only a quit did — so the surface that ran them had no result to show.
    @MainActor
    private static func report(
        _ title: String, icon: String, bundleID: String?, success: Bool = true
    ) {
        DockActionFeedback.showResult(
            title, icon: icon, success: success, bundleID: bundleID)
    }

    @MainActor
    static func run(_ doc: GlobalSearchService.SearchDocument) {
        switch doc.action {
        case .activatePID(let pid, _, let path):
            // Through `AppActivation`, not `activate()`: the bare call is the weak form and
            // is what left an app sitting behind the one the user was looking at.
            if let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated {
                AppActivation.bringForward(app, name: doc.title)
            } else if !doc.bundleId.isEmpty {
                AppActivation.bringForward(bundleID: doc.bundleId, name: doc.title)
            } else if let path {
                NSWorkspace.shared.open(URL(fileURLWithPath: path))
                report("Opened \(doc.title)", icon: "arrow.up.forward.app", bundleID: doc.bundleId)
            }

        case .launchPath(let path):
            NSWorkspace.shared.open(URL(fileURLWithPath: path))
            report("Opened \(doc.title)", icon: "arrow.up.forward.app", bundleID: nil)

        case .launchBundleId(let bundleId, let path):
            if NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) != nil {
                AppActivation.bringForward(bundleID: bundleId, name: doc.title)
            } else {
                NSWorkspace.shared.open(URL(fileURLWithPath: path))
                report("Opened \(doc.title)", icon: "arrow.up.forward.app", bundleID: bundleId)
            }

        case .browserURL(let url, let browserBundleId, _, _, _):
            if browserBundleId == BrowserTabList.safariBundleID,
                SafariTabManager.shared.showOpenTab(for: url) { break }
            if let browser = NSWorkspace.shared.urlForApplication(
                withBundleIdentifier: browserBundleId)
            {
                NSWorkspace.shared.open(
                    [url], withApplicationAt: browser,
                    configuration: NSWorkspace.OpenConfiguration())
            } else {
                NSWorkspace.shared.open(url)
            }

        case .cachedMenu(let bundleId, _, let path, let shortcutChar, let shortcutModifiers):
            let pid = NSWorkspace.shared.runningApplications.first {
                $0.bundleIdentifier == bundleId && !$0.isTerminated
            }?.processIdentifier ?? 0
            MenuExecutionCoordinator.shared.executeDockMenuAction(
                request: MenuExecutionCoordinator.DockMenuActionRequest(
                    sourcePID: pid,
                    launchBundleId: pid == 0 ? bundleId : nil,
                    path: path,
                    shortcutChar: shortcutChar,
                    shortcutModifiers: shortcutModifiers,
                    knownMenuItems: [],
                    isGlobalContextActive: true,
                    hasActiveDockContextSelection: false,
                    keepsDockFloating: true),
                callbacks: MenuExecutionCoordinator.DockMenuActionCallbacks(
                    hideBeforeExecution: {},
                    refreshRunningApps: {},
                    scheduleTerminationRefresh: { _ in },
                    reloadMenu: { _ in },
                    clearLiveDockMenuState: {},
                    refocusDockInput: {}))

        case .adapterAction(let bundleId, _, let actionId):
            guard let action = AppAdapterManager.shared.adapter(for: bundleId)?
                .actions.first(where: { $0.id == actionId })
            else { return }
            if let app = NSWorkspace.shared.runningApplications.first(where: {
                $0.bundleIdentifier == bundleId && !$0.isTerminated
            }) {
                AXContextReader.shared.refreshLightweight(from: app)
            }
            let context = AXContextReader.shared.current
            Task { @MainActor in
                _ = await AppAdapterManager.shared.execute(
                    action, context: context, targetBundleId: bundleId)
            }

        case .userExtension:
            // Handled by the field that ran the row: in the corner the extension opens in
            // the board, not in a window of its own beside it.
            break

        case .plugin(let id):
            guard let manifest = PluginRegistry.shared.plugin(id: id)?.globalSearchManifest else { break }
            switch PluginLaunch.behaviour(for: manifest) {
            case .openPanel:
                // A plugin with a panel IS that panel, so choosing it shows the panel rather
                // than running something. The window host is used here because this path has
                // no board to put it in; the corner opens it inline instead.
                PluginWindowManager.shared.open(manifest)
            case .run(let action):
                // A one-shot — Sleep is the first. Opening an empty window for it would be a
                // worse answer than doing the thing. A person chose this row: that is the
                // consent, so nothing up to `medium` asks again. `high` still does.
                Task { @MainActor in
                    let result = await PluginRuntime.shared.run(
                        PluginActionRequest(name: action), manifest: manifest,
                        inputs: PluginInputs(), origin: .user)
                    let title = manifest.actions[action]?.success?.title
                        ?? manifest.actions[action]?.title ?? manifest.name
                    switch result {
                    case .success:
                        report(title, icon: manifest.icon, bundleID: nil)
                    case .failure(let failure):
                        report(failure.message, icon: "exclamationmark.triangle.fill",
                               bundleID: nil, success: false)
                    }
                }
            case .nothing:
                break
            }

        case .cliScope:
            // Handled by the field that ran the row — stepping into a tool changes that
            // field's scope, and this function does not know which field asked.
            break

        case .systemCommandScope:
            // Handled by the field that ran the row, which opens the command's panel in its
            // own board rather than in a window beside it.
            break
        }
    }
}
