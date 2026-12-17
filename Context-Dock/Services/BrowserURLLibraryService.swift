import AppKit
import Foundation
import SQLite3

struct BrowserURLLibraryEntry: Identifiable, Equatable {
    enum Kind: String {
        case history = "History"
        case bookmark = "Bookmark"
        /// A page open in one of Safari's tabs right now (`GlobalQuery.openTabRows`).
        case tab = "Open tab"
    }

    let title: String
    let url: URL
    let visitDate: Date?
    let kind: Kind
    let browserName: String
    let browserBundleId: String
    let folder: String?
    let isReadingList: Bool

    init(
        title: String,
        url: URL,
        visitDate: Date?,
        kind: Kind,
        browserName: String,
        browserBundleId: String,
        folder: String? = nil,
        isReadingList: Bool = false
    ) {
        self.title = title
        self.url = url
        self.visitDate = visitDate
        self.kind = kind
        self.browserName = browserName
        self.browserBundleId = browserBundleId
        self.folder = folder
        self.isReadingList = isReadingList
    }

    var id: String { "\(browserBundleId):\(kind.rawValue):\(isReadingList ? "rl:" : "")\(url.absoluteString)" }

    var domain: String {
        guard let host = url.host else { return url.absoluteString }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    var dateGroupTitle: String {
        switch kind {
        case .bookmark:
            if isReadingList { return "\(browserName) Reading List" }
            if let folder, !folder.isEmpty { return "\(browserName) • \(folder)" }
            return "\(browserName) Bookmarks"
        case .tab:
            return "\(browserName) Tabs"
        case .history:
            return BrowserURLLibraryService.dateGroupTitle(for: visitDate)
        }
    }
}

struct BrowserLibraryImportSummary: Identifiable, Equatable, Sendable {
    let bundleId: String
    let browserName: String
    let bookmarksCount: Int
    let readingListCount: Int
    let historyCount: Int
    let requiresFullDiskAccess: Bool

    var id: String { bundleId }
    var totalCount: Int { bookmarksCount + readingListCount + historyCount }
}

final class BrowserURLLibraryService: @unchecked Sendable {
    static let shared = BrowserURLLibraryService()

    private struct BrowserProfile {
        let appName: String
        let bundleId: String
        let historyPath: String?
        let bookmarksPath: String?
        let family: Family

        enum Family { case safari, chromium, firefox }
    }

    private var cached: [BrowserURLLibraryEntry] = []
    private var refreshedAt: Date = .distantPast
    private var isRefreshing = false
    private let freshness: TimeInterval = 60
    @MainActor private(set) var summaries: [BrowserLibraryImportSummary] = []
    @MainActor private(set) var lastImportedAt: Date?
    @MainActor private(set) var hasFullDiskAccess: Bool = FullDiskAccessCheck.isGranted()

    private init() {}

    func entries(
        matching rawQuery: String,
        bundleId: String? = nil,
        limit: Int = 24
    ) -> [BrowserURLLibraryEntry] {
        Self.filterEntries(cached, matching: rawQuery, bundleId: bundleId, limit: limit)
    }

    /// Balanced Global Search index feed: keeps both recent History visits and real Bookmarks /
    /// Reading List items so large histories never truncate bookmarks out of the index.
    func indexedEntries(
        historyLimit: Int = 1000,
        bookmarkLimit: Int = 1000
    ) -> [BrowserURLLibraryEntry] {
        let sorted = cached.sorted(by: Self.entrySort)
        let history = sorted.filter { $0.kind == .history }.prefix(historyLimit)
        let bookmarks = sorted.filter { $0.kind == .bookmark }.prefix(bookmarkLimit)
        return Array(history) + Array(bookmarks)
    }

    nonisolated static func filterEntries(
        _ source: [BrowserURLLibraryEntry],
        matching rawQuery: String,
        bundleId: String? = nil,
        limit: Int = 24
    ) -> [BrowserURLLibraryEntry] {
        let query = normalizedText(rawQuery)
        let sourceFiltered = source.filter { entry in
            guard let bundleId, !bundleId.isEmpty else { return true }
            return entry.browserBundleId.caseInsensitiveCompare(bundleId) == .orderedSame
        }

        let bookmarkKeywords: Set<String> = ["bookmark", "bookmarks", "favorite", "favorites"]
        let readingListKeywords: Set<String> = ["reading"]
        let historyKeywords: Set<String> = ["history", "recent", "recents", "visited"]

        let rawTokens = query.split(separator: " ").map(String.init)
        let wantsReadingList = query.contains("reading list")
            || (rawTokens.contains("reading") && rawTokens.contains("list"))
        let wantsBookmarks = !wantsReadingList
            && rawTokens.contains(where: { bookmarkKeywords.contains($0) })
        let wantsHistory = rawTokens.contains(where: { historyKeywords.contains($0) })

        var pool = sourceFiltered
        if wantsReadingList {
            pool = pool.filter { $0.kind == .bookmark && $0.isReadingList }
        } else if wantsBookmarks && !wantsHistory {
            pool = pool.filter { $0.kind == .bookmark }
        } else if wantsHistory && !wantsBookmarks {
            pool = pool.filter { $0.kind == .history }
        }

        let snapshot = pool.sorted(by: entrySort)

        let intentOnlyTokens: Set<String> = bookmarkKeywords
            .union(historyKeywords)
            .union(readingListKeywords)
            .union(["list", "url", "urls", "open", "all", "show", "browser"])
        let remainingTokens = rawTokens.filter { !intentOnlyTokens.contains($0) }

        if query.isEmpty || remainingTokens.isEmpty {
            return Array(snapshot.prefix(limit))
        }

        let tokens = remainingTokens.filter { $0.count >= 3 }
        guard !tokens.isEmpty else {
            let shortQuery = remainingTokens.joined(separator: " ")
            return Array(
                snapshot.filter { entryHaystack($0).contains(shortQuery) }.prefix(limit)
            )
        }
        struct Match { let entry: BrowserURLLibraryEntry; let score: Int; let order: Int }
        var matches: [Match] = []
        for (index, entry) in snapshot.enumerated() {
            let hay = entryHaystack(entry)
            var score = 0
            for token in tokens where hay.contains(token) { score += 1 }
            if score > 0 { matches.append(Match(entry: entry, score: score, order: index)) }
        }
        matches.sort { $0.score != $1.score ? $0.score > $1.score : $0.order < $1.order }
        return matches.prefix(limit).map(\.entry)
    }

    @MainActor
    func open(_ entry: BrowserURLLibraryEntry) {
        if let appURL = NSWorkspace.shared.urlForApplication(
            withBundleIdentifier: entry.browserBundleId)
        {
            NSWorkspace.shared.open(
                [entry.url],
                withApplicationAt: appURL,
                configuration: NSWorkspace.OpenConfiguration()
            )
        } else {
            NSWorkspace.shared.open(entry.url)
        }
    }

    func refreshIfNeeded(completion: @escaping @MainActor () -> Void) {
        let needsRefresh = Date().timeIntervalSince(refreshedAt) >= freshness
        // Callers use completion to rebuild their index after new data arrives. Calling it
        // for an already-fresh cache recursively schedules another rebuild, because those
        // rebuilds call refreshIfNeeded again.
        guard needsRefresh, !isRefreshing else { return }
        refresh(completion: completion)
    }

    /// Chat-safe cache read. Refreshes the same URL library used by Context Dock rows,
    /// then returns structured local entries without involving an AI provider.
    @MainActor
    func refreshedEntries(
        matching query: String,
        bundleId: String? = nil,
        limit: Int = 24
    ) async -> [BrowserURLLibraryEntry] {
        if !isRefreshing, Date().timeIntervalSince(refreshedAt) >= freshness {
            refresh {}
        }

        // Browser databases can be locked or slow while their app is running. Chat must
        // never inherit that unbounded wait: use any cache produced within 1.5 seconds,
        // otherwise let the caller report that the local refresh is still in progress.
        for _ in 0..<30 where isRefreshing {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return entries(matching: query, bundleId: bundleId, limit: limit)
    }

    @MainActor
    var refreshInProgress: Bool { isRefreshing }

    /// Checks whether Full Disk Access just transitioned from denied to granted and,
    /// if so, forces a fresh browser library import and invalidates downstream caches.
    @MainActor
    func checkFullDiskAccessTransition() {
        let granted = FullDiskAccessCheck.isGranted()
        let transitionedToGranted = granted && !hasFullDiskAccess
        hasFullDiskAccess = granted
        if transitionedToGranted || (granted && lastImportedAt == nil && !isRefreshing) {
            forceRefresh {
                GlobalSearchIndexBuilder.shared.rebuild(force: true)
            }
        }
    }

    /// Forces an immediate refresh regardless of the `freshness` TTL (e.g. after FDA
    /// is granted or when the user clicks Import / Refresh Now in Privacy settings).
    func forceRefresh(completion: @escaping @MainActor () -> Void = {}) {
        refreshedAt = .distantPast
        if isRefreshing {
            Task { @MainActor [weak self] in
                guard let self else { return }
                while self.isRefreshing {
                    try? await Task.sleep(nanoseconds: 50_000_000)
                }
                self.refresh(completion: completion)
            }
            return
        }
        refresh(completion: completion)
    }

    func refresh(completion: @escaping @MainActor () -> Void) {
        guard !isRefreshing else { return }
        isRefreshing = true
        let fdaGranted = FullDiskAccessCheck.isGranted()
        let task = Task.detached(priority: .utility) {
            Self.readAllWithSummaries(limitPerProfile: 2000, hasFullDiskAccess: fdaGranted)
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let result = await task.value
            if !result.entries.isEmpty {
                cached = result.entries
            } else if fdaGranted {
                cached = []
            }
            summaries = result.summaries
            hasFullDiskAccess = fdaGranted
            lastImportedAt = Date()
            // Always advance the freshness stamp, even on an EMPTY read (no browser
            // history, locked DBs, or Full Disk Access not granted). Otherwise the
            // cache never counts as fresh, so every dock rebuild re-refreshes and the
            // completion reschedules another rebuild — an infinite ~100% CPU loop.
            refreshedAt = Date()
            isRefreshing = false
            DoraxPackV3Runtime.shared.invalidateCache(forPackID: "safari")
            NotificationCenter.default.post(name: .browserLibraryDidUpdate, object: nil)
            completion()
            GlobalContextResultSource.shared.refresh()
        }
    }

    func quickLookURL(for entry: BrowserURLLibraryEntry) -> URL? {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("Context-Dock/Browser URLs", isDirectory: true)
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true)
            let digest = String(entry.url.absoluteString.hashValue, radix: 16)
            let file = directory.appendingPathComponent("\(digest).webloc")
            if !FileManager.default.fileExists(atPath: file.path) {
                let payload = ["URL": entry.url.absoluteString]
                let data = try PropertyListSerialization.data(
                    fromPropertyList: payload, format: .xml, options: 0)
                try data.write(to: file, options: .atomic)
            }
            return file
        } catch {
            return nil
        }
    }

    static func dateGroupTitle(for date: Date?) -> String {
        guard let date else { return "Browser History" }
        let cal = Calendar.current
        if cal.isDateInToday(date) {
            if Date().timeIntervalSince(date) < 3 * 3600 { return "Earlier Today" }
            return "Today"
        }
        if cal.isDateInYesterday(date) { return "Yesterday" }
        let fmt = DateFormatter()
        fmt.locale = .autoupdatingCurrent
        fmt.dateFormat = "EEEE, d MMMM yyyy"
        return fmt.string(from: date)
    }

    nonisolated private static func entrySort(
        _ lhs: BrowserURLLibraryEntry,
        _ rhs: BrowserURLLibraryEntry
    ) -> Bool {
        if lhs.kind != rhs.kind {
            return lhs.kind == .history
        }
        return (lhs.visitDate ?? .distantPast) > (rhs.visitDate ?? .distantPast)
    }

    nonisolated private static func readAllWithSummaries(
        limitPerProfile: Int,
        hasFullDiskAccess: Bool
    ) -> (entries: [BrowserURLLibraryEntry], summaries: [BrowserLibraryImportSummary]) {
        let profiles = browserProfiles()
        var entries: [BrowserURLLibraryEntry] = []
        for profile in profiles {
            switch profile.family {
            case .safari:
                entries += readSafariHistory(profile: profile, limit: limitPerProfile)
                entries += readSafariBookmarks(profile: profile)
            case .chromium:
                entries += readChromiumHistory(profile: profile, limit: limitPerProfile)
                entries += readChromiumBookmarks(profile: profile)
            case .firefox:
                entries += readFirefoxHistory(profile: profile, limit: limitPerProfile)
                entries += readFirefoxBookmarks(profile: profile, limit: limitPerProfile)
            }
        }

        var seen = Set<String>()
        let deduplicated = entries.sorted(by: entrySort).filter { entry in
            return seen.insert(entry.id).inserted
        }
        let summaries = buildSummaries(
            from: deduplicated,
            profiles: profiles,
            hasFullDiskAccess: hasFullDiskAccess
        )
        return (deduplicated, summaries)
    }

    nonisolated private static func buildSummaries(
        from entries: [BrowserURLLibraryEntry],
        profiles: [BrowserProfile],
        hasFullDiskAccess: Bool
    ) -> [BrowserLibraryImportSummary] {
        var order: [(bundleId: String, name: String)] = []
        var seenBundles = Set<String>()
        for profile in profiles where seenBundles.insert(profile.bundleId).inserted {
            order.append((profile.bundleId, profile.appName))
        }
        for entry in entries where seenBundles.insert(entry.browserBundleId).inserted {
            order.append((entry.browserBundleId, entry.browserName))
        }
        return order.map { item in
            let subset = entries.filter { $0.browserBundleId == item.bundleId }
            let bookmarks = subset.filter { $0.kind == .bookmark && !$0.isReadingList }.count
            let readingList = subset.filter { $0.kind == .bookmark && $0.isReadingList }.count
            let history = subset.filter { $0.kind == .history }.count
            let needsFDA = item.bundleId == "com.apple.Safari" && !hasFullDiskAccess
            return BrowserLibraryImportSummary(
                bundleId: item.bundleId,
                browserName: item.name,
                bookmarksCount: bookmarks,
                readingListCount: readingList,
                historyCount: history,
                requiresFullDiskAccess: needsFDA
            )
        }
    }

    nonisolated private static func browserProfiles() -> [BrowserProfile] {
        let home = NSHomeDirectory()
        let appSupport = home + "/Library/Application Support/"
        let fm = FileManager.default
        var profiles: [BrowserProfile] = [
            BrowserProfile(
                appName: "Safari",
                bundleId: "com.apple.Safari",
                historyPath: home + "/Library/Safari/History.db",
                bookmarksPath: home + "/Library/Safari/Bookmarks.plist",
                family: .safari)
        ]

        let chromiumRoots: [(String, String, String)] = [
            ("Google/Chrome", "Google Chrome", "com.google.Chrome"),
            ("Google/Chrome Beta", "Google Chrome Beta", "com.google.Chrome.beta"),
            ("Google/Chrome Canary", "Google Chrome Canary", "com.google.Chrome.canary"),
            ("Chromium", "Chromium", "org.chromium.Chromium"),
            ("Microsoft Edge", "Microsoft Edge", "com.microsoft.edgemac"),
            ("BraveSoftware/Brave-Browser", "Brave", "com.brave.Browser"),
            ("Arc/User Data", "Arc", "company.thebrowser.Browser"),
            ("Vivaldi", "Vivaldi", "com.vivaldi.Vivaldi"),
        ]
        for (root, name, bundle) in chromiumRoots {
            let rootPath = appSupport + root
            let profileNames = (try? fm.contentsOfDirectory(atPath: rootPath)) ?? []
            let candidates = Set(["Default"] + profileNames.filter { $0.hasPrefix("Profile") })
            for profileName in candidates {
                let history = "\(rootPath)/\(profileName)/History"
                let bookmarks = "\(rootPath)/\(profileName)/Bookmarks"
                guard fm.fileExists(atPath: history) || fm.fileExists(atPath: bookmarks) else {
                    continue
                }
                profiles.append(
                    BrowserProfile(
                        appName: name,
                        bundleId: bundle,
                        historyPath: history,
                        bookmarksPath: bookmarks,
                        family: .chromium))
            }
        }

        let firefoxRoots: [(String, String, String)] = [
            ("Firefox/Profiles", "Firefox", "org.mozilla.firefox"),
            ("zen/Profiles", "Zen", "app.zen-browser.zen"),
        ]
        for (root, name, bundle) in firefoxRoots {
            let rootPath = appSupport + root
            let profileNames = (try? fm.contentsOfDirectory(atPath: rootPath)) ?? []
            for profileName in profileNames {
                let places = "\(rootPath)/\(profileName)/places.sqlite"
                guard fm.fileExists(atPath: places) else { continue }
                profiles.append(
                    BrowserProfile(
                        appName: name,
                        bundleId: bundle,
                        historyPath: places,
                        bookmarksPath: places,
                        family: .firefox))
            }
        }
        return profiles
    }

    nonisolated private static func readSafariHistory(
        profile: BrowserProfile,
        limit: Int
    ) -> [BrowserURLLibraryEntry] {
        guard let path = profile.historyPath else { return [] }
        let sql = """
            SELECT items.url, visits.title, visits.visit_time
            FROM history_visits visits
            JOIN history_items items ON visits.history_item = items.id
            WHERE visits.title IS NOT NULL AND visits.title != ''
            ORDER BY visits.visit_time DESC
            LIMIT \(limit)
            """
        let rows = loadSQLiteRows(path: path, sql: sql)
        return rows.compactMap { row in
            guard let visitRaw = row.dateValue else { return nil }
            return makeEntry(
                title: row.title, urlString: row.url,
                date: Date(timeIntervalSinceReferenceDate: visitRaw),
                kind: .history, profile: profile)
        }
    }

    nonisolated private static func readSafariBookmarks(profile: BrowserProfile)
        -> [BrowserURLLibraryEntry]
    {
        guard let path = profile.bookmarksPath,
            let data = FileManager.default.contents(atPath: path),
            let plist = try? PropertyListSerialization.propertyList(
                from: data, options: [], format: nil) as? [String: Any]
        else { return [] }

        return scanSafariBookmarksPlist(
            plist,
            browserName: profile.appName,
            bundleId: profile.bundleId
        )
    }

    /// Parses a Safari `Bookmarks.plist` dictionary into bookmark & Reading List entries,
    /// preserving readable folder paths and skipping proxy/placeholder nodes.
    nonisolated static func scanSafariBookmarksPlist(
        _ plist: [String: Any],
        browserName: String = "Safari",
        bundleId: String = "com.apple.Safari"
    ) -> [BrowserURLLibraryEntry] {
        let profile = BrowserProfile(
            appName: browserName,
            bundleId: bundleId,
            historyPath: nil,
            bookmarksPath: nil,
            family: .safari
        )
        var entries: [BrowserURLLibraryEntry] = []
        scanSafariBookmarkNode(
            plist,
            profile: profile,
            folderStack: [],
            inReadingList: false,
            entries: &entries
        )
        return entries
    }

    nonisolated private static func scanSafariBookmarkNode(
        _ node: [String: Any],
        profile: BrowserProfile,
        folderStack: [String],
        inReadingList: Bool,
        entries: inout [BrowserURLLibraryEntry]
    ) {
        if (node["WebBookmarkType"] as? String) == "WebBookmarkTypeProxy" {
            return
        }

        let rawTitle = (node["Title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let isReadingListNode = inReadingList || rawTitle == "com.apple.ReadingList"

        if let urlString = node["URLString"] as? String {
            let title = (node["URIDictionary"] as? [String: Any])?["title"] as? String
                ?? node["Title"] as? String
                ?? urlString
            let readingListMeta = node["ReadingList"] as? [String: Any]
            let dateAdded = readingListMeta?["DateAdded"] as? Date
            let folder = isReadingListNode ? "Reading List" : (folderStack.isEmpty ? nil : folderStack.joined(separator: " / "))
            if let entry = makeEntry(
                title: title,
                urlString: urlString,
                date: dateAdded,
                kind: .bookmark,
                profile: profile,
                folder: folder,
                isReadingList: isReadingListNode)
            {
                entries.append(entry)
            }
        }

        var nextStack = folderStack
        if (node["WebBookmarkType"] as? String) == "WebBookmarkTypeList",
           let rawTitle, !rawTitle.isEmpty,
           rawTitle != "com.apple.ReadingList"
        {
            let displayFolder: String
            switch rawTitle {
            case "BookmarksBar": displayFolder = "Favorites"
            case "BookmarksMenu": displayFolder = "Bookmarks Menu"
            default: displayFolder = rawTitle
            }
            nextStack.append(displayFolder)
        }

        for child in (node["Children"] as? [[String: Any]]) ?? [] {
            scanSafariBookmarkNode(
                child,
                profile: profile,
                folderStack: nextStack,
                inReadingList: isReadingListNode,
                entries: &entries
            )
        }
    }

    nonisolated private static func readChromiumHistory(
        profile: BrowserProfile,
        limit: Int
    ) -> [BrowserURLLibraryEntry] {
        guard let path = profile.historyPath else { return [] }
        let sql = """
            SELECT url, title, last_visit_time FROM urls
            WHERE title IS NOT NULL AND title != ''
            ORDER BY last_visit_time DESC LIMIT \(limit)
            """
        return loadSQLiteRows(path: path, sql: sql).compactMap { row in
            makeEntry(
                title: row.title, urlString: row.url,
                date: chromiumDate(row.dateValue),
                kind: .history, profile: profile)
        }
    }

    nonisolated private static func readChromiumBookmarks(profile: BrowserProfile)
        -> [BrowserURLLibraryEntry]
    {
        guard let path = profile.bookmarksPath,
            let data = FileManager.default.contents(atPath: path),
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let roots = object["roots"] as? [String: Any]
        else { return [] }

        var entries: [BrowserURLLibraryEntry] = []
        for value in roots.values {
            if let node = value as? [String: Any] {
                scanChromiumBookmarkNode(node, profile: profile, entries: &entries)
            }
        }
        return entries
    }

    nonisolated private static func scanChromiumBookmarkNode(
        _ node: [String: Any],
        profile: BrowserProfile,
        entries: inout [BrowserURLLibraryEntry]
    ) {
        if let urlString = node["url"] as? String {
            let title = node["name"] as? String ?? urlString
            let date = chromiumDate(Double(node["date_added"] as? String ?? ""))
            if let entry = makeEntry(
                title: title,
                urlString: urlString,
                date: date,
                kind: .bookmark,
                profile: profile)
            {
                entries.append(entry)
            }
        }
        for child in (node["children"] as? [[String: Any]]) ?? [] {
            scanChromiumBookmarkNode(child, profile: profile, entries: &entries)
        }
    }

    nonisolated private static func readFirefoxHistory(
        profile: BrowserProfile,
        limit: Int
    ) -> [BrowserURLLibraryEntry] {
        guard let path = profile.historyPath else { return [] }
        let sql = """
            SELECT url, title, last_visit_date FROM moz_places
            WHERE title IS NOT NULL AND title != ''
            ORDER BY last_visit_date DESC LIMIT \(limit)
            """
        return loadSQLiteRows(path: path, sql: sql).compactMap { row in
            makeEntry(
                title: row.title, urlString: row.url,
                date: unixMicrosecondsDate(row.dateValue),
                kind: .history, profile: profile)
        }
    }

    nonisolated private static func readFirefoxBookmarks(
        profile: BrowserProfile,
        limit: Int
    ) -> [BrowserURLLibraryEntry] {
        guard let path = profile.bookmarksPath else { return [] }
        let sql = """
            SELECT places.url, bookmarks.title, bookmarks.dateAdded
            FROM moz_bookmarks bookmarks
            JOIN moz_places places ON bookmarks.fk = places.id
            WHERE bookmarks.title IS NOT NULL AND bookmarks.title != ''
            ORDER BY bookmarks.dateAdded DESC LIMIT \(limit)
            """
        return loadSQLiteRows(path: path, sql: sql).compactMap { row in
            makeEntry(
                title: row.title, urlString: row.url,
                date: unixMicrosecondsDate(row.dateValue),
                kind: .bookmark, profile: profile)
        }
    }

    private struct SQLiteRow {
        let url: String
        let title: String
        let dateValue: Double?
    }

    nonisolated private static func loadSQLiteRows(path: String, sql: String) -> [SQLiteRow] {
        // The newest visits live in the -wal file; SQLiteSnapshot reads them.
        SQLiteSnapshot.read(path) { db -> [SQLiteRow]? in
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK,
                let statement
            else { return [] }
            defer { sqlite3_finalize(statement) }

            var rows: [SQLiteRow] = []
            while sqlite3_step(statement) == SQLITE_ROW {
                guard let urlText = sqlite3_column_text(statement, 0),
                    let titleText = sqlite3_column_text(statement, 1)
                else { continue }
                var dateValue: Double?
                if sqlite3_column_count(statement) > 2,
                    sqlite3_column_type(statement, 2) != SQLITE_NULL
                {
                    dateValue = sqlite3_column_double(statement, 2)
                }
                rows.append(
                    SQLiteRow(
                        url: String(cString: urlText),
                        title: String(cString: titleText),
                        dateValue: dateValue))
            }
            return rows
        } ?? []
    }

    nonisolated private static func makeEntry(
        title: String,
        urlString: String,
        date: Date?,
        kind: BrowserURLLibraryEntry.Kind,
        profile: BrowserProfile,
        folder: String? = nil,
        isReadingList: Bool = false
    ) -> BrowserURLLibraryEntry? {
        guard let url = URL(string: urlString),
            url.scheme == "https" || url.scheme == "http"
        else { return nil }
        return BrowserURLLibraryEntry(
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            url: url,
            visitDate: date,
            kind: kind,
            browserName: profile.appName,
            browserBundleId: profile.bundleId,
            folder: folder,
            isReadingList: isReadingList)
    }

    nonisolated private static func chromiumDate(_ raw: Double?) -> Date? {
        guard let raw, raw > 0 else { return nil }
        return Date(timeIntervalSince1970: (raw / 1_000_000) - 11_644_473_600)
    }

    nonisolated private static func unixMicrosecondsDate(_ raw: Double?) -> Date? {
        guard let raw, raw > 0 else { return nil }
        return Date(timeIntervalSince1970: raw / 1_000_000)
    }

    nonisolated private static func entryHaystack(_ entry: BrowserURLLibraryEntry) -> String {
        let base = normalizedText(entry.title)
            + " " + normalizedText(entry.url.absoluteString)
            + " " + normalizedText(entry.domain)
            + " " + normalizedText(entry.browserName)
        if let folder = entry.folder, !folder.isEmpty {
            return base + " " + normalizedText(folder)
        }
        return base
    }

    nonisolated private static func normalizedText(_ value: String) -> String {
        value.lowercased()
            .replacingOccurrences(of: "[^a-z0-9]+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
