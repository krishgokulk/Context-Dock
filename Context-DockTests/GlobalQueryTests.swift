import AppKit
import Foundation
import Testing

@testable import Context_Dock

/// Global Context reads the query before it lists (owner 2026-10-17, S1).
@Suite("Global query reading")
struct GlobalQueryTests {
    private func menu(_ title: String, app: String, path: [String] = []) -> AppChatRow {
        var pill = DockPill(id: "\(app)-\(title)", name: title, icon: "app", badge: nil, execute: {})
        pill.rankingKind = "menu"
        pill.sourceAppName = app
        pill.menuPath = path
        return .dock(pill)
    }

    private func history(_ title: String, app: String = "Safari") -> AppChatRow {
        var pill = DockPill(id: "h-\(title)", name: title, icon: "clock", badge: nil, execute: {})
        pill.rankingKind = "recentURL"
        pill.sourceAppName = app
        pill.menuContext = "Today"
        return .dock(pill)
    }

    @Test func glueTimeAndAppWordsAreNotWhatIsAsked() {
        #expect(GlobalQuery.askedWords(in: "today history in safari", appNames: ["Safari"]) == ["history"])
        #expect(GlobalQuery.askedWords(in: "safari", appNames: ["Safari"]).isEmpty)
    }

    @Test func aDestructiveCommandIsNotTheAnswerUnlessItsVerbWasTyped() {
        let rows = [menu("Clear History…", app: "Safari", path: ["History", "Clear History…"]),
                    history("New session - Claude")]
        let refined = GlobalQuery.refine(rows, query: "safari history")
        #expect(refined.first?.title == "New session - Claude")
        let (safe, risky) = GlobalQuery.split(rows, query: "safari history")
        #expect(safe.map(\.title) == ["New session - Claude"])
        #expect(risky.map(\.title) == ["Clear History…"])

        let asked = GlobalQuery.refine(rows, query: "clear safari history")
        #expect(asked.first?.title == "Clear History…")
    }

    @Test func rowsThatAnswerOnlyTheAppsNameAreDropped() {
        var tool = DockPill(id: "js", name: "Copy GitHub Links", icon: "link", badge: "Browser JavaScript", execute: {})
        tool.sourceAppName = "Safari"
        let rows = [.dock(tool), menu("Clear History…", app: "Safari", path: ["History", "Clear History…"])]
        let refined = GlobalQuery.refine(rows, query: "today history in safari")
        #expect(!refined.contains { $0.title == "Copy GitHub Links" })
        #expect(refined.contains { $0.title == "Clear History…" })
    }

    @Test func nothingIsDroppedWhenNothingWouldBeLeft() {
        let rows = [menu("About Tailscale", app: "Tailscale")]
        #expect(GlobalQuery.refine(rows, query: "tailscale zebra").count == 1)
    }

    @Test func aSingleAppNameKeepsEveryRow() {
        let rows = [menu("About Safari", app: "Safari"), history("Page")]
        #expect(GlobalQuery.refine(rows, query: "safari").count == 2)
    }
}

@MainActor
@Suite("Global query: menu and web rows say what they are")
struct GlobalRowKindTests {
    @Test func aMenuRowPreviewsAsItsCommand() {
        var pill = DockPill(id: "m", name: "Clear History…", icon: "clock", badge: nil, execute: {})
        pill.rankingKind = "menu"
        pill.sourceAppName = "Safari"
        pill.sourceBundleId = "com.apple.Safari"
        pill.menuPath = ["History", "Clear History…"]
        let preview = CornerBoardLayout.preview(for: .dock(pill))
        #expect(preview == .command(title: "Clear History…", path: ["History", "Clear History…"],
                                    appName: "Safari", bundleID: "com.apple.Safari"))
    }

    @Test func aHistoryRowPreviewsAsAWebPage() {
        var pill = DockPill(id: "w", name: "New session", icon: "clock", badge: nil, execute: {})
        pill.rankingKind = "recentURL"
        pill.resolvedURL = URL(string: "https://claude.ai/new")
        pill.sourceAppName = "Safari"
        if case .web = CornerBoardLayout.preview(for: .dock(pill)) {} else { Issue.record("not a web page") }
    }
}

/// S2: the row that plainly answers the query leads, under "Top Hit".
@Suite("Global query: Top Hit")
struct GlobalTopHitTests {
    private func menu(_ title: String, app: String) -> AppChatRow {
        var pill = DockPill(id: "\(app)-\(title)", name: title, icon: "app", badge: nil, execute: {})
        pill.rankingKind = "menu"
        pill.sourceAppName = app
        return .dock(pill)
    }

    private func sysCommand(_ title: String) -> AppChatRow {
        var pill = DockPill(id: "cmd-\(title)", name: title, icon: "terminal", badge: nil, execute: {})
        pill.rankingKind = "command"
        pill.resultSection = GlobalResultSection.commands
        return .dock(pill)
    }

    @Test func theNamedAppsCommandWithEveryAskedWordIsTheTopHit() {
        let rows = [menu("Clear History…", app: "Safari"), menu("Show Personal History", app: "Safari"),
                    menu("History", app: "Obsidian")]
        #expect(GlobalQuery.topHit(rows, query: "safari history")?.title == "Show Personal History")
    }

    @Test func aSystemCommandWhoseTitlePrefixMatchesIsTheTopHit() {
        let rows = [menu("Empty Caches for All Profiles", app: "Safari"), sysCommand("Empty Trash")]
        #expect(GlobalQuery.topHit(rows, query: "empty")?.title == "Empty Trash")
    }

    @Test func aQuitIsTheTopHitWhenItWasAskedFor() {
        let rows = [menu("About Tailscale", app: "Tailscale"), menu("Quit Tailscale", app: "Tailscale")]
        #expect(GlobalQuery.topHit(rows, query: "tailscale quit")?.title == "Quit Tailscale")
    }

    @Test func noTopHitWithoutAnAppOrAnAskedWord() {
        let rows = [menu("Show Personal History", app: "Safari")]
        #expect(GlobalQuery.topHit(rows, query: "safari") == nil)
        #expect(GlobalQuery.topHit(rows, query: "history") == nil)
    }

    @Test func anApplicationMatchingQueryIsTheTopHit() {
        var appPill = DockPill(id: "app:Safari", name: "Safari", icon: "safari", badge: nil, execute: {})
        appPill.resultSection = GlobalResultSection.applications
        let rows: [AppChatRow] = [
            .dock(appPill),
            menu("Show Personal History", app: "Safari")
        ]
        #expect(GlobalQuery.topHit(rows, query: "safari")?.title == "Safari")
        #expect(GlobalQuery.topHit(rows, query: "saf")?.title == "Safari")
    }

    @Test func aBrowsersHistoryCommandsAreStable() {
        #expect(BrowserStableMenuCommand.isStable(title: "Show Personal History"))
        #expect(!BrowserStableMenuCommand.isStable(title: "New session - Claude"))
    }

    @Test func exactWindowLayoutBeatsLongerMultiWordExtensionCommand() {
        var windowPill = DockPill(id: "syscmd-windows-minimize", name: "Minimize", icon: "minus.square", badge: "Code", execute: {})
        windowPill.rankingKind = "nativeWindow"
        windowPill.resultSection = GlobalResultSection.windowLayouts
        let longCommand = sysCommand("Minimize Code After Delay")
        let rows: [AppChatRow] = [
            longCommand,
            .dock(windowPill)
        ]
        #expect(GlobalQuery.topHit(rows, query: "minimize")?.title == "Minimize")
        #expect(GlobalQuery.topHit(rows, query: "minimiz")?.title == "Minimize")
    }

    @Test func applicationBeatsFrontmostContextualMenuWithSameName() {
        var menuPill = DockPill(
            id: "global-ctx-menu-messages-view",
            name: "Messages",
            icon: "command",
            badge: "View",
            execute: {}
        )
        menuPill.rankingKind = "menu"
        menuPill.sourceAppName = "Messages"
        menuPill.resultSection = GlobalResultSection.contextualActionsTitle(forApp: "Messages")

        var appPill = DockPill(id: "app:Messages", name: "Messages", icon: "app", badge: "Running", execute: {})
        appPill.rankingKind = "application"
        appPill.resultSection = GlobalResultSection.applications

        let rows: [AppChatRow] = [.dock(menuPill), .dock(appPill)]
        #expect(GlobalQuery.topHit(rows, query: "messages")?.id == "dock:app:Messages")
        #expect(GlobalQuery.topHit(rows, query: "mess")?.id == "dock:app:Messages")
    }

    @Test func globalDoraxPackV3CommandMatchesTopHitByPrefix() {
        var sleepPill = DockPill(id: "dorax-v3-global-sleep-mac", name: "Sleep Mac", icon: "powersleep", badge: "System & Hardware", execute: {})
        sleepPill.rankingKind = "doraxPackV3"
        sleepPill.sourceAppName = "System & Hardware"
        sleepPill.resultSection = "Extensions"

        let menuRow = menu("Preventing Sleep", app: "Activity Monitor")
        let rows: [AppChatRow] = [menuRow, .dock(sleepPill)]
        #expect(GlobalQuery.topHit(rows, query: "sleep")?.id == "dock:dorax-v3-global-sleep-mac")
    }
}

/// S2: a named app's own commands join a list the engine filled with its pages.
@Suite("Global query: the named app's commands")
struct NamedAppCommandTests {
    private func menuDoc(_ title: String, app: String, path: [String]) -> GlobalSearchService.SearchDocument {
        GlobalSearchService.SearchDocument(
            id: "menu:\(app):\(title)", title: title, subtitle: app, bundleId: "b.\(app)",
            filePath: nil, normalizedTitle: title.lowercased(), titleWords: [title.lowercased()],
            acronym: "x", aliases: [], aliasWords: [], sourceKind: .runningMenu,
            rankingBoost: 0, icon: nil, usageTrackingKey: title,
            action: .cachedMenu(bundleId: "b.\(app)", appName: app, path: path,
                                shortcutChar: "y", shortcutModifiers: 0))
    }

    @Test func theNamedAppsCommandsForTheAskedWordJoin() {
        let docs = [menuDoc("Show Personal History", app: "Safari", path: ["History", "Show Personal History"]),
                    menuDoc("History", app: "Obsidian", path: ["View", "History"]),
                    menuDoc("New Tab", app: "Safari", path: ["File", "New Tab"])]
        let added = GlobalQuery.namedAppCommands(docs, query: "safari history", besides: [])
        #expect(added.map(\.title) == ["Show Personal History"])
    }

    @Test func aCommandAlreadyListedIsNotAddedTwice() {
        let doc = menuDoc("Show Personal History", app: "Safari", path: ["History", "Show Personal History"])
        #expect(GlobalQuery.namedAppCommands([doc], query: "safari history", besides: [.global(doc)]).isEmpty)
    }
}

/// In an app's own list a destructive row moves down, nothing is dropped (owner 2026-10-17).
@Suite("App scope: destructive rows last")
struct AppScopeDestructiveTests {
    private func menu(_ title: String) -> AppChatRow {
        var pill = DockPill(id: title, name: title, icon: "app", badge: nil, execute: {})
        pill.rankingKind = "menu"
        pill.sourceAppName = "Safari"
        return .dock(pill)
    }

    @Test func clearHistoryFollowsShowHistoryAndFuzzyRowsStay() {
        let rows = [menu("Clear History…"), menu("Show Personal History"), menu("New Session")]
        let (safe, risky) = GlobalQuery.split(rows, query: "history", dropsUnanswered: false)
        #expect(safe.map(\.title) == ["Show Personal History", "New Session"])
        #expect(risky.map(\.title) == ["Clear History…"])
    }

    private let tabs = [
        SafariTab(title: "Home · fmhy/FMHY Wiki", url: "https://github.com/fmhy/FMHY/wiki", windowIndex: 1, tabIndex: 1),
        SafariTab(title: "Wikipedia", url: "https://www.wikipedia.org/", windowIndex: 1, tabIndex: 2),
        SafariTab(title: "Wikipedia", url: "https://www.wikipedia.org", windowIndex: 2, tabIndex: 1),
        SafariTab(title: "ATTIK for Mac", url: "https://attikapp.com/", windowIndex: 1, tabIndex: 3),
    ]

    /// Safari's open tabs that answer the words lead, one row per page (owner 2026-10-18).
    @Test func openTabsAreFilteredByTheWords() {
        #expect(GlobalQuery.openTabRows(tabs, query: "wiki").map(\.title) == ["Home · fmhy/FMHY Wiki", "Wikipedia"])
        #expect(GlobalQuery.openTabRows(tabs, query: "safari tabs").count == 3)
        #expect(GlobalQuery.openTabRows(tabs, query: "safari").isEmpty)
        #expect(GlobalResultSection.title(for: GlobalQuery.openTabRows(tabs, query: "attik")[0]) == GlobalResultSection.openTabs)
    }

    @Test func anOpenTabReplacesTheSamePageFromHistory() {
        let open = GlobalQuery.openTabRows(tabs, query: "wikipedia")
        let fromHistory = AppChatRow.global(GlobalSearchService.SearchDocument(
            browserURL: BrowserURLLibraryEntry(
                title: "Wikipedia", url: URL(string: "https://www.wikipedia.org/")!, visitDate: nil,
                kind: .history, browserName: "Safari", browserBundleId: "com.apple.Safari"),
            icon: nil))
        let other = AppChatRow.dock(DockPill(id: "o", name: "Other", icon: "clock", badge: nil, execute: {}))
        let rows = GlobalQuery.leadingOpenTabs(open, [fromHistory, other])
        #expect(rows.map(\.title) == ["Wikipedia", "Other"])
        #expect(rows.first?.id == open.first?.id)
    }

    @Test func dualAIFallbacksIncludeAskDoraAskAppPetAndSearchGoogle() {
        let rows = GlobalFallbacks.rows(
            for: "summarize",
            frontmostAppName: "Safari",
            ask: { _ in },
            askPet: { _ in }
        )
        let nonDefineRows = rows.filter { $0.rankingKind != GlobalFallbacks.defineKind }
        #expect(nonDefineRows.map(\.name) == [
            "Ask Dora: summarize",
            "Ask Safari Pet: summarize",
            "Search Google for “summarize”",
            "Search Files for “summarize” in Finder",
        ])
        #expect(nonDefineRows.map(\.keyboardShortcutLabel) == ["↵", "⌥↵", "⌘↵", nil])
        for defineRow in rows where defineRow.rankingKind == GlobalFallbacks.defineKind {
            #expect(defineRow.keyboardShortcutLabel == nil)
            #expect(defineRow.name.hasPrefix("Define “summarize”"))
        }
    }

    @Test func dualAIFallbacksOmitAppPetWhenNoFrontmostApp() {
        let rows = GlobalFallbacks.rows(
            for: "summarize",
            frontmostAppName: nil,
            ask: { _ in },
            askPet: { _ in }
        )
        let nonDefineRows = rows.filter { $0.rankingKind != GlobalFallbacks.defineKind }
        #expect(nonDefineRows.map(\.name) == [
            "Ask Dora: summarize",
            "Search Google for “summarize”",
            "Search Files for “summarize” in Finder",
        ])
    }

    @Test func runningAppFallbacksIncludeFrontmostPetAndRunningAppChatsWithIcons() {
        let safariIcon = NSImage(size: NSSize(width: 16, height: 16))
        let notesIcon = NSImage(size: NSSize(width: 16, height: 16))
        let rows = GlobalFallbacks.rows(
            for: "draft",
            appTargets: [
                GlobalFallbackAppTarget(bundleID: "com.apple.Safari", name: "Safari", icon: safariIcon, isFrontmost: true),
                GlobalFallbackAppTarget(bundleID: "com.apple.Notes", name: "Notes", icon: notesIcon, isFrontmost: false),
            ],
            ask: { _ in },
            askApp: { _, _ in }
        )
        let nonDefineRows = rows.filter { $0.rankingKind != GlobalFallbacks.defineKind }
        #expect(nonDefineRows.map(\.name) == [
            "Ask Dora: draft",
            "Ask Safari Pet: draft",
            "Ask Notes Chat: draft",
            "Search Google for “draft”",
            "Search Files for “draft” in Finder",
        ])
        #expect(rows[1].menuItemImage === safariIcon)
        #expect(rows[2].menuItemImage === notesIcon)
        #expect(rows[1].keyboardShortcutLabel == "⌥↵")
        #expect(rows[2].keyboardShortcutLabel == nil)
    }
}
