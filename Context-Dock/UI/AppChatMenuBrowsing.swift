// AppChatMenuBrowsing.swift
// Context-Dock
//
// The frontmost app's own commands, filtered as the user types, above the corner's input.
//
// The corner is becoming the surface that owns the frontmost app (decision: "The corner owns
// the frontmost app; the dock keeps global scope"). This is the first half of that: what the
// dock has always shown when you type into an app scope, shown where the app actually is.
//
// The ranking is not reimplemented here. `FrontmostMenuMatcher` is the dock's rule, moved out
// of DockCore so both surfaces call it and neither can drift.

import AppKit
import Combine
import Foundation
import SwiftUI

extension AppChatPromptModel {

    /// How many commands the corner offers. Matches the suggestion list it replaces — the
    /// pill's height is a pure function of this count, so it cannot exceed what is drawn.
    static let menuRowLimit = 5
    /// Multi-section Global Context gets a taller Raycast/Siri-grade viewport (9 slots ≈ 468pt)
    /// so Top Hit + Apps + Files & Folders + Fallbacks are visible at a glance without scrolling.
    static let globalVisibleSlotLimit = 9

    /// How many apps Global Context reads, most recently used first. Every running app's
    /// full menu is thousands of rows and seconds of AX; the ranking only ever shows five.
    static let globalAppLimit = 12
    /// And how much of each app's menu it takes.
    static let globalPerAppLimit = 60

    // MARK: - Reading the app's menus

    /// The app's menus: the warm cache first, then a live read that fills in what the cache
    /// refuses to keep.
    ///
    /// The cache deliberately never persists the Window menu — it is live state (open
    /// documents, tabs, restored windows) and stale rows there are worse than none. So
    /// "Minimize" and "Zoom" exist in no snapshot, and a cache-only list answers "minimize"
    /// with nothing. The dock has always covered this by reading live menus alongside the
    /// cache; this does the same.
    ///
    /// Called when the prompt opens and when the app changes — never per keystroke. The
    /// cached rows land immediately so the list is never empty while the AX read runs.
    func loadMenuItems() {
        updateTabStrip()
        adapterActions = AppAdapterManager.shared.adapter(for: appBundleID)?
            .actions.filter { !$0.name.isEmpty } ?? []

        if AppDelegate.isHostingTests {
            updateMenuMatches()
            return
        }

        refreshTabs()

        guard !appBundleID.isEmpty,
            let app = NSWorkspace.shared.runningApplications.first(where: {
                $0.bundleIdentifier == appBundleID && !$0.isTerminated
            })
        else {
            allMenuItems = []
            menuMatches = []
            return
        }

        allMenuItems = AppMenuCapabilityCache.shared.menuItems(for: app, maxResults: 400)
            .filter { Self.shouldExposeMenuItem($0, bundleID: appBundleID) }
        updateMenuMatches()
        // A browser's pages are read from its history files; fresh ones re-list.
        if BrowserTabList.listsTabs(bundleID: appBundleID) {
            BrowserURLLibraryService.shared.refreshIfNeeded { [weak self] in self?.updateMenuMatches() }
        }

        // Finder not in front (stepped into from Global) or walking a folder keeps the
        // cached menus above and skips the live read. Finder is the app whose menus the AX
        // tree does not hold until they are opened, so the read below came back empty and
        // fell through to a System Events walk of the whole menu bar — an AppleScript run on
        // the main thread. → from Global into Finder froze the field (no caret, the next →
        // ignored) and then crashed in AppleScriptQueue (2026-09-26).
        guard !finderSkipsLiveMenus else { return }

        // The AX read walks the whole menu bar, so it happens after the surface is up
        // rather than in front of it. Live items go first: where both have a row, the live
        // one is the one that is actually clickable, and dedupe keeps the first.
        let pid = app.processIdentifier
        let bundleID = appBundleID
        Task { @MainActor [weak self] in
            // AX only: the cached list already holds what a script read found, and a script
            // read here runs on the main thread (see `liveAXMenuItems`).
            let live = AXMenuReader.shared.liveAXMenuItems(for: pid, maxDepth: 7)
            guard let self, self.appBundleID == bundleID, !live.isEmpty else { return }
            // The live menus are the truth: a saved row the live ones have under the same
            // name is an old place for it ("Clear History…" moved from Safari to History and
            // showed twice, owner 2026-10-17). Saved rows the live read did not reach stay.
            let filteredLive = live.filter { Self.shouldExposeMenuItem($0, bundleID: bundleID) }
            let liveTitles = Set(filteredLive.map { $0.title.lowercased() })
            self.allMenuItems = filteredLive
                + self.allMenuItems.filter { !liveTitles.contains($0.title.lowercased()) }
            self.updateMenuMatches()
        }
    }

    private static func shouldExposeMenuItem(_ item: AXMenuItem, bundleID: String) -> Bool {
        guard let top = item.path.first,
              item.path.count > 1,
              AXMenuReader.shouldSkipRecursion(menuTitle: top, bundleIdentifier: bundleID)
        else { return true }
        return BrowserStableMenuCommand.isStable(title: item.title)
    }

    /// A System Events walk (off the main thread) has read the menus of an app whose AX tree
    /// is empty. If that is this prompt's app, reload: the walk stored its rows in the
    /// capability cache `loadMenuItems` reads first. The Dock reloads the same way.
    func scriptedMenusDidLoad(pid: pid_t?) {
        guard let pid, phase.isVisible, !appBundleID.isEmpty,
            NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == appBundleID
        else { return }
        loadMenuItems()
    }

    /// Re-filters against what is typed. Pure and synchronous: the matcher does no I/O, so
    /// this runs on a keystroke without a hop.
    func updateMenuMatches() {
        updateTabStrip()
        let typed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        queryIntent = typed.isEmpty ? .navigational : UnifiedIntentClassifier.classify(typed)
        // "/" lists apps to jump to — running first, then installed — and Return takes the
        // first (owner 2026-10-10).
        if let filter = slashAppFilter {
            rows = Self.slashAppRows(filter: filter, excluding: isGlobalScope ? "" : appBundleID)
            menuMatches = []
            focusedMenuIndex = rows.isEmpty ? nil : 0
            syncListPhase()
            return
        }
        // A CLI scope offers the tool's own subcommands, and Return runs the line.
        if isCLIScope {
            rows = cliSubcommandRows(for: typed)
            menuMatches = []
            focusedMenuIndex = nil
            updateGlobalTyping(for: typed)
            syncListPhase()
            return
        }
        // Walking a folder lists that folder. Otherwise Finder is one Context Dock however it
        // was reached — in front or stepped into from Global (owner 2026-10-09).
        if isFinderFileSearch {
            updateFinderResults(for: typed)
            updateGlobalTyping(for: typed)
            return
        }
        // A window snapshot answers the untyped scope; typing turns it back into a filter
        // over that app, because now the user is asking for something specific.
        if showsWindowSnapshot, typed.isEmpty {
            rows = []
            menuMatches = []
            focusedMenuIndex = nil
            syncListPhase()
            return
        }
        // Global Context is the dock's index, queried through the same coordinator the dock
        // uses — apps, running apps, CLI tools, system commands, tabs and menus together.
        if isGlobalScope {
            if typed.isEmpty {
                globalFileSearchGeneration &+= 1
                rows = []
                focusedMenuIndex = nil
                menuMatches = []
                updateGlobalTyping(for: typed)
                updateGhostText(for: typed)
                syncListPhase()
                return
            }
            // Looked up without its time words: "pdf today" finds PDFs, and the time then
            // keeps today's (S3). The rest reads the words as typed.
            let lookup = GlobalQuery.searchText(typed)
            if let global = globalResultSource.pureGlobalResults?(lookup), !global.isEmpty {
                rows = global.map(AppChatRow.dock)
            } else if let local = localGlobalQuitRows(for: lookup), !local.isEmpty {
                rows = local.map(AppChatRow.dock)
            } else if let scoped = globalResultSource.scopedResults?(lookup, nil, nil) {
                rows = scoped.map(AppChatRow.dock)
            } else {
                rows = GlobalContextRow.documents(for: lookup, limit: 48).map(AppChatRow.global)
            }
            // In sections, best kind first (#258 G1), and what to do with the words
            // themselves last (G3).
            // Read against what is asked for first (S1), then in sections; destructive rows
            // nobody asked for come last, after the fallbacks.
            // The engine can read "safari history" as the browser's pages alone; the named
            // app's own commands for the asked words come too (S2), so its command can lead.
            rows += GlobalQuery.namedAppCommands(
                GlobalContextRow.documents(for: typed, limit: 48), query: typed, besides: rows)
            // Safari's open tabs that answer the words lead, in a section of their own.
            rows = GlobalQuery.leadingOpenTabs(openTabRows(for: typed), rows)
            // The clipboard, quick notes and DoraX's notifications, after the rest (S4).
            rows += globalSourceRows(for: typed)
            if globalResultSource === GlobalContextResultSource.shared {
                // Settings pages by name — "settings hotkeys" (B2, #35).
                rows += SettingsSearch.rows(for: typed)
                // Frontmost app & Web-App contextual actions (including matching .doraxpack v3 commands first).
                rows += frontmostContextualActionRows(for: typed)
                // Background .doraxpack v3 global commands searchable by name, keyword, or alias.
                rows += globalV3PackCommandRows(for: typed)
                // Bounded Files & Folders from user-configured (or safe default) directories.
                rows += globalFileAndFolderRows(for: lookup)
            }
            // When native Window layouts answer the query (e.g. "centre", "left", "maximize"),
            // drop duplicate Menu commands with the same title (e.g. "Window ▸ Centre" in 11 apps)
            // so the frontmost app's Window layout leads as Top Hit.
            let windowLayoutTitles = Set(
                rows.filter { GlobalResultSection.title(for: $0) == GlobalResultSection.windowLayouts }
                    .map { $0.title.lowercased() }
            )
            if !windowLayoutTitles.isEmpty {
                rows.removeAll { row in
                    GlobalResultSection.title(for: row) == GlobalResultSection.menuCommands
                        && windowLayoutTitles.contains(row.title.lowercased())
                }
            }
            // Prefer unified `.doraxpack` v3 commands and dynamic pack actions over legacy/AX menu rows with the same title.
            let v3PreferredKinds: Set<String> = [
                "doraxPackV3", "doraxPackV3Contextual",
                "doraxDynamicAction", "doraxDynamicActionContextual",
            ]
            let v3Titles: Set<String> = Set(rows.compactMap { row in
                guard case .dock(let pill) = row,
                      v3PreferredKinds.contains(pill.rankingKind)
                else { return nil }
                return pill.name.lowercased()
            })
            if !v3Titles.isEmpty {
                rows.removeAll { row in
                    if case .dock(let pill) = row,
                       v3PreferredKinds.contains(pill.rankingKind)
                    {
                        return false
                    }
                    let sec = GlobalResultSection.title(for: row)
                    return (sec == GlobalResultSection.commands || sec == GlobalResultSection.menuCommands)
                        && v3Titles.contains(row.title.lowercased())
                }
            }
            // A time named — "today", "last week" — keeps only what happened then, with the
            // history of that time looked up for it (S3). Apps and commands stay.
            if let range = GlobalQuery.timeRange(in: typed) {
                rows += datedHistoryRows(for: typed, range: range, bundleID: nil, besides: rows)
                rows = GlobalQuery.within(range, rows)
            }
            let (safe, risky) = GlobalQuery.split(rows, query: typed)
            var ordered = GlobalResultSection.grouped(safe, query: typed, useCanonicalSectionOrder: true)
            let elevatedPins = elevatedFrontmostPinRows(for: typed)
            if !elevatedPins.isEmpty {
                ordered.insert(contentsOf: elevatedPins, at: 0)
            }
            // The one row that plainly answers the query leads, under "Top Hit" (S2) — the
            // row these words were answered with before first (S5).
            if let calcRow = GlobalInlineCalculator.makeRow(for: typed) {
                ordered.insert(calcRow, at: 0)
                globalTopHitID = calcRow.id
            } else {
                let queryTopHit = GlobalQuery.topHit(ordered, query: typed)
                let topHit = pickMemory.preferredTopHit(
                    in: ordered, fallback: queryTopHit, query: typed, scope: pickScope)
                globalTopHitID = topHit?.id
                if let topHit {
                    ordered.removeAll { $0.id == topHit.id }
                    ordered.insert(topHit, at: 0)
                }
            }
            rows = GlobalResultSection.capped(
                ordered,
                expanded: expandedGlobalSections
            ) { section, hidden in
                var pill = DockPill(
                    id: "show-more-\(section)", name: "Show \(hidden) more",
                    icon: "chevron.down", badge: nil, execute: {})
                pill.rankingKind = GlobalResultSection.showMoreKind
                pill.resultSection = section
                return pill
            }
                + GlobalFallbacks.rows(
                    for: typed,
                    appTargets: globalFallbackAppTargets(),
                    ask: { [weak self] question in
                        self?.askFromGlobal(question)
                    },
                    askApp: { [weak self] target, question in
                        self?.askAppChatFromGlobal(
                            bundleID: target.bundleID,
                            name: target.name,
                            question: question
                        )
                    }
                ).map(AppChatRow.dock)
                + GlobalResultSection.grouped(risky, query: typed, useCanonicalSectionOrder: true)
            menuMatches = []
            focusedMenuIndex = nil
            updateGlobalTyping(for: typed)
            updateGhostText(for: typed)
            syncListPhase()
            appendGlobalDiskMatches(for: lookup)
            return
        }
        if returnsToGlobalScope,
            (!typed.isEmpty || scopedCommand != nil || appBundleID.hasPrefix("syscmd://")),
            !isFinderScope,
            let scoped = globalResultSource.scopedResults?(typed, appBundleID, appName),
            !scoped.isEmpty {
            rows = scoped.map(AppChatRow.dock)
            if !appBundleID.isEmpty, !isCLIScope {
                DoraxDynamicActionStore.shared.refreshIfStale(forBundleID: appBundleID)
                let dynMatches = DoraxDynamicActionStore.shared.matchingActions(
                    query: typed,
                    frontmostBundleID: appBundleID,
                    isGlobalContext: false,
                    limit: typed.isEmpty ? 6 : 12)
                if !dynMatches.isEmpty {
                    let shadowed = DoraxDynamicActionStore.shared.shadowedMenuPaths(for: appBundleID)
                    let dynTitles = Set(dynMatches.map { $0.action.title.lowercased() })
                    rows.removeAll { row in
                        guard case .dock(let pill) = row else { return false }
                        if dynTitles.contains(pill.name.lowercased()) { return true }
                        if !pill.menuPath.isEmpty {
                            let full = DoraxDynamicActionStore.normalizeMenuPath(pill.menuPath.joined(separator: " > "))
                            if shadowed.contains(full) { return true }
                        }
                        return false
                    }
                    rows.insert(contentsOf: dynMatches.map { makeDynamicActionRow($0) }, at: 0)
                    rows = MenuAvailabilityEvaluator.partitionByAvailability(rows) { row in
                        if case .dock(let pill) = row {
                            return pill.isEnabled ? .available : .unavailable(reason: pill.menuStatusBadge ?? "Unavailable now")
                        }
                        return .available
                    }
                }
            }
            // An app stepped into from Global learns as its own list does (S5).
            if let learned = pickMemory.favourite(in: rows, query: typed, scope: pickScope) {
                rows.removeAll { $0.id == learned.id }
                rows.insert(learned, at: 0)
            }
            menuMatches = []
            focusedMenuIndex = nil
            syncListPhase()
            return
        }
        // Dynamic pack actions (e.g. Rex's init.lua + 230+ Command Palette actions) shadow-replace
        // duplicate raw AX menu items and lead in the app's own scope.
        let shadowedMenuPaths = DoraxDynamicActionStore.shared.shadowedMenuPaths(for: appBundleID)
        let unshadowedMenus = FrontmostMenuMatcher.excludingShadowedPaths(
            allMenuItems, shadowedPaths: shadowedMenuPaths)

        rows = AppChatRowRanker.rank(
            commands: unshadowedMenus,
            actions: adapterActions,
            query: typed,
            limit: Self.menuRowLimit,
            policy: isGlobalScope ? .globalContext : .cornerAppChat)

        if !appBundleID.isEmpty, !isCLIScope {
            DoraxDynamicActionStore.shared.refreshIfStale(forBundleID: appBundleID)
            let dynMatches = DoraxDynamicActionStore.shared.matchingActions(
                query: typed,
                frontmostBundleID: appBundleID,
                isGlobalContext: false,
                limit: typed.isEmpty ? 6 : 12)
            if !dynMatches.isEmpty {
                let dynTitles = Set(dynMatches.map { $0.action.title.lowercased() })
                rows.removeAll { row in
                    if case .command(let item) = row {
                        return dynTitles.contains(item.title.lowercased())
                    }
                    return false
                }
                rows.insert(contentsOf: dynMatches.map { makeDynamicActionRow($0) }, at: 0)
            }
        }
        // The dock lets someone scoped into one app type a different app's name and switch
        // straight to it, without backing out to Global Context first — the same running-app
        // row `pillIcons()` already offers when the field is empty, just reachable through
        // typing instead. This scope never had it: typing "safari" while chatting with Code
        // only ever filtered Code's own commands, with no way out but leaving the scope.
        // The Dock's window layouts for this app — Quarters, Left & Right… with the app's
        // icon where it will sit — lead, as they do in the Dock's list (owner 2026-09-28).
        if !typed.isEmpty, !isCLIScope,
            let layouts = globalResultSource.windowLayoutResults?(typed, appBundleID, appName),
            !layouts.isEmpty
        {
            // A Window-menu command a layout already covers (Centre, Zoom…) is dropped, as
            // the Dock drops it: one row per thing to do.
            rows.removeAll { row in
                if case .command(let item) = row {
                    return WindowManagementService.shared.handlesMenuPath(item.path)
                }
                return false
            }
            rows.insert(contentsOf: layouts.map(AppChatRow.dock), at: 0)
        }
        if let switchRow = runningAppSwitchRow(for: typed) {
            rows.insert(switchRow, at: 0)
        }
        // A browser's pages come from its own history and bookmark files, read directly
        // (`BrowserURLLibraryService`: Safari, Chromium browsers, Firefox) — never its
        // History menu, which holds only the last few (owner 2026-10-17). "history" alone
        // lists the most recent.
        if !typed.isEmpty, BrowserTabList.listsTabs(bundleID: appBundleID) {
            if let range = GlobalQuery.timeRange(in: typed) {
                rows += datedHistoryRows(for: typed, range: range, bundleID: appBundleID, besides: rows)
                rows = GlobalQuery.within(range, rows)
            } else {
                rows += BrowserURLLibraryService.shared
                    .entries(matching: typed, bundleId: appBundleID, limit: 24)
                    .map { AppChatRow.global(GlobalSearchService.SearchDocument(browserURL: $0, icon: nil)) }
                // Its days, as its History menu lists them (owner 2026-10-18).
                rows = GlobalQuery.historyDayRows(
                    BrowserURLLibraryService.shared.entries(matching: "history", bundleId: appBundleID, limit: 2000),
                    query: typed) + rows
            }
        }
        if !typed.isEmpty, appBundleID == BrowserTabList.safariBundleID {
            rows = GlobalQuery.leadingOpenTabs(openTabRows(for: typed), rows)
        }
        // One row per command: Safari keeps Clear History… in both its Safari and History
        // menus, and the same command listed twice is noise.
        var seenCommands = Set<String>()
        rows = rows.filter { row in
            guard case .command(let item) = row else { return true }
            return seenCommands.insert(item.title.lowercased()).inserted
        }
        // Keep runnable commands ahead of grayed-out/unavailable menu rows while preserving
        // relative relevance order inside each group.
        rows = MenuAvailabilityEvaluator.partitionByAvailability(rows) { [self] row in
            switch row {
            case .command(let item):
                return menuAvailability(for: item)
            case .dock(let pill):
                return pill.isEnabled ? .available : .unavailable(reason: pill.menuStatusBadge ?? "Unavailable now")
            default:
                return .available
            }
        }

        // Finder: the files and folders of its front window — the Desktop when none is
        // open — lead its commands, filtered by what is typed; with none of those matching,
        // the disk's files follow the commands (owner 2026-10-09). The Ask AI row stands
        // above them all, and is what Return takes until the arrows choose a row.
        if isFinderScope, !isFinderFileSearch {
            let folderRows = finderFrontFolderRows(matching: typed)
            if finderShowsDesktopOnly {
                // Desktop only — no Finder window: the user's files and folders, the
                // Desktop's first and then the disk's, never Finder's menu commands (owner
                // 2026-10-12: "Downloads, Finder > Go" in a file search).
                rows = folderRows
                appendFinderDiskMatches(for: typed)
            } else {
                rows.insert(contentsOf: folderRows, at: 0)
                appendFinderDiskMatches(for: folderRows.isEmpty ? typed : "")
            }
        }
        // An app's Context Dock lists what is typed in Global's sections, best kind first
        // (#258 G4); the opening list, before anything is typed, stays as it is.
        // A command that destroys something comes after every section unless its verb was
        // typed, as in Global (S1): "history" in Safari led with Clear History…. Moved, never
        // dropped — the app's own list is fuzzy, and a fuzzy match is a match.
        if !typed.isEmpty {
            let (safe, risky) = GlobalQuery.split(rows, query: typed, dropsUnanswered: false)
            rows = GlobalResultSection.grouped(safe) + GlobalResultSection.grouped(risky)
            // The row these words were answered with before leads (S5).
            if let learned = pickMemory.favourite(in: rows, query: typed, scope: pickScope) {
                rows.removeAll { $0.id == learned.id }
                rows.insert(learned, at: 0)
            }
        }
        // Conversational queries: penalise incidental file matches so AI/web rows lead.
        if queryIntent == .conversational {
            rows = AppChatRowRanker.applyUnifiedAdjustments(
                to: rows, query: typed, intent: queryIntent, frontmostBundleID: appBundleID)
        }
        // Fallback rows: Ask AI and Search Web, as Global does (GlobalFallbacks).
        if !typed.isEmpty, !isCLIScope {
            rows += GlobalFallbacks.rows(for: typed) { [weak self] question in
                self?.askFromGlobal(question)
            }.map(AppChatRow.dock)
        }
        // Kept for the surfaces that still ask specifically about commands.
        menuMatches = rows.compactMap {
            if case .command(let item) = $0 { return item }
            return nil
        }
        // A new list is a new offer: nothing is chosen until the user arrows into it.
        focusedMenuIndex = nil
        updateGhostText(for: typed)
        syncListPhase()
    }

    /// Derives ghost completion text and the "Show Results" capsule state from the current
    /// rows and query intent. Called at every exit of `updateMenuMatches`.
    func focusFirstRow() {
        _ = moveMenuFocus(by: 1)
    }

    private func updateGhostText(for typed: String) {
        guard !typed.isEmpty else {
            ghostText = nil
            showResultsCapsule = false
            return
        }

        let hasHighConfidence: Bool = {
            guard let first = rows.first else { return false }
            // A dock fallback row (Ask AI, Search Web) is not a high-confidence local match.
            if case .dock(let pill) = first,
               pill.rankingKind == GlobalFallbacks.askKind
                || pill.rankingKind == GlobalFallbacks.webKind { return false }
            return true
        }()

        // Conversational with no strong local hit → "Ask Dora" ghost and capsule.
        if let conversationalGhost = AppChatRowRanker.conversationalGhostText(
            for: typed, intent: queryIntent, hasHighConfidenceMatch: hasHighConfidence)
        {
            ghostText = conversationalGhost
            showResultsCapsule = true
            return
        }

        // Standard ghost: prefix match on the top row's title.
        ghostText = AppChatRowRanker.ghostText(for: typed, topRow: rows.first)
        showResultsCapsule = false
    }

    /// Safari's open tabs that answer the words, from the last read. While Safari runs a
    /// fresh read is asked for, and the next keystroke has it; a quit Safari is never woken.
    private func openTabRows(for typed: String) -> [AppChatRow] {
        guard !NSRunningApplication.runningApplications(
            withBundleIdentifier: BrowserTabList.safariBundleID).isEmpty
        else { return [] }
        refreshTabCache {}
        return GlobalQuery.openTabRows(tabSource(), query: typed)
    }

    /// What DoraX keeps itself that answers the words (S4): ↩ copies a clip back, opens a
    /// note in the Quick Note board, and opens a notification where it points — its own
    /// action, else the Notifications board.
    private func globalSourceRows(for typed: String) -> [AppChatRow] {
        let board: (Bool) -> SystemCommand? = { quickNote in
            SystemCommandsRegistry.shared.commands.first {
                quickNote ? $0.isQuickNoteBoard : $0.isNotificationsBoard
            }
        }
        return GlobalSources.rows(
            query: typed,
            clips: ClipboardHistoryEngine.shared.history,
            notes: QuickNotesStore.shared.notes,
            notifications: ILauncherNotificationManager.shared.notifications,
            within: GlobalQuery.timeRange(in: typed),
            copy: { entry in
                _ = ClipboardScopeService.writeToPasteboard([entry])
                DockActionFeedback.showResult(
                    "Copied", icon: "doc.on.clipboard", success: true, bundleID: nil)
            },
            openNote: { [weak self] note in
                guard let command = board(true) else { return }
                QuickNoteBoardModel.shared.selectedNoteID = note.id
                self?.scopeIntoCommand(command)
            },
            openNotification: { [weak self] item in
                ILauncherNotificationManager.shared.markRead(item.id)
                if let action = item.action {
                    action()
                } else if let command = board(false) {
                    self?.scopeIntoCommand(command)
                }
            })
    }

    /// The history pages of the time named, beyond those the list has (S3): "safari
    /// history today" is today's pages, read from the browsers' own files.
    private func datedHistoryRows(
        for typed: String, range: DateInterval, bundleID: String?, besides rows: [AppChatRow]
    ) -> [AppChatRow] {
        let have = Set(rows.compactMap(GlobalQuery.pageURL))
        let entries = BrowserURLLibraryService.shared.entries(
            matching: GlobalQuery.historySearchText(typed), bundleId: bundleID, limit: 2000)
        return GlobalQuery.datedHistory(entries, query: typed, range: range)
            .filter { !have.contains($0.url.absoluteString) }
            .map { .global(GlobalSearchService.SearchDocument(browserURL: $0, icon: nil)) }
    }

    // MARK: Safari's tabs, as pills beside the field (inventory D13)

    /// Rebuilds the strip's icons for this scope: Safari's tabs in a Safari scope, the running
    /// apps otherwise — through `updateGlobalTyping`, so the strip, the field's pill and the
    /// fold between them are Global's own.
    func updateTabStrip() {
        updateGlobalTyping(for: query)
    }

    /// The app bar's icons: the app's pins first, in the order the user put them, then
    /// Safari's open tabs, current page first. A pinned tab is not among the tabs: it has its
    /// place with the pins. Pins lead so that the cut for room — from the end — reaches the
    /// tabs first and never a pin.
    func tabStripIcons() -> [MatchDockIcon] {
        let pins = appPinIcons()
        // An app with pins but no tabs has the bar for its pins alone; one with neither
        // shows the other running apps there, as Global's dock does — not this one, which
        // the field's chip already is (owner 2026-10-14, replacing 2026-10-08's "this app
        // included").
        guard BrowserTabList.listsTabs(bundleID: appBundleID) else {
            tabsByIconID = [:]
            return pins.isEmpty ? pillIcons(excluding: appBundleID) : pins
        }
        // Safari's own order, window by window, tab by tab — never the current page first:
        // choosing a tab here made it the current page, and it jumped to the front under
        // the pointer (owner 2026-09-26: "stay as it is").
        let tabs = AppPinRun.unpinnedTabs(
            BrowserTabList.ordered(tabSource(), currentURL: nil),
            pins: dockPins.pins(forApp: appBundleID))
        tabsByIconID = Dictionary(
            tabs.map { (BrowserTabList.iconID(for: $0), $0) }, uniquingKeysWith: { a, _ in a })
        return pins + tabs.map(BrowserTabList.icon(for:))
    }

    func stripClickIntent(for slot: DockAppSlot) -> DockStripClickIntent {
        DockAppClick.stripClickIntent(
            slot: slot,
            appPin: appPin(forIconID: slot.bundleID),
            isTab: isTabIcon(slot.bundleID))
    }

    func handleStripClick(_ slot: DockAppSlot) {
        switch stripClickIntent(for: slot) {
        case .openPin(let pin):
            openAppPin(pin)
        case .openTab(let icon):
            openTabIcon(icon)
        case .selectPet(let petID, let name):
            if expandFromDock(seeding: nil) {
                CornerDockController.shared.requestComposerFocus()
            }
            scopeIntoApp(name: name, bundleID: petID.dockBundleID)
        case .openApplication(let bundleID, let name):
            DockAppClick.click(bundleID: bundleID, name: name)
        }
    }

    /// A click on an icon in the app bar's pill: a pin runs, a tab shows, and a running app
    /// — what the bar holds for an app with no pins — selects that Pet inside the Dock (#338).
    func openBarIcon(_ icon: MatchDockIcon) {
        if let pin = appPin(forIconID: icon.id) {
            openAppPin(pin)
        } else {
            openGlobalMatchIcon(icon)
        }
    }

    /// Whether an icon in the strip or the pill is one of Safari's tabs.
    func isTabIcon(_ id: String) -> Bool { tabsByIconID[id] != nil }

    /// Reads the tabs again and redraws the pills when they land.
    func refreshTabs() {
        guard BrowserTabList.listsTabs(bundleID: appBundleID) else { return }
        let bundleID = appBundleID
        refreshTabCache { [weak self] in
            guard let self, self.appBundleID == bundleID else { return }
            self.updateTabStrip()
        }
    }

    /// A tab pill: Safari shows that tab. The Corner stays, as the Dock's strip does, and the
    /// pills re-order a moment later so the new current tab leads.
    func openTabIcon(_ icon: MatchDockIcon) {
        guard let tab = tabsByIconID[icon.id] else { return }
        touch()
        switchTab(tab)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            self?.refreshTabs()
        }
    }

    /// The app part of a quit: "quit", "quit mail" — or the app first, "mail quit", which
    /// found nothing at all (owner 2026-10-17). Nil when the words are not a quit.
    nonisolated static func quitAppQuery(_ query: String) -> String? {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        if words.first == "quit" { return words.dropFirst().joined(separator: " ") }
        if words.count > 1, words.last == "quit" { return words.dropLast().joined(separator: " ") }
        return nil
    }

    func localGlobalQuitRows(for query: String) -> [DockPill]? {
        guard let appQuery = Self.quitAppQuery(query) else { return nil }
        let frontmostID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        var seen = Set<String>()
        let apps = NSWorkspace.shared.runningApplications.compactMap { app -> NSRunningApplication? in
            guard app.activationPolicy == .regular,
                !app.isTerminated,
                let name = app.localizedName,
                !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                app.bundleIdentifier != Bundle.main.bundleIdentifier,
                app.bundleIdentifier != "com.apple.finder"
            else { return nil }
            let key = app.bundleIdentifier ?? app.bundleURL?.path ?? name
            guard seen.insert(key).inserted else { return nil }
            let normalizedName = name.lowercased()
            let bundleTail =
                app.bundleIdentifier?.split(separator: ".").last.map(String.init)?.lowercased() ?? ""
            guard appQuery.isEmpty || normalizedName.contains(appQuery) || bundleTail.contains(appQuery)
            else { return nil }
            return app
        }
        let sorted = apps.sorted {
            if $0.bundleIdentifier == frontmostID { return true }
            if $1.bundleIdentifier == frontmostID { return false }
            return ($0.localizedName ?? "").localizedCaseInsensitiveCompare($1.localizedName ?? "")
                == .orderedAscending
        }
        return sorted.prefix(12).map { app in
            let name = app.localizedName ?? "App"
            var pill = DockPill(
                id: "corner-quit-\(app.bundleIdentifier ?? app.bundleURL?.path ?? name)",
                name: "Quit \(name)",
                icon: "xmark.circle",
                badge: name,
                execute: {
                    // Said, so the dock glows red for it as for every other quit.
                    DockActionFeedback.appQuit(name, bundleID: app.bundleIdentifier, succeeded: app.terminate())
                    GlobalContextResultSource.shared.refresh()
                }
            )
            pill.menuItemImage = app.bundleURL.map { NSWorkspace.shared.icon(forFile: $0.path) }
            pill.menuContext = name
            pill.sourceAppName = name
            pill.sourceBundleId = app.bundleIdentifier ?? ""
            pill.rankingKind = "runningAppQuit"
            pill.trackingIdentifier = "quit:\(app.bundleIdentifier ?? app.bundleURL?.path ?? name)"
            pill.searchTerms = ["quit", name]
            pill.keyboardShortcutLabel = "Running App"
            pill.previewPath = app.bundleURL?.path
            return pill
        }
    }

    /// Every running app at once, in the same field the app scope uses.
    ///
    /// Global Context is the frontmost app's scope widened to the machine, so it reuses this
    /// surface rather than introducing a third one: the chip says which scope is answering
    /// and the list underneath changes with it.
    func summonGlobalContext() {
        returnsToGlobalScope = false
        clearScopedPanel()
        _ = leaveSelectionScope()
        adoptScope(name: Self.globalScopeName, bundleID: "")
        adapterActions = []
        allMenuItems = []
        // Tell DockEngine that Global Context is active so pureGlobalResults returns
        // running-app menu pills (shouldUsePureGlobalAppSearch requires this).
        DockEngine.shared.core.globalContextActivation = .manual
        // Warm the AX menu cache for all running apps so their menus appear in Global
        // Context search results (mirrors the ⌥⌥ launcher warming path).
        if AXIsProcessTrusted() {
            let runningApps = NSWorkspace.shared.runningApplications.filter {
                $0.activationPolicy == .regular && !$0.isTerminated
                    && $0.bundleIdentifier != Bundle.main.bundleIdentifier
            }
            MenuWarmCacheService.shared.warmRunningAppsForDock(runningApps, maxApps: 12)
        }
        hasPresentedConversation = false
        isConversationHidden = true
        refreshSelectionForCurrentScope()
        updateMenuMatches()
        set(.prompt)
        syncListPhase()
        touch()
    }

    /// The menus of the apps that are running, from the same warm cache the app scope reads.
    static func runningAppMenuItems() -> [AXMenuItem] {
        let apps = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && !$0.isTerminated }
            .prefix(globalAppLimit)

        return apps.flatMap { app in
            AppMenuCapabilityCache.shared.menuItems(for: app, maxResults: globalPerAppLimit)
        }
    }

    /// The top match and the matching app icons, from the dock's coordinator.
    ///
    /// Both are resolved from the same index the dock's global bar uses, so "the best match
    /// for what I typed" means one thing in this app rather than two. They are synchronous
    /// and cached by query — fast typing re-asks per keystroke without a hop, which is what
    /// keeps the leading icon in step with the field instead of a character behind it.
    func updateGlobalTyping(for typed: String) {
        // The pills are what is running, the way the dock's global bar shows them — they
        // are ambient, not a second copy of the results. The top match still comes from the
        // index, because that is what Tab takes.
        let running = showsTabBar ? tabStripIcons() : pillIcons(excluding: appBundleID)
        setGlobalTyping(
            top: typed.isEmpty
                ? nil
                : GlobalContextSearchCoordinator.shared.resolveFastTopMatch(query: typed),
            running: running,
            // The app bar keeps the field compact: a few icons' room, the rest scroll.
            fieldCapacity: showsTabBar ? Self.appBarVisibleIcons : Self.pillFieldCapacity)
    }

    /// How many running apps the field's pill shows before the rest scroll inside it.
    ///
    /// Fixed (#189): the pill is one width whatever is running, so a launch or a quit never
    /// moves the dock. It used to grow with the screen and shrink with the pins, which made
    /// the field — and every surface measured against it — a different width per Mac.
    static var pillFieldCapacity: Int { AppChatPromptMetrics.matchIconBaseCount }

    /// The pills: what is running, and the clipboard when it is holding something.
    ///
    /// The clipboard leads, because it is the thing that just happened — the user copied
    /// something a moment ago and the pill is how they get back to it without leaving what
    /// they are doing.
    func pillIcons(excluding scopedBundleID: String = "") -> [MatchDockIcon] {
        Self.pillIcons(excluding: scopedBundleID, runningAppsSource: runningAppsSource)
    }

    static func pillIcons(
        excluding scopedBundleID: String = "",
        runningAppsSource: RunningAppsSourcing = AppDelegate.isHostingTests
            ? FixedRunningAppsSource.defaultTestFixture
            : WorkspaceRunningAppsSource()
    ) -> [MatchDockIcon] {
        var icons: [MatchDockIcon] = []
        // The clipboard used to lead this list as a `MatchDockIcon`, mixed in with the
        // running apps. The dock's own equivalent row is apps only — its clipboard
        // indicator is a separate button next to it, not a member of the list — so
        // mixing it in here was a corner-only invention, not parity with anything. It is
        // drawn separately now, next to this capsule, reading the same transient signal.
        //
        // A panel the user minimised is a thing they put down mid-use, so it sits at the
        // front of the apps rather than the end of a list of ones they never touched.
        // macOS's own Dock has it too — but that is a different dock, and the corner is
        // where they opened it.
        icons += minimizedPanelPills()
        let apps = runningAppsSource.runningAppIcons()
            .filter { $0.bundleID != scopedBundleID || scopedBundleID.isEmpty }
        // Finder leads the apps, always. It is the one scope that is always there and
        // always means the same thing, so it is the fixed point the eye starts from — the
        // dock puts it first for the same reason.
        // Then the pinned apps in the order the user placed them, then the rest — the
        // strip's own order, so the dock and this pill are one row at two sizes.
        let finder = apps.filter { $0.bundleID == DockStripComposition.finderBundleID }
        let pinOrder = DockPinStore.shared.pins.compactMap { pin -> String? in
            if case .app(let bundleID) = pin.kind { return bundleID }
            return nil
        }
        let pinned = pinOrder.compactMap { id in apps.first { $0.bundleID == id } }
            .filter { $0.bundleID != DockStripComposition.finderBundleID }
        let rest = apps.filter {
            $0.bundleID != DockStripComposition.finderBundleID
                && !pinOrder.contains($0.bundleID ?? "")
        }
        return icons + finder + pinned + rest
    }

    /// The clipboard, as a pill, when there is anything in it.
    static func clipboardPill() -> MatchDockIcon? {
        guard !ClipboardPanelController.shared.model.entries.isEmpty,
            let icon = NSImage(
                systemSymbolName: "doc.on.clipboard", accessibilityDescription: "Clipboard")
        else { return nil }
        return MatchDockIcon(
            id: Self.clipboardPillID,
            bundleID: nil,
            title: "Clipboard",
            icon: icon,
            isRunning: false,
            isExpandable: true,
            score: 0,
            isExactAppPrefix: false)
    }

    static let clipboardPillID = "corner.clipboard"
    /// Marks a pill as a minimised panel rather than an app, so opening it restores a
    /// window instead of scoping into a bundle it does not have.
    static let minimizedPillPrefix = "corner.panel."

    /// The panels that are minimised, as pills.
    static func minimizedPanelPills() -> [MatchDockIcon] {
        MinimizedPanelRegistry.shared.entries.compactMap { entry in
            guard
                let icon = NSImage(
                    systemSymbolName: entry.symbol, accessibilityDescription: entry.title)
                    ?? NSImage(
                        systemSymbolName: "macwindow", accessibilityDescription: entry.title)
            else { return nil }
            return MatchDockIcon(
                id: minimizedPillPrefix + entry.id,
                bundleID: nil,
                title: entry.title,
                icon: icon,
                isRunning: true,
                isExpandable: true,
                score: 0,
                isExactAppPrefix: false)
        }
    }

    /// The apps that are running, newest first, as the pill row draws them.
    func runningAppIcons() -> [MatchDockIcon] {
        runningAppsSource.runningAppIcons()
    }

    static func runningAppIcons() -> [MatchDockIcon] {
        WorkspaceRunningAppsSource().runningAppIcons()
    }

    /// Kept for the tests and for any caller with no screen to ask about: the count that
    /// fits a field at its base width. What the field actually shows is
    /// `AppChatPromptMetrics.matchIconCapacity(maximumWidth:)`, because the field grows.
    static let matchIconLimit = AppChatPromptMetrics.matchIconBaseCount

    /// Tab takes the top match, the way it does in the dock: the fastest path from three
    /// letters to the thing you meant. Returns false when there is nothing to take, so the
    /// key falls through rather than eating a keystroke silently.
    @discardableResult
    func acceptGlobalTopMatch() -> Bool {
        if isGlobalScope, let first = rows.first, case .dock = first {
            run(first)
            return true
        }
        guard isGlobalScope, let top = globalTopMatch else { return false }
        // The top match is a document in the same list the rows come from, so taking it is
        // running that row — not a second code path that might do something else.
        guard let row = rows.first(where: {
            if case .global(let doc) = $0 { return doc.id == top.id }
            return false
        }) else {
            // The top match outranked what fits in five rows; run it directly.
            guard let doc = GlobalContextRow.documents(for: query, limit: 40)
                .first(where: { $0.id == top.id })
            else { return false }
            run(.global(doc))
            return true
        }
        run(row)
        return true
    }

    /// Right arrow on an empty Global field scopes into an app — the leading chip becomes
    /// that app, the placeholder becomes what that app can do, and the field filters it.
    ///
    /// The dock does exactly this, and it is a step *into* something rather than sideways
    /// along the scopes, which is why it is not part of the left/right walk.
    /// The apps in the order the pills show them — Finder first, then the rest. Right
    /// arrow walks *this* list, because the pills are what the user is looking at: stepping
    /// into an app the row does not lead with makes the gesture look broken even when it
    /// picked something reasonable.
    static func orderedAppPills(
        runningAppsSource: RunningAppsSourcing = AppDelegate.isHostingTests
            ? FixedRunningAppsSource.defaultTestFixture
            : WorkspaceRunningAppsSource()
    ) -> [MatchDockIcon] {
        pillIcons(runningAppsSource: runningAppsSource).filter { $0.id != clipboardPillID && $0.bundleID != nil }
    }

    func orderedAppPills() -> [MatchDockIcon] {
        Self.orderedAppPills(runningAppsSource: self.runningAppsSource)
    }

    @discardableResult
    func scopeIntoFirstRunningApp() -> Bool {
        guard query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        let apps = self.orderedAppPills()
        // From Global the first app; already inside one, the next — which is what makes this
        // a switcher rather than a one-way door. ← walks the same list back
        // (`stepBackThroughRunningApps`); both read `DockKeyRules.appWalk`.
        let current: Int?
        if isGlobalScope {
            current = nil
        } else {
            guard returnsToGlobalScope,
                let index = apps.firstIndex(where: { $0.bundleID == appBundleID })
            else { return false }
            current = index
        }
        guard case .app(let index) = DockKeyRules.appWalk(
            forward: true, current: current, count: apps.count),
            let bundleID = apps[index].bundleID
        else { return false }
        scopeIntoApp(name: apps[index].title, bundleID: bundleID)
        return true
    }

    /// The running app after `bundleID` along the pills — the first when it is not among
    /// them, none past the last.
    static func runningApp(
        after bundleID: String,
        runningAppsSource: RunningAppsSourcing = AppDelegate.isHostingTests
            ? FixedRunningAppsSource.defaultTestFixture
            : WorkspaceRunningAppsSource()
    ) -> (name: String, bundleID: String)? {
        let apps = orderedAppPills(runningAppsSource: runningAppsSource)
        let current = apps.firstIndex { $0.bundleID == bundleID }
        guard case .app(let index) = DockKeyRules.appWalk(
            forward: true, current: current, count: apps.count),
            let next = apps[index].bundleID
        else { return nil }
        return (apps[index].title, next)
    }

    /// ← on an empty field inside a scope entered from Global: back one app along the pills,
    /// and from the first one home to Global — the mirror of → (`DockKeyRules.appWalk`).
    @discardableResult
    func stepBackThroughRunningApps() -> Bool {
        guard query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, returnsToGlobalScope
        else { return false }
        let apps = self.orderedAppPills()
        let current = apps.firstIndex { $0.bundleID == appBundleID }
        switch DockKeyRules.appWalk(forward: false, current: current, count: apps.count) {
        case .app(let index):
            guard let bundleID = apps[index].bundleID else { return false }
            scopeIntoApp(name: apps[index].title, bundleID: bundleID)
            return true
        case .global:
            return leaveScopeForGlobal()
        case .none:
            // A scope the pills do not show (a CLI tool, a command): straight home.
            return leaveScopeForGlobal()
        }
    }

    /// Return on an app stepped into from Global, with nothing typed: the app comes forward
    /// — launched if it has quit, its minimised windows restored. Returns false otherwise so
    /// Return still sends the question.
    @discardableResult
    func activateSnapshotApp() -> Bool {
        guard isAppStepIn, query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return false }
        AppActivation.bringForward(bundleID: appBundleID, name: appName)
        touch()
        return true
    }

    /// Scope the corner into one app, remembering that Global is where it came from so the
    /// chip's "−" has somewhere to go back to.
    func scopeIntoApp(name: String, bundleID: String) {
        returnsToGlobalScope = true
        clearScopedPanel()
        let app = NSWorkspace.shared.runningApplications.first {
            $0.bundleIdentifier == bundleID && !$0.isTerminated
        }
        adoptScope(
            name: name, bundleID: bundleID,
            suggestions: AppChatSuggestionProvider.suggestions(for: app),
            summary: AppChatSuggestionProvider.summary(for: app))
        _ = leaveSelectionScope()
        refreshSelectionForCurrentScope()
        Self.changeScope(app: name, bundleID: bundleID)
        // retargetCornerAppChat (triggered synchronously by the changeScope notification) resets
        // globalContextActivation to nil. Restore it so shouldUsePureGlobalAppSearch and the
        // scopedResults / hasAuthoritativeLiveMenus paths keep returning results.
        DockEngine.shared.core.globalContextActivation = .manual
        loadMenuItems()
        // `loadMenuItems` returns early when the scope is not a running app — a CLI tool
        // never is — so the rows have to be rebuilt here or the scope opens still showing
        // the Global results it was entered from.
        updateMenuMatches()
        updateGlobalTyping(for: "")

        // Scoping in from Global asks "what is this app doing?", and a list of its menu
        // commands does not answer that — the window does. Finder is the exception the user
        // named: there the question really is about files, so it keeps its own behaviour.
        if showsWindowSnapshot {
            AppWindowSnapshotService.shared.refresh(bundleID: bundleID)
        }
        syncListPhase()
        touch()
    }

    /// Switch directly from one App Pet chat header into another running app's App Pet
    /// while remaining in the conversation surface.
    func switchAppPet(name: String, bundleID: String) {
        guard !bundleID.isEmpty,
            bundleID.caseInsensitiveCompare(appBundleID) != .orderedSame
        else { return }
        scopeIntoApp(name: name, bundleID: bundleID)
        _ = forceOpenChat()
    }

    /// Whether a Global result is a Global Command — the `syscmd://` kind.
    func isSystemCommandAction(_ action: GlobalSearchService.ActionSpec) -> Bool {
        if case .systemCommandScope = action { return true }
        return false
    }

    /// Whether a Global result is a Global Extension, which the corner steps into.
    func isUserExtensionAction(_ action: GlobalSearchService.ActionSpec) -> Bool {
        if case .userExtension = action { return true }
        return false
    }

    /// Whether a Global result is a CLI tool, which the corner steps into rather than runs.
    func isCLIScopeAction(_ action: GlobalSearchService.ActionSpec) -> Bool {
        if case .cliScope = action { return true }
        return false
    }

    /// Step into a Global Extension: its own panel, in the corner's board.
    ///
    /// The launcher opens these in a window of their own. In the corner that would be a
    /// second floating container beside the one the user is already in, which is the thing
    /// the shell's whole design refuses — so the extension's view is mounted here instead.
    func scopeIntoExtension(_ ext: UserGlobalExtension) {
        scopedCommand = nil
        scopedPlugin = nil
        scopedV3Command = nil
        scopedExtension = ext
        returnsToGlobalScope = true
        adoptScope(name: ext.name, bundleID: "userext://\(ext.id.uuidString)")
        rows = []
        updateGlobalTyping(for: "")
        syncListPhase()
        touch()
    }

    /// Whatever command, extension or plugin the board was showing belongs to the scope being
    /// left. Every opener that points the field somewhere else calls this: one that did not
    /// reopened on the front app with the last command's board still up (owner 2026-10-14).
    func clearScopedPanel() {
        scopedExtension = nil
        scopedPlugin = nil
        scopedCommand = nil
        scopedV3Command = nil
    }

    /// The board is showing an extension's, a command's or a plugin's own interface.
    /// `Windows` uses `AppChatListCard` directly so all window layouts, preview thumbnails,
    /// desktop apps, and `⌘P` pinning render in the unified list.
    var showsExtensionPanel: Bool {
        scopedExtension != nil
            || (scopedCommand != nil && scopedCommand?.isWindowsBoard != true)
            || scopedPlugin != nil
            || scopedV3Command != nil
    }

    /// Executes a `.doraxpack` v3 command: `.instant` runs headlessly in 1 step with Notch + Dock Aura feedback,
    /// while `.list`, `.grid`, `.detail`, `.form`, `.notch`, `.cli`, and `.ai` open inside the unified 680 × 440 Result Sheet.
    func invokeV3Command(_ bound: DoraxBoundCommand) {
        if bound.command.mode == .instant {
            if bound.command.safety.lowercased() == "destructive" {
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = "\(bound.command.title)?"
                alert.informativeText = bound.command.subtitle.isEmpty
                    ? "Confirm running \(bound.command.title)."
                    : bound.command.subtitle
                let confirmBtn = alert.addButton(withTitle: bound.command.title)
                confirmBtn.hasDestructiveAction = true
                alert.addButton(withTitle: "Cancel")
                alert.window.level = .floating
                NSApp.activate(ignoringOtherApps: true)
                if alert.runModal() != .alertFirstButtonReturn {
                    return
                }
            }
            let currentQuery = query
            query = ""
            updateGlobalTyping(for: "")
            Task {
                let result = await DoraxPackV3Runtime.shared.runCommand(
                    bound.command,
                    in: bound.pack,
                    query: currentQuery,
                    forceRefresh: true)
                switch result {
                case .success(let out):
                    let toastSummary = out.toast
                        ?? out.notch?.title
                        ?? "Done — \(bound.command.title)"
                    TaskRunStore.current.recordStandaloneRun(
                        request: bound.command.title,
                        provider: "deterministic",
                        receipts: [
                            DoraXActionReceipt(
                                command: "pack(\(bound.pack.id)/\(bound.command.id))",
                                output: toastSummary,
                                success: true
                            )
                        ])
                    if out.toast == nil && out.notch == nil {
                        DynamicNotchState.shared.publishTransientToast(
                            packID: bound.pack.id,
                            packName: bound.pack.name,
                            title: "Done — \(bound.command.title)",
                            subtitle: bound.pack.name,
                            icon: bound.command.icon,
                            tintHex: bound.effectiveAppearance?.tint ?? "#34D399",
                            durationSeconds: 3.0)
                    }
                case .failure(let err):
                    TaskRunStore.current.recordStandaloneRun(
                        request: bound.command.title,
                        provider: "deterministic",
                        receipts: [
                            DoraXActionReceipt(
                                command: "pack(\(bound.pack.id)/\(bound.command.id))",
                                output: err.message,
                                success: false
                            )
                        ],
                        status: .failed,
                        failure: err.message)
                    DynamicNotchState.shared.publishTransientToast(
                        packID: bound.pack.id,
                        packName: bound.pack.name,
                        title: "Failed: \(err.message)",
                        subtitle: bound.command.title,
                        icon: "exclamationmark.triangle.fill",
                        tintHex: "#EF4444",
                        durationSeconds: 3.5)
                }
            }
            return
        }
        scopeIntoV3Command(bound)
    }

    /// Step into a `.doraxpack` v3 command inside the unified 680 × 440 Result Sheet.
    func scopeIntoV3Command(_ bound: DoraxBoundCommand) {
        scopedExtension = nil
        scopedCommand = nil
        scopedPlugin = nil
        scopedV3Command = bound
        returnsToGlobalScope = true
        adoptScope(name: bound.command.title, bundleID: "doraxpack://\(bound.pack.id)/\(bound.command.id)")
        rows = []
        updateGlobalTyping(for: "")
        syncListPhase()
        touch()
    }

    /// Step into a plugin with a panel: the panel, in the corner's board, as a strip pin's
    /// card already shows it. From Global search it opened a window beside the Corner — a
    /// second floating container, which the shell's design refuses (owner 2026-09-28, D6).
    func scopeIntoPlugin(_ manifest: PluginManifest) {
        scopedExtension = nil
        scopedCommand = nil
        scopedV3Command = nil
        scopedPlugin = manifest
        returnsToGlobalScope = true
        adoptScope(name: manifest.name, bundleID: "plugin://\(manifest.id)")
        rows = []
        updateGlobalTyping(for: "")
        syncListPhase()
        touch()
    }

    /// Pure: the plugin a Global result opens in the board — one with a panel. A one-shot
    /// (Sleep) or an agent-only plugin is not stepped into.
    nonisolated static func panelPlugin(
        for doc: GlobalSearchService.SearchDocument,
        manifest: (String) -> PluginManifest? = { id in
            MainActor.assumeIsolated { PluginRegistry.shared.plugin(id: id)?.globalSearchManifest }
        }
    ) -> PluginManifest? {
        guard case .plugin(let id) = doc.action, let found = manifest(id),
            PluginLaunch.behaviour(for: found) == .openPanel
        else { return nil }
        return found
    }

    /// Ask the panel on screen, from the field under it.
    ///
    /// The panel's own assistant sat beside its rows in a second pane. In the corner there
    /// is already a field, and two places to ask one question is one too many — so the
    /// field asks, through the same prompt the pane used.
    func askPanelAssistant() {
        let question = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, showsExtensionPanel, !isAskingPanel else { return }

        let title = scopedExtension?.name
            ?? scopedCommand?.name
            ?? scopedPlugin?.name
            ?? scopedV3Command?.command.title
            ?? ""
        let subtitle = scopedExtension?.description
            ?? scopedCommand?.description
            ?? scopedV3Command?.command.subtitle
            ?? ""
        let extra = scopedExtension?.aiPrompt
            ?? scopedV3Command?.pack.agentInstructions
            ?? ""
        let history = panelConversation
        let provider = AppSettings.shared.selectedAIProvider

        panelConversation.append(ChatMessage(role: .user, content: question))
        query = ""
        isAskingPanel = true
        syncListPhase()

        Task { @MainActor [weak self] in
            do {
                let reply = try await PanelAssistant.ask(
                    question, title: title, subtitle: subtitle, extraPrompt: extra,
                    history: history, provider: provider)
                self?.panelConversation.append(ChatMessage(role: .assistant, content: reply))
            } catch {
                self?.panelConversation.append(
                    ChatMessage(role: .assistant, content: error.localizedDescription))
            }
            self?.isAskingPanel = false
            self?.syncListPhase()
            self?.touch()
        }
    }

    /// Step into a Global Command — the panel the pinned window shows, in the corner's
    /// board. These are what Settings calls Commands, and they carry `syscmd://` ids; the
    /// extension work before this one covered `userext://` and so never reached them.
    /// Opens the Unified In-Sheet AI Extension, Plugin & Notch Studio (`provider:studio`)
    /// directly inside the 680 × 440 Result Sheet.
    func openExtensionStudio(
        target: ExtensionStudioTarget = .globalCommand,
        contextFile: URL? = nil,
        contextBundleID: String? = nil,
        upgradePackID: String? = nil,
        packStudioMode: ExtensionStudioPackMode? = nil
    ) {
        let contextBundle = contextBundleID ?? (isGlobalScope ? nil : appBundleID)
        if isInFileSubmode {
            _ = leaveFileSubmode()
        }
        let configured = ExtensionStudioModel.shared.configure(
            initialTarget: target,
            contextFile: contextFile,
            bundleID: contextBundle,
            upgradePackID: upgradePackID,
            packStudioMode: packStudioMode
        )
        if !configured {
            let alert = NSAlert()
            alert.messageText = "Keep editing your current draft?"
            alert.informativeText = "Opening another item will replace the unsaved Studio draft."
            alert.addButton(withTitle: "Keep Editing")
            alert.addButton(withTitle: "Discard and Open")
            guard alert.runModal() == .alertSecondButtonReturn else { return }
            ExtensionStudioModel.shared.discardDraft()
            ExtensionStudioModel.shared.configure(
                initialTarget: target, contextFile: contextFile, bundleID: contextBundle,
                upgradePackID: upgradePackID, packStudioMode: packStudioMode)
        }
        let cmd = SystemCommandsRegistry.shared.commands.first(where: { $0.isStudioBoard })
            ?? SystemCommand(
                name: "Create Extension",
                icon: "wand.and.stars",
                keywords: ["provider:studio"],
                scriptType: "applescript",
                script: "return",
                description: "Create Global Commands, Selection Extensions, App Plugins & Notch Actions with AI"
            )
        scopeIntoCommand(cmd)
    }

    func scopeIntoCommand(_ command: SystemCommand) {
        scopedExtension = nil
        scopedPlugin = nil
        scopedV3Command = nil
        scopedCommand = command
        returnsToGlobalScope = true
        adoptScope(name: command.name, bundleID: "syscmd://\(command.id.uuidString)")
        rows = []
        updateMenuMatches()
        updateGlobalTyping(for: "")
        syncListPhase()
        touch()
    }

    /// The corner is inside a command-line tool's scope.
    var isCLIScope: Bool { appBundleID.hasPrefix("cli://") }

    /// The tool this scope runs, without the `cli://`.
    var cliCommand: String {
        isCLIScope ? String(appBundleID.dropFirst("cli://".count)) : ""
    }

    /// Step into a CLI tool. The dock scopes to `cli://<tool>` for this, so the corner uses
    /// the same identity — one scope, described the same way in both surfaces.
    func scopeIntoCLI(command: String, displayName: String) {
        scopeIntoApp(name: displayName.isEmpty ? command : displayName, bundleID: "cli://\(command)")
    }

    /// The subcommands this tool is known to take, filtered by what has been typed. Read
    /// from the package the app already scanned — no help text is run to find them.
    func cliSubcommandRows(for typed: String) -> [AppChatRow] {
        guard let package = TerminalPackageManager.shared.packages.first(where: {
            $0.command == cliCommand
        }) else { return [] }

        let words = package.subcommands + package.usageExamples
        let query = DockTextMatch.normalized(typed)
        let matches = query.isEmpty
            ? words
            : words.filter { DockTextMatch.normalized($0).contains(query) }
        return Array(matches.prefix(Self.menuRowLimit)).map { AppChatRow.cliSuggestion($0) }
    }

    /// Ask this tool something, through the pipeline that already knows how.
    ///
    /// The dock's CLI scope is a chat with the tool: it works out what to run, asks for
    /// approval when the command deserves one, and shows the steps. Running the binary
    /// directly from here was a second, quieter path to the same machine — no approval, no
    /// reasoning, and no way for the two surfaces to agree. This hands the question to the
    /// same pipeline with the same `cli://` scope, so the corner behaves like the dock
    /// because it *is* the dock's behaviour.
    /// A hand scroll took the highlighted row out of view: it moves to the nearest row in
    /// view (owner 2026-10-17). `slots` is how many row-high slots show; a section header
    /// takes one above its row.
    func keepFocusInView(topItemID: String?, slots: Int) {
        guard let focused = focusedMenuIndex, let topItemID,
            let top = rows.firstIndex(where: { $0.id == topItemID })
        else { return }
        let headers = globalSectionHeaders
        var used = 0
        var last = top
        for index in top..<rows.count {
            used += headers[index] == nil ? 1 : 2
            if used > slots { break }
            last = index
        }
        if focused < top { focusedMenuIndex = top } else if focused > last { focusedMenuIndex = last }
    }

    /// "Show N more": the section opens in place, the field keeps its words, and the
    /// highlight lands on the first row that was hidden — where "Show N more" stood.
    func showAllOfSection(_ section: String, at index: Int?) {
        expandedGlobalSections.insert(section)
        updateMenuMatches()
        // A beat later: the refresh cleared the highlight and setting it back in the same
        // turn reads as no change, so the list never scrolled to the row.
        DispatchQueue.main.async { [weak self] in
            guard let self, let index, self.rows.indices.contains(index) else { return }
            self.focusedMenuIndex = index
        }
        // Return ends the field's editing and its focus coming back selects all its words —
        // after the turns `FieldCaret` waits for — so the caret goes back a moment later.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            FieldCaret.collapseSelectionToEndAfterFocus()
        }
        touch()
    }

    /// Elevates pinned actions for the underlying frontmost app into a `★ Pinned for <App>`
    /// section with a +300 score boost and numbered shortcuts (`⌘1`, `⌘2`, `⌘3`).
    func elevatedFrontmostPinRows(for typed: String) -> [AppChatRow] {
        guard let frontApp = AppDelegate.shared?.previousFrontmostApp,
            !frontApp.isTerminated,
            let bundleID = frontApp.bundleIdentifier,
            !bundleID.isEmpty
        else { return [] }
        let pins = dockPins.pins(forApp: bundleID)
        guard !pins.isEmpty else { return [] }
        let appTitle = frontApp.localizedName ?? "App"
        let trimmed = typed.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let matching = trimmed.isEmpty
            ? Array(pins.prefix(3))
            : pins.filter { $0.title.lowercased().contains(trimmed) }
        guard !matching.isEmpty else { return [] }
        let sectionTitle = GlobalResultSection.pinnedSectionTitle(forApp: appTitle)
        return matching.enumerated().map { index, pin in
            var pill = DockPill(
                id: "pinned-global-\(pin.id.uuidString)",
                name: pin.title,
                icon: appPinSymbol(pin) ?? pin.kind.fallbackSymbol,
                badge: "\(appTitle) Pin",
                execute: { [weak self] in self?.openAppPin(pin) }
            )
            pill.sourceBundleId = bundleID
            pill.sourceAppName = appTitle
            pill.resultSection = sectionTitle
            pill.rankingScore = Double(300 + max(0, 10 - index))
            if index < 3 {
                pill.keyboardShortcutLabel = "⌘\(index + 1)"
            }
            return AppChatRow.dock(pill)
        }
    }

    /// The fallback "Ask AI: …" row: the words go to the AI as a question, as Return does
    /// in a scope that asks (#258 G3). Running the row emptied the field first.
    func askFromGlobal(_ question: String) {
        let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        query = ""
        attachments = []
        focusedMenuIndex = nil
        CornerDockController.shared.chatPresentation.showGeneral(seeding: trimmed)
    }

    /// Dual AI fallback (`⌥↵`): switches from Global Context into the underlying frontmost
    /// app's App Pet and submits the question with full app context & `.doraxpack` skills.
    func askFrontmostPetFromGlobal(_ question: String) {
        let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let target = AppDelegate.shared?.frontmostChatTarget(), !target.bundleID.isEmpty {
            CornerDockController.shared.chatPresentation.showFrontmostApp(target: target)
        }
        query = trimmed
        _ = submit()
    }

    func runCLICommand() {
        guard isCLIScope else { return }
        submit()
    }

    /// The Finder scope searches the disk rather than Finder's menus — the question there
    /// is about files, which is why the user carved it out of the snapshot behaviour.
    ///
    /// True whenever the field is about Finder, not only when Finder was scoped into from
    /// Global Context: opening the corner directly on the Desktop (or any Finder window)
    /// is the plain, more common way to end up here, and it fell through to the generic
    /// menu-command ranker instead — the same file search dock always gives Finder, shown
    /// only for the less common of the two paths into it.
    var isFinderScope: Bool {
        appBundleID == "com.apple.finder"
    }

    /// Finder walking a folder: the list is that folder's entries. Otherwise Finder — in
    /// front or stepped into from Global — is its own Context Dock (owner 2026-10-09).
    var isFinderFileSearch: Bool {
        isFinderScope && !finderBrowseStack.isEmpty
    }

    /// Finder not in front (stepped into from Global) or walking a folder: its live menus
    /// are not read — the cached ones stand (see `loadMenuItems`).
    var finderSkipsLiveMenus: Bool {
        isFinderScope && (returnsToGlobalScope || !finderBrowseStack.isEmpty)
    }

    /// Finder's list opens under an "Ask AI" row once something is typed: Return asks, ↓
    /// chooses a file or command (owner 2026-10-09).
    var showsAskAIRow: Bool {
        isFinderScope && finderBrowseStack.isEmpty && slashAppFilter == nil
            && !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: "/" jumps to an app (owner 2026-10-10)

    /// What follows a leading "/" in Global or an app's Context Dock, or nil when the field
    /// is not an app jump. A space ends it: "/mes what's new" is a sentence, not a jump —
    /// General Chat's own "/" reads it the same way.
    var slashAppFilter: String? {
        guard isGlobalScope || isAppContextDock, query.hasPrefix("/") else { return nil }
        let rest = query.dropFirst()
        guard !rest.contains(" "), !rest.contains("/") else { return nil }
        return rest.lowercased()
    }

    /// How many rows a "/" offers. The list scrolls; this bounds the ranking.
    static let slashAppLimit = 16

    /// What a "/" offers, by name: the running apps, then the CLI tools and Global Commands
    /// the user added (owner 2026-10-10: "add user added CLI scopes, global commands too"),
    /// then installed apps. The scope being jumped from is left out.
    static func slashAppRows(filter: String, excluding bundleID: String) -> [AppChatRow] {
        let entries = ChatAppDirectory.matching(filter, limit: 60)
            .filter { bundleID.isEmpty || $0.bundleId != bundleID }
        return composeSlashRows(
            apps: entries, scopes: slashScopeRows(filter: filter), limit: slashAppLimit)
    }

    /// Running apps, then the tools and commands, then installed apps — each group in its
    /// own match order.
    nonisolated static func composeSlashRows(
        apps: [ChatAppEntry], scopes: [AppChatRow], limit: Int
    ) -> [AppChatRow] {
        let running = apps.filter(\.isRunning).map(AppChatRow.app)
        let installed = apps.filter { !$0.isRunning }.map(AppChatRow.app)
        return Array((running + scopes + installed).prefix(limit))
    }

    /// The CLI tools and Global Commands a "/" can step into, as the Global rows the index
    /// already holds for them — the same filters (user-added tools, enabled commands, none a
    /// plugin replaced), and the same step-in when one is taken.
    static func slashScopeRows(filter: String) -> [AppChatRow] {
        let tools = TerminalPackageManager.shared
        var candidates: [(name: String, alias: String, id: String)] = tools.packages
            .filter { $0.isEnabled && tools.isUserAddedGlobalScope($0) }
            .map { (name: $0.name.isEmpty ? $0.command : $0.name, alias: $0.command,
                id: "cli://\($0.command)") }
        candidates += SystemCommandsRegistry.shared.commands
            .filter(\.isEnabled)
            .map { (name: $0.name, alias: $0.name, id: "syscmd://\($0.id.uuidString)") }
        let needle = filter.lowercased()
        let ranked = candidates.enumerated().compactMap { index, item -> (Int, Int, String)? in
            let name = item.name.lowercased()
            let alias = item.alias.lowercased()
            if needle.isEmpty || name.hasPrefix(needle) || alias.hasPrefix(needle) {
                return (0, index, item.id)
            }
            if name.contains(needle) || alias.contains(needle) { return (1, index, item.id) }
            return nil
        }
        return ranked.sorted { ($0.0, $0.1) < ($1.0, $1.1) }
            .compactMap { GlobalSearchService.shared.document(withID: $0.2) }
            .map(AppChatRow.global)
    }


    /// The disk's files matching what is typed, after Finder's own rows — asked only when
    /// the front window has none. Async (Spotlight); the generation guard drops a search
    /// a later keystroke overtook. Empty `typed` only cancels the one in flight.
    func appendFinderDiskMatches(for typed: String) {
        finderSearchGeneration &+= 1
        guard !typed.isEmpty else { return }
        let generation = finderSearchGeneration
        let searchDirs = FileSearchService.boundedRoots(
            useCustom: AppSettings.shared.useCustomSearchDirectories,
            customDirectories: AppSettings.shared.searchDirectories.map(\.path)
        )
        guard !searchDirs.isEmpty else { return }
        Task { @MainActor [weak self] in
            let paths = await DockCore.spotlightSearchPaths(
                predicate: NSPredicate(format: "kMDItemFSName LIKE[cd] %@", "*\(typed)*"),
                inDirectories: searchDirs,
                sortByLastUsed: true,
                limit: Self.menuRowLimit)
            guard let self, self.finderSearchGeneration == generation, self.isFinderScope,
                !self.isFinderFileSearch
            else { return }
            let shown = Set(self.rows.map(\.id))
            let found = paths.map { AppChatRow.file(URL(fileURLWithPath: $0)) }
                .filter { !shown.contains($0.id) }
            guard !found.isEmpty else { return }
            let focusedID = self.focusedRow?.id
            self.rows += found
            self.focusedMenuIndex = focusedID.flatMap { id in self.rows.firstIndex { $0.id == id } }
            self.syncListPhase()
        }
    }

    /// The folder being walked, filtered by what is typed.
    func updateFinderResults(for typed: String) {
        guard isFinderScope else { return }
        rows = finderBrowseStack.last.map {
            Self.folderListing($0, matching: typed).map(AppChatRow.file)
        } ?? []
        focusedMenuIndex = rows.isEmpty ? nil : 0
        syncListPhase()
    }

    // MARK: Finder in front (owner 2026-10-08)

    /// The front Finder folder's entries for Finder's Context Dock. The folder is read again
    /// when the last read is a few seconds old; the rows land with the next refresh.
    /// Finder is showing the Desktop alone: its front folder is the Desktop, which is what
    /// `FinderFrontFolder` reads when no Finder window is open.
    /// Asked of the screen, as the Dock asks it: Finder's own window count includes windows
    /// on other Spaces, which kept the Desktop showing Finder's menus (owner 2026-10-14).
    var finderShowsDesktopOnly: Bool { !finderHasWindowOnScreen() }

    func finderFrontFolderRows(matching typed: String) -> [AppChatRow] {
        if Date().timeIntervalSince(finderFolderReadAt) > 2 {
            finderFolderReadAt = Date()
            let read = readFinderFrontFolder
            Task { @MainActor [weak self] in
                let folder = await read()
                guard let self, self.isFinderScope, !self.isFinderFileSearch,
                    folder != self.finderFrontFolder
                else { return }
                self.finderFrontFolder = folder
                self.updateMenuMatches()
            }
        }
        guard let folder = finderShowsDesktopOnly ? FinderFrontFolder.desktop : finderFrontFolder
        else { return [] }
        // Every match in the front folder — the Desktop included — not the first eight: a
        // cap cut most of the Desktop's files and folders from a one-letter search (owner
        // 2026-10-12).
        return Self.folderListing(folder, matching: typed)
            .prefix(Self.folderListingLimit).map(AppChatRow.file)
    }

    // MARK: Finder folders (C11, B3)

    /// How many entries one folder shows. The card scrolls; this only bounds the read.
    static let folderListingLimit = 200

    /// → on a highlighted folder in the Finder scope: step into it. The field empties and
    /// lists the folder; typing filters it; Backspace on the empty field climbs back out.
    @discardableResult
    func enterFocusedFolder() -> Bool {
        let folderURL: URL? = {
            switch focusedRow {
            case .file(let url): return url
            case .dock(let pill):
                return pill.resolvedURL ?? pill.previewPath.map { URL(fileURLWithPath: $0) }
            case .global(let doc):
                return doc.filePath.map { URL(fileURLWithPath: $0) }
            default: return nil
            }
        }()
        guard let url = folderURL else { return false }
        return enterFolder(url)
    }

    @discardableResult
    func enterFolder(_ url: URL) -> Bool {
        guard Self.isFolder(url) else { return false }
        if isInFileSubmode { _ = leaveFileSubmode() }
        if CornerDockController.shared.selection.isEmbeddedInSidePanel {
            CornerDockController.shared.selection.dismiss()
        }
        if isFinderScope {
            finderBrowseStack.append(url)
            query = ""
            updateFinderResults(for: "")
            touch()
            return true
        }
        if isGlobalScope {
            savedGlobalFolderOrigin = (query: query, focusedID: focusedRow?.id)
            returnsToGlobalScope = true
            clearScopedPanel()
            adoptScope(
                name: "Finder", bundleID: "com.apple.finder",
                suggestions: [], summary: "")
            finderBrowseStack = [url]
            _ = leaveSelectionScope()
            Self.changeScope(app: "Finder", bundleID: "com.apple.finder")
            DockEngine.shared.core.globalContextActivation = .manual
            query = ""
            updateFinderResults(for: "")
            updateGlobalTyping(for: "")
            syncListPhase()
            touch()
            return true
        }
        return false
    }

    /// Backspace or ← on an empty field inside a folder: up one level, and past the outermost
    /// folder back to the search the walk started from.
    @discardableResult
    func leaveFinderFolder() -> Bool {
        guard !finderBrowseStack.isEmpty else { return false }
        if isInFileSubmode { _ = leaveFileSubmode() }
        if CornerDockController.shared.selection.isEmbeddedInSidePanel {
            CornerDockController.shared.selection.dismiss()
        }
        let exitedFolder = finderBrowseStack.removeLast()
        query = ""
        if !finderBrowseStack.isEmpty {
            updateFinderResults(for: "")
            let exitedPath = exitedFolder.resolvingSymlinksInPath().path
            if let idx = rows.firstIndex(where: {
                if case .file(let u) = $0 { return u.resolvingSymlinksInPath().path == exitedPath }
                return false
            }) {
                focusedMenuIndex = idx
            }
            touch()
            return true
        }
        if let origin = savedGlobalFolderOrigin {
            savedGlobalFolderOrigin = nil
            _ = leaveScopeForGlobal()
            if !origin.query.isEmpty {
                query = origin.query
                updateMenuMatches()
                if let focusedID = origin.focusedID,
                    let idx = rows.firstIndex(where: { $0.id == focusedID })
                {
                    focusedMenuIndex = idx
                } else if !rows.isEmpty {
                    focusedMenuIndex = 0
                }
                set(.suggesting)
            } else {
                populateEmptyGlobalContextBoard()
                if let focusedID = origin.focusedID,
                    let idx = rows.firstIndex(where: { $0.id == focusedID })
                {
                    focusedMenuIndex = idx
                }
                set(.suggesting)
            }
            touch()
            return true
        }
        focusedMenuIndex = nil
        // Past the top: back to what the scope lists — a file search, or Finder's menus
        // when Finder is the app in front.
        updateMenuMatches()
        touch()
        return true
    }

    /// The folder being walked, from the disk down — the board's path pills, as Finder's own
    /// path bar shows it (owner 2026-10-09). Empty when no folder is being walked.
    var finderPathTrail: [URL] {
        guard isFinderScope, let folder = finderBrowseStack.last else { return [] }
        return Self.pathTrail(folder)
    }

    /// Every folder from the disk's root to `folder`, root first.
    nonisolated static func pathTrail(_ folder: URL) -> [URL] {
        var current = URL(fileURLWithPath: "/", isDirectory: true)
        var trail = [current]
        for component in folder.standardizedFileURL.pathComponents.dropFirst() {
            current.appendPathComponent(component, isDirectory: true)
            trail.append(current)
        }
        return trail
    }

    /// A path pill: the walk goes to that folder — back up the steps already taken when it is
    /// one of them, else straight to it (Backspace then climbs out to Finder's list).
    func openFinderPathPill(_ url: URL) {
        guard isFinderScope, !finderBrowseStack.isEmpty else { return }
        let path = url.standardizedFileURL.path
        if let index = finderBrowseStack.firstIndex(where: { $0.standardizedFileURL.path == path }) {
            finderBrowseStack = Array(finderBrowseStack.prefix(through: index))
        } else {
            finderBrowseStack = [url]
        }
        query = ""
        focusedMenuIndex = nil
        updateFinderResults(for: "")
        touch()
    }

    nonisolated static func isFolder(_ url: URL) -> Bool {
        guard !isPackage(url) else { return false }
        return (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }

    /// An app or other bundle is a file to the user, not a folder to walk into.
    private nonisolated static func isPackage(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isPackageKey]).isPackage) == true
    }

    /// A folder's visible entries, folders first, then by name as Finder sorts them;
    /// filtered by what is typed when anything is.
    nonisolated static func folderListing(_ folder: URL, matching typed: String) -> [URL] {
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey],
            options: [.skipsHiddenFiles])) ?? []
        let filter = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        return entries
            .filter { filter.isEmpty || $0.lastPathComponent.localizedCaseInsensitiveContains(filter) }
            .sorted { lhs, rhs in
                let (l, r) = (isFolder(lhs), isFolder(rhs))
                if l != r { return l }
                return lhs.lastPathComponent.localizedStandardCompare(rhs.lastPathComponent)
                    == .orderedAscending
            }
            .prefix(folderListingLimit)
            .map { $0 }
    }

    // MARK: Finder's front folder (D7)

    /// Attaches the folder Finder's front window shows, as the Dock's "add this folder"
    /// does, so the next question is about it. Read when chosen — it is an AppleScript
    /// round trip — never while a menu is drawn.
    @discardableResult
    func attachFrontFinderFolder(
        read: () -> String? = { ContextDetector.shared.getCurrentFinderDirectory() }
    ) -> Bool {
        guard isFinderScope, let folder = Self.finderFolderToAttach(path: read()) else {
            AppToast.show("No Finder window is open", icon: "folder.badge.questionmark", duration: 3)
            return false
        }
        guard !attachments.contains(folder) else { return false }
        attach(folder)
        return true
    }

    /// Pure: the folder a Finder path names, or nil when it is empty or not a folder.
    nonisolated static func finderFolderToAttach(path: String?) -> URL? {
        let trimmed = path?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty else { return nil }
        let url = URL(fileURLWithPath: trimmed).standardizedFileURL
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
            isDirectory.boolValue
        else { return nil }
        return url
    }

    // MARK: Backspace on an empty field, ⌘R

    /// Backspace on an empty field, by the Dock's ladder (DockKeyRules.emptyBackspace): a
    /// folder, then the in-place Selection Scope, then the app chat, then a scope entered from
    /// Global. Returns false when there is nothing to step out of.
    @discardableResult
    func applyEmptyBackspace() -> Bool {
        guard query.isEmpty else { return false }
        switch DockKeyRules.emptyBackspace(
            browsingFolder: isFinderScope && !finderBrowseStack.isEmpty,
            selectionScope: isShowingSelectionScope,
            chatOpen: phase == .chat,
            scopedFromGlobal: returnsToGlobalScope)
        {
        case .leaveFolder: return leaveFinderFolder()
        case .leaveSelectionAndClose:
            _ = leaveSelectionScope()
            dismiss()
            return true
        // The chat is put away, not ended: a turn keeps running and the field's ⌃ (or ↑)
        // brings it back (owner 2026-10-16).
        case .leaveChat: return hideConversation()
        case .leaveScope: return leaveScopeForGlobal()
        case .pass: return false
        }
    }

    /// ⌘R (C12): read the app's live menus again — for a menu that changed since the scope
    /// opened (a document opened, a tab moved). Global Context has no one app to read.
    @discardableResult
    func refreshLiveMenus() -> Bool {
        // A Finder file search has no menus of its own to refresh.
        guard DockKeyRules.rereadsMenus(
            appBundleID: appBundleID, isGlobalScope: isGlobalScope, isCLIScope: isCLIScope,
            isFinder: finderSkipsLiveMenus)
        else { return false }
        if let app = NSWorkspace.shared.runningApplications.first(where: {
            $0.bundleIdentifier == appBundleID && !$0.isTerminated
        }) {
            AXMenuReader.shared.rereadMenus(for: app.processIdentifier)
        }
        loadMenuItems()
        touch()
        return true
    }

    /// This scope shows the app's window rather than its commands. Off (owner 2026-10-07:
    /// "for other apps don't show a preview window, just the running apps"): an app's scope
    /// shows its commands, with the running apps standing beside the field.
    var showsWindowSnapshot: Bool { false }

    /// A running app stepped into from Global, Finder included (not a CLI tool or a command): it rests
    /// as that app's own Context Dock — the field alone with the ⚙ chip, no sheet of its
    /// actions — and Return on the empty field brings the app forward (owner 2026-10-07).
    var isAppStepIn: Bool {
        returnsToGlobalScope && !appBundleID.isEmpty
            && !isCLIScope && !showsExtensionPanel
    }

    /// The app this field was stepped into from Global quit: there is nothing left to ask it,
    /// so the field goes back where it came from (owner 2026-10-14). False when the quit app
    /// is not this scope's, or the scope follows the front app instead.
    @discardableResult
    func scopedAppQuit(_ bundleID: String) -> Bool {
        guard returnsToGlobalScope, appBundleID == bundleID, leaveScopeForGlobal() else { return false }
        // The words that found the app found something that is gone: Global opens empty,
        // not on them selected.
        query = ""
        updateMenuMatches()
        return true
    }

    /// Leave a scope entered from Global and go back to it.
    @discardableResult
    func leaveScopeForGlobal() -> Bool {
        guard returnsToGlobalScope else { return false }
        returnsToGlobalScope = false
        scopedExtension = nil
        scopedPlugin = nil
        scopedCommand = nil
        panelConversation = []
        summonGlobalContext()
        onLeaveScopeForGlobal?()
        return true
    }

    /// Clicking one of the match pills opens that app, the way it does in the dock.
    /// Typing a running app's name while scoped to a different one, resolved through the
    /// same fast index that already drives Global Context's own top match and ghost text —
    /// so "safari" finds Safari here for the same reason it finds Safari there.
    ///
    /// Deliberately running apps only, not every installed one: the dock's own version of
    /// this is a *switch*, not a launch, and offering to launch something over a
    /// half-typed word this app scope's own commands might also match is a worse guess
    /// than just not offering it.
    private func runningAppSwitchRow(for query: String) -> AppChatRow? {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return nil }

        // Dock's own version of this (`buildContextDockApplicationSwitchPills`) is a
        // dedicated pass over the running apps themselves, not a lookup into its general
        // search index — so "mes" reliably finds Messages whether or not something else
        // in that broader index would have outscored it. Matched here the same way: name
        // match, tiered so a name that starts with what was typed always beats one that
        // merely contains it, over the running apps directly.
        let candidates = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular
                && !$0.isTerminated
                && $0.bundleIdentifier != appBundleID
                && $0.bundleIdentifier != Bundle.main.bundleIdentifier
        }
        func matchTier(_ app: NSRunningApplication) -> Int? {
            guard let name = app.localizedName?.lowercased(), !name.isEmpty else { return nil }
            if name.hasPrefix(q) { return 0 }
            if name.split(separator: " ").contains(where: { $0.hasPrefix(q) }) { return 1 }
            if name.contains(q) { return 2 }
            return nil
        }
        var scored: [(app: NSRunningApplication, tier: Int)] = []
        for app in candidates {
            guard let tier = matchTier(app) else { continue }
            scored.append((app, tier))
        }
        guard let best = scored.min(by: { $0.tier < $1.tier }),
            let bundleID = best.app.bundleIdentifier
        else { return nil }
        let running = best.app
        let name = running.localizedName ?? bundleID

        var pill = DockPill(
            id: "corner-app-switch-\(bundleID)",
            name: name,
            icon: "app",
            badge: "Switch",
            execute: { [weak self] in
                running.activate()
                self?.onAppLaunchedFromGlobalContext?(name, bundleID)
            }
        )
        pill.menuItemImage = running.icon
        pill.sourceAppName = name
        pill.sourceBundleId = bundleID
        pill.rankingKind = "appSwitch"
        pill.trackingIdentifier = "corner-app-switch:\(bundleID)"
        pill.searchTerms = [name, bundleID, "switch"]
        return .dock(pill)
    }

    func openGlobalMatchIcon(_ icon: MatchDockIcon) {
        if isTabIcon(icon.id) {
            openTabIcon(icon)
            return
        }
        touch()
        if icon.id == Self.clipboardPillID {
            ClipboardPanelController.shared.show()
            return
        }
        if icon.id.hasPrefix(Self.minimizedPillPrefix) {
            MinimizedPanelRegistry.shared.restore(
                String(icon.id.dropFirst(Self.minimizedPillPrefix.count)))
            return
        }
        // An app pill scopes the field into that app rather than launching or activating it:
        // clicking a running-app icon selects its Pet inside the Dock (#338).
        guard let bundleID = icon.bundleID, !bundleID.isEmpty else { return }
        if isGlobalScope || icon.isRunning || NSWorkspace.shared.runningApplications.contains(where: {
            $0.bundleIdentifier == bundleID && !$0.isTerminated
        }) {
            if expandFromDock(seeding: nil) {
                CornerDockController.shared.requestComposerFocus()
            }
            scopeIntoApp(name: icon.title, bundleID: bundleID)
            return
        }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        else { return }
        NSWorkspace.shared.openApplication(
            at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    /// The file a row stands for, when it stands for one: an app bundle, a folder, a
    /// document. Quick Look needs a path, and rows that have none simply do not preview.
    func previewPath(for row: AppChatRow) -> String? {
        switch row {
        case .dock(let pill): return pill.previewPath ?? pill.quickLookURL?.path
        case .file(let url): return url.path
        case .global(let doc):
            if let path = doc.filePath, !path.isEmpty { return path }
            switch doc.action {
            case .launchPath(let path): return path
            case .launchBundleId(_, let path): return path
            case .activatePID(_, _, let path): return path
            default: return nil
            }
        case .command, .action, .cliSuggestion, .app: return nil
        }
    }

    /// Space previews the focused row, the way it does in the dock — but only once the user
    /// has arrowed into the list. With the caret still in the field, space is a space.
    @discardableResult
    func previewFocusedRow() -> Bool {
        let path = focusedRow.flatMap(previewPath(for:))
        guard DockKeyRules.spacePreviews(
            hasFocusedRow: focusedMenuIndex != nil && focusedRow != nil,
            rowHasPreview: path != nil, command: false),
            let path
        else { return false }
        FileQuickLookPanel.shared.toggle(path: path)
        touch()
        return true
    }

    /// The icon of whatever the field is pointing at — the focused row, or the first one.
    var leadingResultIcon: NSImage? {
        let row = focusedRow ?? rows.first
        switch row {
        case .dock(let pill):
            // A menu command with no image of its own shows its app, as the foot does — not ⌘.
            if let url = pill.resolvedURL {
                if url.isFileURL {
                    return FileThumbnailCache.shared.thumbnail(for: url.path, size: 56) { [weak self] in
                        self?.objectWillChange.send()
                    } ?? pill.menuItemImage ?? NSWorkspace.shared.icon(forFile: url.path)
                }
                if let fav = FaviconStore.shared.icon(for: url) { return fav }
            }
            return pill.menuItemImage ?? boardFoot.icon
        case .file(let url):
            return FileThumbnailCache.shared.thumbnail(for: url.path, size: 56) { [weak self] in
                self?.objectWillChange.send()
            } ?? NSWorkspace.shared.icon(forFile: url.path)
        case .global(let doc):
            if let path = doc.filePath, !path.isEmpty, !path.hasSuffix(".app") {
                return FileThumbnailCache.shared.thumbnail(for: path, size: 56) { [weak self] in
                    self?.objectWillChange.send()
                } ?? doc.icon ?? NSWorkspace.shared.icon(forFile: path)
            }
            return doc.icon
        case .app(let entry): return entry.icon
        default: return nil
        }
    }

    /// Right arrow takes the ghost, the way a shell completes a path: with something typed
    /// and a completion showing, → fills it in rather than walking scopes. Returns false
    /// when there is no ghost, so the key keeps its other meanings.
    @discardableResult
    func acceptGhostCompletion() -> Bool {
        let ghost = globalGhostCompletion
        if !ghost.isEmpty {
            query += ghost
            queryChanged()
            return true
        }
        // Unified ghost text (app scope): accept prefix-match ghosts, not conversational ones.
        if let unified = ghostText, !unified.isEmpty,
           queryIntent != .conversational, queryIntent != .webResearch
        {
            query += unified
            queryChanged()
            return true
        }
        return false
    }

    /// What the rest of the row the field points at would be, if the user accepted it: the
    /// ghost the dock shows after what they have typed. The row arrowed to, once there is
    /// one — the same row the trailing icon shows (owner 2026-11-11: the icon followed the
    /// arrows and the ghost stayed on the top match). A focused row whose title does not
    /// start with what is typed has no ghost, rather than the top match's.
    var globalGhostCompletion: String {
        guard isGlobalScope else { return "" }
        let title: String
        if let focused = focusedRow {
            title = focused.title
        } else if let first = rows.first {
            title = first.title
        } else if let top = globalTopMatch {
            title = top.title
        } else {
            return ""
        }
        let typed = query
        guard !typed.isEmpty, title.count > typed.count,
            title.lowercased().hasPrefix(typed.lowercased())
        else { return "" }
        return String(title.dropFirst(typed.count))
    }

    /// The list has something to show.
    var isBrowsingMenus: Bool { !rows.isEmpty }

    /// What the card's height is computed from. Falls back to the handed-in suggestions
    /// for an app with no adapter and no cached menus — otherwise the surface would open
    /// on an empty card.
    /// Global's section headers by the row they stand over (#258 G1); empty elsewhere.
    var globalSectionHeaders: [Int: String] {
        if isGlobalScope || scopedCommand?.isWindowsBoard == true {
            guard let top = globalTopHitID, rows.first?.id == top else {
                return GlobalResultSection.headers(for: rows)
            }
            // The Top Hit stands alone; the rest keep their sections, the first one included.
            var headers = [0: GlobalQuery.topHitSection]
            for (index, title) in GlobalResultSection.headers(for: Array(rows.dropFirst())) {
                headers[index + 1] = title
            }
            return headers
        }
        // An app's Context Dock: headers once something is typed and the answer has more
        // than one kind — one kind is the whole answer, and the opening list keeps its
        // summary line (#258 G4).
        guard !isCLIScope, !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return [:] }
        let headers = GlobalResultSection.headers(for: rows)
        return headers.count > 1 ? headers : [:]
    }

    var listRowCount: Int {
        // Global's section headers take a row's slot each — and the sheet never ends on a
        // header with its rows below the edge (owner 2026-10-17: "Fallbacks" stood alone).
        let headers = globalSectionHeaders
        if !headers.isEmpty {
            var slots: [Bool] = []  // true: a header
            for index in rows.indices {
                if headers[index] != nil { slots.append(true) }
                slots.append(false)
            }
            let slotLimit = ((isGlobalScope && headers.count >= 3) || scopedCommand?.isWindowsBoard == true)
                ? Self.globalVisibleSlotLimit
                : Self.menuRowLimit
            var count = min(slots.count, slotLimit)
            if count > 1, slots[count - 1] { count -= 1 }
            return count
        }
        if isFinderFileSearch {
            return rows.isEmpty ? 2 : min(rows.count, Self.menuRowLimit)
        }
        // Siri fallback rows (Ask AI, Search Web, Search in Finder) when query has no matching rows
        if rows.isEmpty, !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return 3
        }
        // A scope stepped into from Global answers with what was asked for — files in
        // Finder, a window elsewhere. Falling back to that app's menu list there filled the
        // board with "About Finder" and "AirDrop", which is not what the user came for.
        if showsAskAIRow { return rows.isEmpty ? 0 : min(rows.count + 1, Self.menuRowLimit) }
        if returnsToGlobalScope { return min(rows.count, Self.menuRowLimit) }
        return min(rows.isEmpty ? suggestions.count : rows.count, Self.menuRowLimit)
    }

    /// The row the user has arrowed to. Nil until they do, which is what lets Enter mean
    /// "ask this question" by default.
    var focusedRow: AppChatRow? {
        guard let index = focusedMenuIndex, rows.indices.contains(index) else { return nil }
        return rows[index]
    }

    // MARK: - Keyboard

    /// Arrow keys walk the commands. They are only claimed while commands are on screen —
    /// the corner's surfaces share one key monitor, so an unclaimed arrow must fall through
    /// to whatever else is up.
    /// Arrow keys walk the rows, and the first press is what chooses one at all.
    @discardableResult
    func moveMenuFocus(by delta: Int) -> Bool {
        guard isBrowsingMenus else { return false }
        // The list closed back to just the field after a few seconds of nobody looking at
        // it, the same way the dock's own results sheet is never open until the arrow
        // keys ask for it. Reaching for it now is exactly that ask.
        if phase == .prompt {
            set(.suggesting)
            if isGlobalScope, query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                rows.isEmpty
            {
                populateEmptyGlobalContextBoard()
            }
        }
        if rows.isEmpty, !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            focusedMenuIndex = DockKeyRules.listArrow(down: delta > 0, focused: focusedMenuIndex, count: 3)
            arrowedIntoListSinceLastEdit = true
            touch()
            return true
        }
        // The first press opens the list on a row — down at the top, up at the bottom —
        // as the Dock's does (DockKeyRules.listArrow, C1); after that the arrows move.
        focusedMenuIndex = showsAskAIRow
            ? DockKeyRules.listArrowUnderAskRow(
                down: delta > 0, focused: focusedMenuIndex, count: rows.count)
            : DockKeyRules.listArrow(down: delta > 0, focused: focusedMenuIndex, count: rows.count)
        arrowedIntoListSinceLastEdit = true
        touch()
        return true
    }

    /// Take the row the arrows landed on — enter its scope, or run it.
    ///
    /// Tab and right arrow used to ignore the focused row entirely: Tab acted on the top
    /// match and right arrow completed the ghost, so arrowing down to a CLI tool and
    /// pressing either did nothing to that row. The row under the highlight is what the
    /// user is pointing at, and it wins over both.
    @discardableResult
    func enterFocusedRow() -> Bool {
        if rows.isEmpty, !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let index = focusedMenuIndex ?? 0
            if index == 0 {
                submit()
            } else if index == 1 {
                openWebSearch()
            } else {
                openFinderSearch()
            }
            return true
        }
        guard let row = focusedRow else { return false }
        run(row)
        return true
    }

    /// → on a focused row: step into it, never run it. The Dock's → is a way *in* — an app,
    /// a tool, a command's panel — and a caret key that could fire a one-shot row is how
    /// "Sleep" put the Mac to sleep from the corner (parity inventory D4). A row with nothing
    /// to step into leaves → to the field: ghost text, the caret, the scopes.
    @discardableResult
    func stepIntoFocusedRow() -> Bool {
        guard let row = focusedRow else { return false }
        switch row {
        case .cliSuggestion:
            // Fills the field, which is stepping into the subcommand, not running it.
            run(row)
            return true
        case .global(let doc):
            if Self.rightArrowStepsInto(doc.action)
                || Self.panelPlugin(for: doc, manifest: pluginManifestLookup) != nil
            {
                run(row)
                return true
            }
            if let app = Self.appToStepInto(doc) {
                focusedMenuIndex = nil
                // A closed app is launched into its Context Dock, not scoped while closed.
                AppResultActions.launchQuietly(app.bundleID)
                scopeIntoApp(name: app.name, bundleID: app.bundleID)
                return true
            }
            if enterFocusedFolder() { return true }
            if let path = doc.filePath, !path.isEmpty, !path.hasSuffix(".app") {
                return onStepIntoFile?(URL(fileURLWithPath: path)) ?? false
            }
            return false
        case .file(let url):
            // A folder in the Finder scope is stepped into, as the Dock's → does (C11); any
            // other file opens its Selection card (owner 2026-10-11).
            if enterFocusedFolder() { return true }
            return onStepIntoFile?(url) ?? false
        case .dock(let pill):
            if enterFocusedFolder() { return true }
            if let url = pill.resolvedURL ?? pill.previewPath.map({ URL(fileURLWithPath: $0) }),
                url.isFileURL, !url.path.hasSuffix(".app")
            {
                return onStepIntoFile?(url) ?? false
            }
            // A Dock row for a command, extension or tool: into it, like its `.global` twin.
            if let doc = Self.scopeDocument(for: pill, lookup: searchDocumentLookup, manifest: pluginManifestLookup) {
                focusedMenuIndex = nil
                run(.global(doc))
                return true
            }
            return false
        case .command, .action:
            return false
        case .app:
            run(row)
            return true
        }
    }

    /// The scope a Dock row stands for — a Global Command, a Global Extension, a CLI tool —
    /// found through its search document, or nil for every other row.
    nonisolated static func scopeDocument(
        for pill: DockPill,
        lookup: (String) -> GlobalSearchService.SearchDocument? = {
            GlobalSearchService.shared.document(withID: $0)
        },
        manifest: (String) -> PluginManifest? = { id in
            MainActor.assumeIsolated { PluginRegistry.shared.plugin(id: id)?.globalSearchManifest }
        }
    ) -> GlobalSearchService.SearchDocument? {
        guard let id = pill.searchDocumentID, let doc = lookup(id),
            rightArrowStepsInto(doc.action) || panelPlugin(for: doc, manifest: manifest) != nil
        else { return nil }
        return doc
    }

    /// Pure: whether ↑/↓ try the layer before the list — an empty field with nothing
    /// highlighted, in a layer of its own. A scope stepped into from Global (a command, a
    /// tool, a CLI, an app) is not a layer: its arrows are its list's, and ← or Esc is the
    /// way back. ↓ there used to swap the whole scope for the Context Dock (owner
    /// 2026-10-08: "when user presses down arrow it switches to context dock, why?").
    nonisolated static func layerKeyComesFirst(
        query: String, hasFocusedRow: Bool, steppedInFromGlobal: Bool = false
    ) -> Bool {
        query.isEmpty && !hasFocusedRow && !steppedInFromGlobal
    }

    /// Pure: the Global results → steps into by running — the ones whose "run" is opening
    /// a scope, not doing something.
    nonisolated static func rightArrowStepsInto(_ action: GlobalSearchService.ActionSpec) -> Bool {
        switch action {
        case .systemCommandScope, .userExtension, .cliScope: return true
        default: return false
        }
    }

    /// Pure: an app result, which → scopes into rather than launches.
    nonisolated static func appToStepInto(
        _ doc: GlobalSearchService.SearchDocument
    ) -> (name: String, bundleID: String)? {
        switch doc.action {
        case .launchBundleId(let bundleID, _), .activatePID(_, let bundleID, _):
            return bundleID.isEmpty ? nil : (doc.title, bundleID)
        default:
            return nil
        }
    }

    /// True when pressing Return without arrowing into the list should ask AI instead of
    /// running the top row (Finder's Ask AI row, or a natural-language question in an app Pet).
    var skipsTopRowOnBareReturn: Bool {
        showsAskAIRow || (!isGlobalScope && !isCLIScope && Self.isQuestionShapedQuery(query))
    }

    /// Whether Return in this scope runs the top matching row when nothing is arrowed to.
    /// Keeps App Pets consistent with what `AppChatListCard` highlights and `boardFoot`
    /// promises (e.g. typing "qui" / "min" runs Quit / Minimize instead of asking AI),
    /// while natural-language questions, Finder's Ask AI, attachments, and active chats ask AI.
    var returnRunsTopRow: Bool {
        if isSearchField { return true }
        guard phase != .chat, !skipsTopRowOnBareReturn, attachments.isEmpty, !rows.isEmpty else {
            return false
        }
        return !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static func isQuestionShapedQuery(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if trimmed.contains("?") { return true }
        let lower = trimmed.lowercased()
        let prefixes = [
            "what ", "which ", "who ", "when ", "where ", "why ", "how ",
            "is ", "are ", "was ", "were ", "do ", "does ", "did ",
            "can ", "could ", "would ", "should ", "tell ", "explain ",
            "describe ", "summarize ", "summarise ", "analyse ", "analyze ",
        ]
        return prefixes.contains { lower.hasPrefix($0) }
    }

    /// Runs whichever row the keyboard is on. Returns false when there is none, so Enter
    /// falls through to asking the question the user typed.
    @discardableResult
    func runFocusedRow() -> Bool {
        runReturnRow(runsTopRow: false)
    }

    /// ↩ on the list (C3): the highlighted row, else — in a search field — the top row, the
    /// one the leading icon previews. Returns false when ↩ is not the list's.
    @discardableResult
    func runReturnRow(runsTopRow: Bool) -> Bool {
        guard let index = DockKeyRules.returnRow(
            focused: focusedRow == nil ? nil : focusedMenuIndex,
            count: rows.count, runsTopRow: runsTopRow)
        else { return false }
        run(rows[index])
        return true
    }

    func run(_ row: AppChatRow) {
        // What was typed, and the row it was answered with, lead next time (S5).
        if !query.trimmingCharacters(in: .whitespaces).isEmpty {
            pickMemory.record(query: query, row: row, scope: pickScope)
        }
        // Taking a row is done with the list: most of these clear the field, and a list
        // left standing over a cleared field refills with everything the app can do.
        focusedMenuIndex = nil
        // A "/" jump lands on an empty field, whatever it stepped into.
        if slashAppFilter != nil { query = "" }
        switch row {
        case .dock(let pill):
            guard pill.isEnabled else { return }
            // A day of history fills the field with it, and the day's pages follow.
            if pill.rankingKind == GlobalQuery.historyDayKind {
                query = pill.menuItemName
                queryChanged()
                touch()
                return
            }
            if pill.rankingKind == GlobalResultSection.showMoreKind {
                showAllOfSection(pill.resultSection, at: rows.firstIndex { $0.id == "dock:" + pill.id })
                return
            }
            // A command, extension or tool from Global steps in, in this board — the Dock's
            // closure for it runs the command outright ("Sleep" slept the Mac from ↩) or
            // opens a window beside the Corner (task 7, inventory D4–D5).
            if let doc = Self.scopeDocument(for: pill, lookup: searchDocumentLookup, manifest: pluginManifestLookup) {
                run(.global(doc))
                return
            }
            // A quit closes the sheet at once, as a menu row's does (`runMenuItem`).
            var close = Transaction()
            close.disablesAnimations = MenuExecutionCoordinator.isQuitMenuPath([pill.name])
            withTransaction(close) {
                query = ""
                updateMenuMatches()
            }
            touch()
            CrashAndUsageStore.current.recordFeature(isGlobalScope ? .globalFind : .appPet)
            pill.execute()
        case .command(let item):
            CrashAndUsageStore.current.recordFeature(isGlobalScope ? .globalFind : .appPet)
            // Finder stepped into from Global is not in front: a command acts on its front
            // window, so Finder comes forward first (owner 2026-10-09).
            if isFinderScope, returnsToGlobalScope {
                AppActivation.bringForward(bundleID: appBundleID, name: appName)
            }
            runMenuItem(item)
        case .action(let action):
            runAdapterAction(action)
        case .app(let entry):
            CrashAndUsageStore.current.recordFeature(isGlobalScope ? .globalFind : .appPet)
            // "/" jumped here: into that app's scope, running or not. Nothing is launched —
            // a scope for an app that is not open works through its adapters, CLI tools and
            // skills (owner 2026-10-10).
            query = ""
            scopeIntoApp(name: entry.name, bundleID: entry.bundleId)
        case .cliSuggestion(let word):
            // Fills the field rather than running: a subcommand usually needs an argument,
            // and running it half-written would be a guess at what the user meant.
            query = word
            queryChanged()
            touch()
        case .file(let url):
            CrashAndUsageStore.current.recordFeature(isGlobalScope ? .globalFind : .appPet)
            query = ""
            updateMenuMatches()
            touch()
            // Opens in its own app — a folder in Finder (owner 2026-10-09).
            NSWorkspace.shared.open(url)
        case .global(let doc) where isSystemCommandAction(doc.action):
            // A Global Command opens its panel in the board. Running it outright is what
            // the launcher does, and it is the wrong move here: the corner is where the
            // user is working, and a command with an interface has one for a reason.
            if case .systemCommandScope(let key) = doc.action,
                let id = UUID(uuidString: key),
                let command = SystemCommandsRegistry.shared.commands.first(where: {
                    $0.id == id
                })
            {
                // Clipboard History is the clipboard's own board, the one its hotkey opens —
                // not a command panel (owner 2026-10-14: find the clipboard in Global).
                if command.provider == "clipboard" {
                    query = ""
                    ClipboardPanelController.shared.show()
                } else {
                    CrashAndUsageStore.current.recordFeature(.globalFind)
                    scopeIntoCommand(command)
                }
            }
        case .global(let doc) where isUserExtensionAction(doc.action):
            // Stepping into the extension, in this field's board.
            if case .userExtension(let id) = doc.action,
                let ext = UserGlobalExtensionStore.shared.extensions.first(where: {
                    $0.id == id
                })
            {
                CrashAndUsageStore.current.recordFeature(.globalFind)
                scopeIntoExtension(ext)
            }
        case .global(let doc) where Self.panelPlugin(for: doc, manifest: pluginManifestLookup) != nil:
            // A plugin with a panel opens in this board (D6); a one-shot still just runs.
            if let manifest = Self.panelPlugin(for: doc, manifest: pluginManifestLookup) {
                CrashAndUsageStore.current.recordFeature(.globalFind)
                scopeIntoPlugin(manifest)
            }
        case .global(let doc) where isCLIScopeAction(doc.action):
            // Stepping into a tool changes *this* field's scope, so it is done here rather
            // than through the shared controller — which is also what makes it testable.
            if case .cliScope(let command, let displayName) = doc.action {
                CrashAndUsageStore.current.recordFeature(.globalFind)
                scopeIntoCLI(command: command, displayName: displayName)
            }
        case .global(let doc):
            if case .adapterAction = doc.action {
                // `AppAdapterManager.execute` records `.shortcutsAndPacks` once; avoid double-counting.
            } else {
                CrashAndUsageStore.current.recordFeature(.globalFind)
            }
            query = ""
            updateMenuMatches()
            touch()
            GlobalContextRow.run(doc)
            followFrontmostAppAfterGlobalAction()
        }
    }

    /// After a Global Context row runs, the app it acted on — launched, activated, sent a
    /// menu command, opened a browser tab — is very often the app now in front, a beat
    /// later once the activation it triggered has actually settled. This is the user asking
    /// Global Context to take them there, unlike an unrelated app stealing focus while they
    /// are typing something else, so the corner follows rather than sitting on a search for
    /// an app they already left.
    private func followFrontmostAppAfterGlobalAction() {
        let ownBundleID = Bundle.main.bundleIdentifier ?? ""
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard let self, self.isGlobalScope else { return }
            guard let front = NSWorkspace.shared.frontmostApplication,
                let bundleID = front.bundleIdentifier,
                bundleID != ownBundleID
            else { return }
            self.onAppLaunchedFromGlobalContext?(front.localizedName ?? bundleID, bundleID)
        }
    }

    /// An adapter action runs through AppAdapterManager, which is where its approval and
    /// its context resolution already live.
    func runAdapterAction(_ action: AdapterAction) {
        let bundleID = appBundleID
        query = ""
        updateMenuMatches()
        touch()
        // The reader's latest snapshot, refreshed against the app the corner is about —
        // the corner opening is itself an app switch, so the resting snapshot can be of
        // something else.
        if let app = NSWorkspace.shared.runningApplications.first(where: {
            $0.bundleIdentifier == bundleID && !$0.isTerminated
        }) {
            selectionReader.refreshLightweight(from: app)
        }
        let context = selectionReader.current
        Task { [weak self] in
            let result = await AppAdapterManager.shared.execute(
                action, context: context, targetBundleId: bundleID)
            if action.type != .aiPrompt {
                TaskRunStore.current.recordStandaloneRun(
                    request: action.name,
                    provider: "deterministic",
                    receipts: [
                        DoraXActionReceipt(
                            command: "adapter_action(\(action.id))",
                            output: result.1,
                            success: result.0
                        )
                    ])
            }
            // An AI-prompt action is a question: its resolved prompt is asked here, through
            // the Corner's own ask path, and answered in the Corner chat (task 6). The Dock
            // pre-fills its field with it instead; asked here, the answer is where the user is.
            if action.type == .aiPrompt, result.0 {
                self?.askActionPrompt(result.1)
            }
        }
    }

    /// Asks an action's prompt in this scope. On a browser page DoraX stays out of
    /// (`SensitivePageGuard`) nothing is asked, and the reason is shown.
    @discardableResult
    func askActionPrompt(_ prompt: String) -> Bool {
        let question = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, phase.isVisible else { return false }
        let page = ScopedAppPromptBuilder.isBrowserBundle(appBundleID)
            ? BrowserPageReader.current(bundleId: appBundleID) : nil
        if let reason = Self.askRefusal(page: page) {
            AppToast.show(reason, icon: "hand.raised", duration: 4)
            return false
        }
        query = question
        return submit()
    }

    /// Pure: why a question about this page may not be asked — the page guard's reason —
    /// or nil. No page (not a browser, or nothing readable) is not a refusal: the question
    /// is asked, and the turn says it could not read a page.
    nonisolated static func askRefusal(page: BrowserPageSnapshot?) -> String? {
        page.flatMap(PageMarkdownExport.refusal(for:))
    }

    // MARK: - Running one

    /// Runs a command through the dock's own execution path, so consent, the irreversible
    /// gate and live verification all still apply. The corner is a new place to choose a
    /// command, not a new way to run one.
    ///
    /// A menu click is normally the last resort — here the user picked the row by name,
    /// which is the one case where it is a choice rather than a guess.
    /// The corner is in Global Context — the scope is the machine, not one app.
    var isGlobalScope: Bool { appBundleID.isEmpty && appName == Self.globalScopeName }

    /// This field searches rather than composes: Global itself, and any scope stepped into
    /// from it. Neither carries the composer's attach, send, expand or pin — the dock does
    /// not show them there either.
    /// A search field, not a composer: Global, and the tools and commands reached from it.
    /// A running app stepped into from Global — Finder too — is that app's Context Dock like
    /// any other: "+", send, and Return asks it (owner 2026-10-09: stepping into Claude from
    /// Global, Return ran its top menu row instead of asking Claude).
    var isSearchField: Bool {
        isGlobalScope || (returnsToGlobalScope && !isAppStepIn)
    }

    /// The name the scope goes by, in one place so the chip and the check cannot disagree.
    static let globalScopeName = "Global Context"

    /// The app a menu command of a closed app opens before it runs: the scope's own, unless
    /// the command is a quit — there is nothing running to quit.
    static func launchFirst(_ bundleID: String, path: [String]) -> String? {
        guard !bundleID.isEmpty, !bundleID.hasPrefix("cli://"),
            !MenuExecutionCoordinator.isQuitMenuPath(path)
        else { return nil }
        return bundleID
    }

    func runMenuItem(_ item: AXMenuItem) {
        // In Global Context the row carries its own app: the scope has no single one, and
        // sending a Safari command to whatever happens to be frontmost is how a global list
        // becomes dangerous.
        let owner = NSWorkspace.shared.runningApplications.first {
            item.sourcePID != 0
                ? $0.processIdentifier == item.sourcePID
                : $0.bundleIdentifier == appBundleID
        }
        let running = owner.flatMap { $0.isTerminated ? nil : $0 }
        // Not running: its cached menus listed the command, so the app is opened first and
        // the command run once its menu bar is up (owner 2026-10-17). Nothing to quit, though.
        let launchBundleID = running == nil ? Self.launchFirst(appBundleID, path: item.path) : nil
        guard running != nil || launchBundleID != nil else { return }

        var request = MenuExecutionCoordinator.DockMenuActionRequest(
            sourcePID: running?.processIdentifier ?? 0,
            path: item.path,
            shortcutChar: item.shortcutChar,
            shortcutModifiers: item.shortcutModifiers,
            knownMenuItems: allMenuItems,
            isGlobalContextActive: false,
            hasActiveDockContextSelection: false,
            keepsDockFloating: true)
        request.launchBundleId = launchBundleID

        MenuExecutionCoordinator.shared.executeDockMenuAction(
            request: request,
            callbacks: MenuExecutionCoordinator.DockMenuActionCallbacks(
                hideBeforeExecution: {},
                refreshRunningApps: {},
                scheduleTerminationRefresh: { _ in },
                reloadMenu: { _ in },
                clearLiveDockMenuState: {},
                refocusDockInput: {}))

        // Running a command is using the surface: the opening list of what the app can do
        // does not come back afterwards. A quit closes the sheet at once, not with a fade:
        // the app going away mid-fade left the sheet half-drawn until it had quit (owner
        // 2026-10-13).
        var close = Transaction()
        close.disablesAnimations = MenuExecutionCoordinator.isQuitMenuPath(item.path)
        withTransaction(close) {
            query = ""
            updateMenuMatches()
        }
        touch()
    }
}

/// The folder Finder's front window shows, or the Desktop when no Finder window is open —
/// Finder's desktop-only mode included. Asked through `osascript` in its own process, so a
/// slow or unanswered Finder never holds the corner up.
nonisolated enum FinderFrontFolder {
    static let script = """
        tell application "Finder"
            if (count of Finder windows) > 0 then
                return POSIX path of (target of front window as alias)
            end if
        end tell
        return ""
        """

    /// A Finder folder window is on screen in this Space. Finder's own window count also
    /// holds windows on other Spaces, so it is not the test for "only the Desktop shows".
    static func hasWindowOnScreen() -> Bool {
        guard
            let finderApp = NSWorkspace.shared.runningApplications.first(where: {
                $0.bundleIdentifier == "com.apple.finder"
            })
        else { return false }

        let pid = Int(finderApp.processIdentifier)
        guard let list = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else { return false }

        for info in list {
            guard let wpid = info[kCGWindowOwnerPID as String] as? Int, wpid == pid,
                  let layer = info[kCGWindowLayer as String] as? Int, layer == 0,
                  let bounds = info[kCGWindowBounds as String] as? [String: Any],
                  let w = bounds["Width"] as? CGFloat, let h = bounds["Height"] as? CGFloat,
                  w > 120, h > 120
            else { continue }
            // Do NOT require kCGWindowName: it's unavailable without Screen Recording
            // permission, so a real folder window would be invisible and Context Dock would
            // wrongly fall into desktop file-search. .excludeDesktopElements + layer == 0
            // already drop the desktop; the size floor drops tiny service windows.
            return true
        }
        return false
    }

    static func read() async -> URL? {
        // The test host has no Finder to ask, and an answer landing mid-test would change
        // the rows a test is reading.
        let env = ProcessInfo.processInfo.environment
        if env["XCTestConfigurationFilePath"] != nil || env["XCTestBundlePath"] != nil {
            return nil
        }
        return await Task.detached(priority: .userInitiated) { () -> URL? in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", script]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            do { try process.run() } catch { return desktop }
            let deadline = Date().addingTimeInterval(1.5)
            while process.isRunning, Date() < deadline { usleep(20_000) }
            if process.isRunning {
                process.terminate()
                return desktop
            }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            return folder(fromScriptOutput: String(decoding: data, as: UTF8.self))
        }.value
    }

    /// The script's answer as a folder: a path when Finder has a window, the Desktop when
    /// it answered nothing.
    static func folder(fromScriptOutput output: String) -> URL? {
        let path = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty else { return desktop }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    static var desktop: URL? {
        FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
    }
}
