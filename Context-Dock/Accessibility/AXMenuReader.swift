//
//  AXMenuReader.swift
//  ILauncher
//
//  Reads the macOS menu bar for any running app via the Accessibility API
//  and clicks menu items without stealing focus from the target app.
//

import AppKit
import ApplicationServices
import OSLog

// MARK: - AXMenuItem

struct AXMenuItem: Identifiable {
    let id = UUID()
    var title: String
    var path: [String]          // Full path from root, e.g. ["File", "Export", "PDF…"]
    var isEnabled: Bool
    var element: AXUIElement
    var children: [AXMenuItem]
    var sourcePID: pid_t = 0            // Which app owns this item (0 = current frontmost)
    var sourceAppName: String = ""      // Display name of the source app
    var isAppleMenu: Bool = false       // True for universal Apple-menu items (System Settings, Sleep…)
    var image: NSImage? = nil           // Native icon from AXImage attribute, if available
    var hasLiveAvailability: Bool = true // false for persistent-cache placeholders

    // Keyboard shortcut read from kAXMenuItemCmdChar / kAXMenuItemCmdModifiers
    var shortcutChar: String? = nil     // e.g. "n", "t", "w"
    var shortcutModifiers: Int = 0      // 0=⌘  1=⇧⌘  2=⌥⌘  4=⌃⌘  8=no-command  16=fn/globe

    var isChecked: Bool = false  // AXMenuItemMarkChar is non-empty (✓ state)
    var resolvedFilePath: String? = nil  // Persistent cache inversion for document/recent-file menu rows.

    var isLeaf: Bool { children.isEmpty }
    var pathString: String { path.joined(separator: " › ") }

    /// Human-readable shortcut string shown on pill, e.g. "⌘T", "⇧⌘P", "⌘⌫"
    var shortcutDisplay: String? {
        MenuShortcutFormatter.display(char: shortcutChar, modifiers: shortcutModifiers)
    }
}

// MARK: - AXMenuReader

final class AXMenuReader {
    static let shared = AXMenuReader()

    /// Max items read per menu level — bounds the AX-IPC cost of huge dynamic menus.
    static let maxChildrenPerMenu = 120
    /// Browser menus whose recursive contents are skipped (dynamic URL lists surfaced
    /// natively by BrowserURLLibraryService). Matched case-insensitively by title.
    static let skipRecursionMenuTitles: Set<String> = ["history", "bookmarks"]

    static func shouldSkipRecursion(menuTitle: String, bundleIdentifier: String?) -> Bool {
        guard let bundleIdentifier else { return false }
        return AXContextReader.browserBundleIds.contains(bundleIdentifier)
            && skipRecursionMenuTitles.contains(menuTitle.lowercased())
    }
    /// The System Events walk of an app's whole menu bar, given the app's name. A seam so
    /// tests never run AppleScript; the app always uses `systemEventsMenuWalk`.
    typealias ScriptedMenuWalk = @Sendable (_ appName: String) -> (output: String?, error: String?)

    private let scriptedMenuWalk: ScriptedMenuWalk
    private let appNameForPID: (pid_t) -> String?
    private let axMenuTree: ((pid_t, Int) -> [AXMenuItem])?

    init(
        scriptedMenuWalk: @escaping ScriptedMenuWalk = { AXMenuReader.systemEventsMenuWalk(appName: $0) },
        appNameForPID: @escaping (pid_t) -> String? = AXMenuReader.runningAppName(for:),
        axMenuTree: ((pid_t, Int) -> [AXMenuItem])? = nil
    ) {
        self.scriptedMenuWalk = scriptedMenuWalk
        self.appNameForPID = appNameForPID
        self.axMenuTree = axMenuTree
    }

    nonisolated static func runningAppName(for pid: pid_t) -> String? {
        NSWorkspace.shared.runningApplications
            .first(where: { $0.processIdentifier == pid })?.localizedName
    }

    // MARK: - Structural cache

    private struct CacheEntry {
        var items: [AXMenuItem]
        var date:  Date
    }
    private var menuCache: [pid_t: CacheEntry] = [:]
    private var lastDebugMessage: [pid_t: String] = [:]
    private var lastMenuBarProbe: [pid_t: String] = [:]
    private let cacheMaxAge: TimeInterval = 60   // invalidate after 60 s or app switch

    // Global AX scan lock — AX API is serialized by the OS accessibility server.
    // Running two concurrent full-tree reads blocks both threads and freezes input.
    private var activeScanPID: pid_t = 0

    /// Like allMenuItems but returns the cached tree on repeat calls within 60 s.
    func cachedAllMenuItems(for pid: pid_t, maxDepth: Int = 6) -> [AXMenuItem] {
        if let entry = menuCache[pid],
           Date().timeIntervalSince(entry.date) < cacheMaxAge,
           !entry.items.isEmpty {
            return entry.items
        }
        let items = allMenuItems(for: pid, maxDepth: maxDepth)
        if !items.isEmpty {
            menuCache[pid] = CacheEntry(items: items, date: Date())
        } else {
            menuCache.removeValue(forKey: pid)
        }
        return items
    }

    /// Return a still-fresh cached menu tree if one already exists.
    /// Unlike `cachedAllMenuItems`, this never performs a new AX crawl.
    func peekCachedAllMenuItems(for pid: pid_t) -> [AXMenuItem] {
        guard let entry = menuCache[pid],
              Date().timeIntervalSince(entry.date) < cacheMaxAge,
              !entry.items.isEmpty else {
            return []
        }
        return entry.items
    }

    /// Re-read the full menu tree now and replace the structural cache.
    /// Use this for the frontmost app while the dock is visible; menu labels like
    /// Safari's "Show Bookmarks" / "Hide Bookmarks" can change without an app switch.
    func refreshAllMenuItems(for pid: pid_t, maxDepth: Int = 6) -> [AXMenuItem] {
        let items = allMenuItems(for: pid, maxDepth: maxDepth)
        if !items.isEmpty {
            menuCache[pid] = CacheEntry(items: items, date: Date())
        } else {
            menuCache.removeValue(forKey: pid)
        }
        return items
    }

    /// ⌘R (C12), both shells: forget what was read for `pid` — the structural cache and the
    /// last System Events walk — and read again. AX answers now; an empty AX tree starts a
    /// fresh walk off the main thread, whose rows arrive with `scriptedMenusDidLoad`. A
    /// non-empty read replaces the app's stored capabilities, so the list the shell rebuilds
    /// from them is the live menu.
    @discardableResult
    func rereadMenus(for pid: pid_t, maxDepth: Int = 6) -> [AXMenuItem] {
        menuCache.removeValue(forKey: pid)
        scriptedMenus.removeValue(forKey: pid)
        let items = refreshAllMenuItems(for: pid, maxDepth: maxDepth)
        if !items.isEmpty, let app = NSRunningApplication(processIdentifier: pid),
            !app.isTerminated
        {
            AppMenuCapabilityCache.shared.store(items: items, for: app, replace: true)
        }
        return items
    }

    /// The live Accessibility menu tree and nothing else: never the AppleScript walk that
    /// `allMenuItems` falls back to when AX comes back empty (Finder's unopened menus,
    /// Electron apps). That walk drives System Events over the whole menu bar — seconds of
    /// AppleScript — and a caller on the main thread that only tops up a cached list must
    /// not pay it: the Corner froze on → into Finder and then crashed in AppleScriptQueue
    /// (2026-09-26). Leaves the structural cache alone.
    func liveAXMenuItems(for pid: pid_t, maxDepth: Int = 6) -> [AXMenuItem] {
        activeScanPID = pid
        defer { if activeScanPID == pid { activeScanPID = 0 } }
        return flatten(menuTree(for: pid, maxDepth: maxDepth), includeGroups: true)
    }

    /// Some apps (notably Finder) only populate a top-level menu's children into the
    /// Accessibility tree once that menu is OPENED. A passive scan then sees only the top
    /// row (File, Edit, Go…) with empty children. This scan presses each top-level menu
    /// open, reads its now-populated children, then cancels it to close — so File/Edit/Go
    /// items (New Folder, Close Window, Save…) appear like any other app.
    ///
    /// The menus flash briefly on screen, so callers MUST cache the result with a long TTL
    /// (Finder's menu structure is stable) — this should run once per session, not per key.
    func refreshAllMenuItemsOpeningLazyMenus(for pid: pid_t, maxDepth: Int = 6) -> [AXMenuItem] {
        activeScanPID = pid
        defer { if activeScanPID == pid { activeScanPID = 0 } }
        guard let bar = menuBarElement(for: pid),
            let topItems = childElements(of: bar)
        else { return [] }
        let bundleIdentifier = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier

        var tree: [AXMenuItem] = []
        for (idx, item) in topItems.enumerated() {
            let title = strAttr(item, kAXTitleAttribute as CFString) ?? ""
            guard !title.isEmpty, title != "-" else { continue }
            // Skip the Apple menu (index 0) — opening it surfaces About/System Settings.
            let isApple = idx == 0

            let container = submenuContainer(for: item) ?? item
            var children = readChildren(
                of: container,
                path: [title], depth: 1, maxDepth: maxDepth,
                bundleIdentifier: bundleIdentifier)
            // TextEdit, Preview, and many document apps expose File's static children
            // immediately but populate its nested Open Recent branch only after File is
            // opened. Treat that as a narrow lazy-menu case; do not press every menu or
            // recurse through arbitrary dynamic branches during background warming.
            let needsRecentExpansion = containsUnexpandedRecentBranch(children)
            var didOpenTopLevelMenu = false
            if (children.isEmpty || needsRecentExpansion) && !isApple {
                // Open (populates lazy children), read, then cancel to close.
                AXUIElementPerformAction(item, kAXPressAction as CFString)
                usleep(25_000)
                children = readChildren(
                    of: container,
                    path: [title], depth: 1, maxDepth: maxDepth,
                    bundleIdentifier: bundleIdentifier)
                if needsRecentExpansion,
                   let recentBranch = firstUnexpandedRecentBranch(in: children)
                {
                    AXUIElementPerformAction(recentBranch.element, kAXPressAction as CFString)
                    usleep(25_000)
                    children = readChildren(
                        of: container,
                        path: [title], depth: 1, maxDepth: maxDepth,
                        bundleIdentifier: bundleIdentifier)
                }
                didOpenTopLevelMenu = true
            }
            if didOpenTopLevelMenu {
                var menuRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(item, "AXMenu" as CFString, &menuRef) == .success,
                    let menu = menuRef
                {
                    AXUIElementPerformAction(
                        unsafeBitCast(menu, to: AXUIElement.self), kAXCancelAction as CFString)
                } else {
                    AXUIElementPerformAction(item, kAXPressAction as CFString)
                }
            }

            let isEnabled = boolAttr(item, kAXEnabledAttribute as CFString) ?? true
            tree.append(
                AXMenuItem(
                    title: title, path: [title], isEnabled: isEnabled, element: item,
                    children: children, isAppleMenu: isApple, image: nil,
                    shortcutChar: nil, shortcutModifiers: 0, isChecked: false))
        }

        let items = flatten(tree, includeGroups: true)
        if !items.isEmpty {
            menuCache[pid] = CacheEntry(items: items, date: Date())
        }
        return items
    }

    /// Dynamic "Open Recent" branches are useful file facts, unlike most lazy menus.
    /// Keep this title set deliberately small: it bounds the scan to one additional press
    /// per app warm and avoids expanding large browser history/bookmark menus.
    private func containsUnexpandedRecentBranch(_ items: [AXMenuItem]) -> Bool {
        firstUnexpandedRecentBranch(in: items) != nil
    }

    private func firstUnexpandedRecentBranch(in items: [AXMenuItem]) -> AXMenuItem? {
        let recentTitles: Set<String> = [
            "open recent", "recent items", "recent documents", "recent files", "recent projects",
        ]
        for item in items {
            let normalized = item.title
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            if recentTitles.contains(normalized), item.children.isEmpty {
                return item
            }
            if let nested = firstUnexpandedRecentBranch(in: item.children) {
                return nested
            }
        }
        return nil
    }

    /// Force-evict a pid from the cache (call on app relaunch / app switch).
    func invalidateCache(for pid: pid_t) {
        menuCache.removeValue(forKey: pid)
    }

    func lastDebug(for pid: pid_t) -> String? {
        lastDebugMessage[pid]
    }

    /// Re-reads only `kAXEnabled` for each item using its stored AXUIElement ref.
    /// ≈20× faster than a full tree walk — no DFS, one attribute call per leaf.
    /// Returns a [UUID: Bool] map so callers can apply the diff without
    /// touching the AXUIElement across concurrency boundaries.
    func refreshEnabledStates(for items: [AXMenuItem]) -> [UUID: Bool] {
        var result = [UUID: Bool](minimumCapacity: items.count)
        for item in items {
            var ref: CFTypeRef?
            if AXUIElementCopyAttributeValue(
                item.element, kAXEnabledAttribute as CFString, &ref
            ) == .success, let n = ref as? NSNumber {
                result[item.id] = n.boolValue
            }
        }
        return result
    }

    // MARK: - Public API

    /// Read the full menu bar tree for an app by PID.
    /// maxDepth limits recursion to keep reads fast (4 covers File › Export › PDF…).
    func menuTree(for pid: pid_t, maxDepth: Int = 5) -> [AXMenuItem] {
        guard let bar = menuBarElement(for: pid) else { return [] }
        return readChildren(
            of: bar, path: [], depth: 0, maxDepth: maxDepth,
            bundleIdentifier: NSRunningApplication(processIdentifier: pid)?.bundleIdentifier)
    }

    /// One leaf item from a live top-menu read: title, any URL the item exposes (via
    /// AXURL or its AXHelp tooltip), the section (date-group submenu) it sits under, and
    /// a live element ref for AX-pressing it. Used to source history from the app's own
    /// History menu instead of reading its database (privacy-preserving).
    struct LiveMenuURLItem {
        let title: String
        let url: URL?
        let section: String?
        let element: AXUIElement
    }

    /// Targeted read of ONE top menu's leaf items (e.g. "History") with any URL each
    /// exposes. Bypasses the global History/Bookmarks recursion skip because it reads
    /// only that one menu and caps breadth, so it stays cheap. The menu is read
    /// passively from the AX tree — it does not open on screen.
    func liveMenuURLItems(
        for pid: pid_t, topMenuTitle: String, limit: Int = 80
    ) -> [LiveMenuURLItem] {
        guard let bar = menuBarElement(for: pid),
            let topItems = childElements(of: bar)
        else { return [] }
        let wanted = topMenuTitle.lowercased()
        guard let menu = topItems.first(where: {
            (strAttr($0, kAXTitleAttribute as CFString) ?? "").lowercased() == wanted
        }) else { return [] }

        var out: [LiveMenuURLItem] = []
        collectLiveMenuLeaves(
            of: submenuContainer(for: menu) ?? menu,
            section: nil, depth: 0, maxDepth: 3, limit: limit, into: &out)
        return out
    }

    private func collectLiveMenuLeaves(
        of parent: AXUIElement, section: String?, depth: Int, maxDepth: Int,
        limit: Int, into out: inout [LiveMenuURLItem]
    ) {
        guard depth < maxDepth, out.count < limit,
            let children = childElements(of: parent)
        else { return }
        for child in children {
            if out.count >= limit { break }
            let role = strAttr(child, kAXRoleAttribute as CFString) ?? ""
            let title = strAttr(child, kAXTitleAttribute as CFString) ?? ""
            if role == "AXMenu" {
                collectLiveMenuLeaves(
                    of: child, section: section, depth: depth, maxDepth: maxDepth,
                    limit: limit, into: &out)
                continue
            }
            guard !title.isEmpty, title != "-" else { continue }
            // A submenu (date group like "Today") → recurse using its title as section.
            if let sub = submenuContainerIfGroup(child) {
                collectLiveMenuLeaves(
                    of: sub, section: title, depth: depth + 1, maxDepth: maxDepth,
                    limit: limit, into: &out)
                continue
            }
            out.append(
                LiveMenuURLItem(
                    title: title, url: menuItemURL(child), section: section, element: child))
        }
    }

    /// Returns a submenu container only when the item actually has child rows (a real
    /// group), so leaf items with no children are treated as history entries.
    private func submenuContainerIfGroup(_ element: AXUIElement) -> AXUIElement? {
        if let children = childElements(of: element),
            children.contains(where: {
                (strAttr($0, kAXRoleAttribute as CFString) ?? "") == "AXMenuItem"
                    || (strAttr($0, kAXRoleAttribute as CFString) ?? "") == "AXMenu"
            })
        {
            return element
        }
        var ref: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, "AXMenu" as CFString, &ref) == .success,
            let menu = ref
        {
            return unsafeBitCast(menu, to: AXUIElement.self)
        }
        return nil
    }

    /// A menu item's URL if it exposes one — AXURL first, then an AXHelp tooltip that
    /// parses as an http(s) URL (how several browsers surface the page address).
    private func menuItemURL(_ element: AXUIElement) -> URL? {
        var ref: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXURLAttribute as CFString, &ref) == .success {
            if let url = ref as? URL, url.scheme == "http" || url.scheme == "https" { return url }
            if let s = ref as? String, let url = URL(string: s),
                url.scheme == "http" || url.scheme == "https" { return url }
        }
        if let help = strAttr(element, kAXHelpAttribute as CFString),
            let url = URL(string: help.trimmingCharacters(in: .whitespacesAndNewlines)),
            url.scheme == "http" || url.scheme == "https"
        {
            return url
        }
        return nil
    }

    /// Press a menu item element directly (navigates without opening the menu on screen).
    @discardableResult
    func pressMenuElement(_ element: AXUIElement) -> Bool {
        return AXUIElementPerformAction(element, kAXPressAction as CFString) == .success
    }

    /// Flatten the tree to all leaf menu items (no submenus), skipping separators.
    /// Falls back to AppleScript when AX returns an empty tree (Electron, Catalyst apps).
    var isScanningMenus: Bool { activeScanPID != 0 }

    func allMenuItems(for pid: pid_t, maxDepth: Int = 5) -> [AXMenuItem] {
        activeScanPID = pid
        defer { if activeScanPID == pid { activeScanPID = 0 } }
        let tree = axMenuTree?(pid, maxDepth) ?? menuTree(for: pid, maxDepth: maxDepth)
        let flattened = flatten(tree, includeGroups: true)
        let probe = lastMenuBarProbe[pid] ?? "probe unavailable"
        let trusted = AXIsProcessTrusted() ? "trusted" : "not_trusted"

        if !flattened.isEmpty {
            lastDebugMessage[pid] = "ax \(trusted), \(probe), tree \(flattened.count)"
            return flattened
        }

        // AX returned nothing (Electron, Catalyst). The System Events walk that reads those
        // menus runs off the main thread; until it lands, this returns what it last found.
        guard let scripted = scriptedMenuItemsOrStartWalk(for: pid) else {
            lastDebugMessage[pid] = "ax \(trusted), \(probe), tree 0, as_pending"
            return []
        }
        let scriptResult = scripted.error.map { "as_err:\($0)" } ?? "as_ok:\(scripted.items.count)"
        lastDebugMessage[pid] = "ax \(trusted), \(probe), tree 0, \(scriptResult)"
        return scripted.items
    }

    // MARK: - System Events fallback, off the main thread

    private struct ScriptedEntry {
        var items: [AXMenuItem]
        var error: String?
        var date: Date
    }
    private var scriptedMenus: [pid_t: ScriptedEntry] = [:]
    private var scriptedWalks: [pid_t: Task<Void, Never>] = [:]

    /// Posted on the main thread when a System Events walk has read an app's menus. The
    /// user info's `"pid"` is the app. The Dock and the Corner reload that app's menus.
    /// The poster (`object`) is the reader that ran the walk; the Dock and the Corner observe
    /// with `object: nil`, so they hear every reader.
    nonisolated static let scriptedMenusDidLoad = Notification.Name("AXMenuReader.scriptedMenusDidLoad")

    /// The last walk's result while it is fresh; otherwise starts a walk and returns nil.
    private func scriptedMenuItemsOrStartWalk(for pid: pid_t) -> ScriptedEntry? {
        if let entry = scriptedMenus[pid], Date().timeIntervalSince(entry.date) < cacheMaxAge {
            return entry
        }
        startScriptedMenuWalk(for: pid)
        return nil
    }

    /// The walk in flight for `pid`, if any — tests await it.
    func pendingScriptedMenuWalk(for pid: pid_t) -> Task<Void, Never>? {
        scriptedWalks[pid]
    }

    /// Walks the menu bar with System Events on `AppleScriptQueue`, never on the main thread,
    /// and publishes the result back here. It is seconds of AppleScript over the whole menu
    /// bar; run on the main thread it froze the Dock's field over Finder and VS Code.
    private func startScriptedMenuWalk(for pid: pid_t) {
        guard scriptedWalks[pid] == nil,
              let appName = appNameForPID(pid), !appName.isEmpty
        else { return }
        let walk = scriptedMenuWalk
        scriptedWalks[pid] = Task { [weak self] in
            let result = await withCheckedContinuation { continuation in
                AppleScriptQueue.shared.async {
                    continuation.resume(
                        returning: AXMenuReader.runScriptedMenuWalk(appName: appName, walk: walk))
                }
            }
            self?.scriptedMenuWalkFinished(pid: pid, output: result.output, error: result.error)
        }
    }

    /// The only way a scripted walk runs. Traps on the main thread so a regression shows up
    /// in Debug and in the tests rather than as a frozen field.
    nonisolated static func runScriptedMenuWalk(
        appName: String, walk: ScriptedMenuWalk
    ) -> (output: String?, error: String?) {
        dispatchPrecondition(condition: .notOnQueue(.main))
        return walk(appName)
    }

    private func scriptedMenuWalkFinished(pid: pid_t, output: String?, error: String?) {
        scriptedWalks[pid] = nil
        let bundleIdentifier = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
        let items = output.map {
            scriptedMenuItems(fromOutput: $0, pid: pid, bundleIdentifier: bundleIdentifier)
        } ?? []
        scriptedMenus[pid] = ScriptedEntry(
            items: items, error: items.isEmpty ? (error ?? "empty result") : error, date: Date())
        guard !items.isEmpty else { return }
        menuCache[pid] = CacheEntry(items: items, date: Date())
        if let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated {
            let name = app.localizedName ?? ""
            let stamped = items.map { item -> AXMenuItem in
                var item = item
                item.sourcePID = pid
                item.sourceAppName = name
                return item
            }
            AppMenuCapabilityCache.shared.store(items: stamped, for: app)
        }
        NotificationCenter.default.post(
            name: Self.scriptedMenusDidLoad, object: self, userInfo: ["pid": pid])
    }

    /// Search menu items by keyword — returns up to `maxResults` best matches.
    /// Only returns leaf (directly clickable) items; skips submenu containers and disabled items.
    func searchMenuItems(query: String, in pid: pid_t, maxResults: Int = 8) -> [AXMenuItem] {
        guard !query.isEmpty else { return [] }
        let q = query.lowercased()
        let all = allMenuItems(for: pid)
        let matches = all.filter { item in
            guard item.isLeaf, item.isEnabled else { return false }  // skip containers + disabled
            return item.title.lowercased().contains(q) ||
                   item.path.contains { $0.lowercased().contains(q) }
        }
        return Array(matches.sorted {
            // Title matches rank higher than path-only matches
            let aTitle = $0.title.lowercased().contains(q) ? 0 : 1
            let bTitle = $1.title.lowercased().contains(q) ? 0 : 1
            if aTitle != bTitle { return aTitle < bTitle }
            return $0.path.count < $1.path.count // prefer shallower items
        }.prefix(maxResults))
    }

    func menuItem(path: [String], in pid: pid_t, refresh: Bool = false, maxDepth: Int = 6) -> AXMenuItem? {
        let target = normalizedPath(path)
        guard !target.isEmpty else { return nil }
        let items =
            refresh
            ? refreshAllMenuItems(for: pid, maxDepth: maxDepth)
            : cachedAllMenuItems(for: pid, maxDepth: maxDepth)
        return items.first { normalizedPath($0.path) == target }
    }

    /// Click a menu item identified by its path (case-insensitive).
    /// Example: ["File", "New Tab"]  or  ["Develop", "Show Web Inspector"]
    /// Must be called from a background thread — uses Thread.sleep for menu open timing.
    ///
    /// `activatesApp` brings the app forward first. A menu press only lands on the frontmost
    /// app, so the UI lane (the default) must activate. The data lane never steals focus
    /// (plan §2a rule 1), so its callers pass `false`.
    @discardableResult
    func clickMenuItem(path: [String], in pid: pid_t, activatesApp: Bool = true) -> Bool {
        if activatesApp,
            let app = NSWorkspace.shared.runningApplications.first(where: { $0.processIdentifier == pid })
        {
            _ = app.activate(options: [.activateIgnoringOtherApps])
            Thread.sleep(forTimeInterval: 0.08)
        }
        guard let bar = menuBarElement(for: pid) else { return false }
        return traverse(element: bar, path: path)
    }

    /// Whether a menu path exists, without pressing anything.
    ///
    /// `unknown` is the important case: AX cannot see inside a submenu that has never
    /// been opened, so a path whose parent is present but whose contents are unreadable
    /// is genuinely undecidable. Reporting those as "exists" made every Safari-family
    /// app look like it had our extension installed — every app has an Edit menu — so
    /// each action opened that menu on screen only to find nothing there.
    enum MenuItemPresence {
        case present
        case absent
        case unknown
    }

    func menuItemPresence(path: [String], in pid: pid_t) -> MenuItemPresence {
        guard let bar = menuBarElement(for: pid) else { return .absent }
        return presence(element: bar, path: path)
    }

    /// Lenient form: anything not provably absent counts as existing.
    func menuItemExists(path: [String], in pid: pid_t) -> Bool {
        menuItemPresence(path: path, in: pid) != .absent
    }

    private func presence(element: AXUIElement, path: [String]) -> MenuItemPresence {
        guard !path.isEmpty else { return .absent }
        let target = path[0].lowercased()
        let rest   = Array(path.dropFirst())

        let container = submenuContainer(for: element) ?? element
        guard let children = childElements(of: container), !children.isEmpty else { return .absent }

        var sawUnknown = false
        for child in children {
            let role  = strAttr(child, kAXRoleAttribute as CFString) ?? ""
            let title = strAttr(child, kAXTitleAttribute as CFString) ?? ""

            if role == "AXMenu" {
                switch presence(element: child, path: path) {
                case .present: return .present
                case .unknown: sawUnknown = true
                case .absent: break
                }
                continue
            }
            guard title.lowercased() == target else { continue }
            if rest.isEmpty { return .present }

            if let menuContainer = submenuContainer(for: child),
               let kids = childElements(of: menuContainer), !kids.isEmpty {
                switch presence(element: menuContainer, path: rest) {
                case .present: return .present
                case .unknown: sawUnknown = true
                // Submenu is populated and the item simply is not in it.
                case .absent: break
                }
                continue
            }
            // Never opened, so its contents are unreadable — undecidable, not present.
            sawUnknown = true
        }
        return sawUnknown ? .unknown : .absent
    }

    @discardableResult
    /// Close any menu this app has left open.
    ///
    /// A failed menu click leaves the menu bar open on screen — Safari sat with
    /// Edit ▸ Extension Actions hanging open, highlighting whatever happened to be first,
    /// because the item being looked for was not there and nothing dismissed what the
    /// search had opened. Whatever opened a menu is responsible for closing it.
    func dismissOpenMenus(in pid: pid_t) {
        guard let menuBar = menuBarElement(for: pid) else { return }
        for item in childElements(of: menuBar) ?? [] {
            var menuRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(item, "AXMenu" as CFString, &menuRef) == .success,
                let menu = menuRef
            else { continue }
            AXUIElementPerformAction(
                unsafeBitCast(menu, to: AXUIElement.self), kAXCancelAction as CFString)
        }
    }

    func clickMenuItemReliably(path: [String], in pid: pid_t, activatesApp: Bool = true) -> Bool {
        if clickMenuItem(path: path, in: pid, activatesApp: activatesApp) { return true }
        return clickMenuItemViaSystemEvents(path: path, in: pid)
    }

    /// Reliably checks whether a menu item is enabled.
    ///
    /// macOS AppKit validates menu items (`validateMenuItem:`) lazily on the responder chain
    /// only when menus are active or open. A static Accessibility scan can therefore report
    /// `kAXEnabled = false` for perfectly valid commands (e.g. TextEdit's `Export as PDF…`).
    /// This queries System Events to obtain Cocoa's true dynamic enabled state.
    func isMenuItemEnabledReliably(path: [String], in pid: pid_t) -> Bool {
        if let app = NSWorkspace.shared.runningApplications.first(where: {
            $0.processIdentifier == pid && !$0.isTerminated
        }) {
            _ = app.activate(options: [.activateIgnoringOtherApps])
            Thread.sleep(forTimeInterval: 0.05)
            if let appName = app.localizedName, !appName.isEmpty {
                if let enabled = isMenuItemEnabledViaSystemEvents(path: path, appName: appName) {
                    return enabled
                }
            }
        }
        if let item = menuItem(path: path, in: pid) {
            return item.isEnabled
        }
        return false
    }

    // MARK: - Private — tree reading

    private func readChildren(
        of parent: AXUIElement, path: [String], depth: Int, maxDepth: Int,
        bundleIdentifier: String?
    ) -> [AXMenuItem] {
        guard depth < maxDepth else { return [] }
        guard let children = childElements(of: parent) else { return [] }

        var result: [AXMenuItem] = []
        var readCount = 0
        for child in children {
            // Bound per-level breadth. Browser History/Bookmarks menus hold thousands of
            // entries; without a cap each one costs several AX IPC reads and stalls the
            // dock when the browser is frontmost.
            if readCount >= Self.maxChildrenPerMenu { break }
            let role  = strAttr(child, kAXRoleAttribute as CFString) ?? ""
            let title = strAttr(child, kAXTitleAttribute as CFString) ?? ""

            // AXMenu containers are transparent wrappers — recurse without adding a level
            if role == "AXMenu" {
                result += readChildren(
                    of: child, path: path, depth: depth, maxDepth: maxDepth,
                    bundleIdentifier: bundleIdentifier)
                continue
            }

            // Skip separators and unnamed items
            guard !title.isEmpty, title != "-" else { continue }
            readCount += 1

            let isEnabled  = boolAttr(child, kAXEnabledAttribute as CFString) ?? true
            let childPath  = path + [title]
            // Do NOT walk huge dynamic browser menus — History and Bookmarks hold
            // thousands of URL rows read over slow AX IPC, and DoraX already surfaces
            // browser history/bookmarks natively (BrowserURLLibraryService). The menu
            // item itself still appears; only its recursive contents are skipped. Other
            // apps may use History for their primary commands, so recurse normally there.
            // Skipped, its pages are — but its fixed commands are read, one level and no
            // deeper: "Show Personal History ⌘Y" was never searchable, so "safari history"
            // led with "Clear History…" (owner 2026-10-17).
            let subItems: [AXMenuItem] =
                Self.shouldSkipRecursion(
                    menuTitle: title, bundleIdentifier: bundleIdentifier)
                ? (depth + 1 < maxDepth
                    ? readChildren(of: submenuContainer(for: child) ?? child,
                                   path: childPath,
                                   depth: depth + 1,
                                   maxDepth: depth + 2,
                                   bundleIdentifier: bundleIdentifier)
                        .filter { BrowserStableMenuCommand.isStable(title: $0.title) }
                    : [])
                : readChildren(of: submenuContainer(for: child) ?? child,
                               path: childPath,
                               depth: depth + 1,
                               maxDepth: maxDepth,
                               bundleIdentifier: bundleIdentifier)

            // Read keyboard shortcut and checked state from AX attributes
            let shortcutChar      = strAttr(child, "AXMenuItemCmdChar" as CFString)
            let shortcutModifiers = intAttr(child, "AXMenuItemCmdModifiers" as CFString) ?? 0
            let markChar          = strAttr(child, "AXMenuItemMarkChar" as CFString)
            let isChecked         = markChar != nil && !markChar!.isEmpty

            // Read native menu item icon via AXImage
            var menuImage: NSImage? = nil
            var imgRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(child, "AXImage" as CFString, &imgRef) == .success {
                if let img = imgRef as? NSImage {
                    menuImage = img
                } else if let cgImg = imgRef {
                    // Some apps return a CGImage wrapped in CFTypeRef
                    let typeID = CFGetTypeID(cgImg)
                    if typeID == CGImage.typeID {
                        let cg = unsafeBitCast(cgImg, to: CGImage.self)
                        menuImage = NSImage(cgImage: cg, size: NSSize(width: 16, height: 16))
                    }
                }
            }

            // Apple menu is depth-0, path[0] == "" (the  title)
            let isApple = path.isEmpty || (path.count == 1 && path[0].isEmpty)

            result.append(AXMenuItem(
                title: title,
                path: childPath,
                isEnabled: isEnabled,
                element: child,
                children: subItems,
                isAppleMenu: isApple,
                image: menuImage,
                shortcutChar: (shortcutChar?.isEmpty == false) ? shortcutChar : nil,
                shortcutModifiers: shortcutModifiers,
                isChecked: isChecked
            ))
        }
        return result
    }

    private func menuBarElement(for pid: pid_t) -> AXUIElement? {
        let appElement = AXUIElementCreateApplication(pid)
        var appRef: CFTypeRef?
        let appResult = AXUIElementCopyAttributeValue(appElement, kAXMenuBarAttribute as CFString, &appRef)
        if appResult == .success, let resolved = appRef {
            lastMenuBarProbe[pid] = "appMenuBar success"
            return unsafeBitCast(resolved, to: AXUIElement.self)
        }
        lastMenuBarProbe[pid] = "appMenuBar \(appResult.rawValue)"
        return nil
    }

    /// The System Events walk itself. Only ever called through `runScriptedMenuWalk`.
    nonisolated static func systemEventsMenuWalk(appName: String) -> (output: String?, error: String?) {
        dispatchPrecondition(condition: .notOnQueue(.main))
        let escapedName = appName.replacingOccurrences(of: "\"", with: "\\\"")
        let script = """
        on walkMenu(theMenu, prefixText)
            set outLines to {}
            try
                set itemList to every menu item of theMenu
            on error
                return outLines
            end try
            repeat with mi in itemList
                try
                    tell mi
                        set itemName to (name as text)
                        if itemName is not "" and itemName is not "-" then
                            set isEnabled to true
                            try
                                set isEnabled to enabled
                            end try
                            set enabledFlag to "1"
                            if isEnabled is false then set enabledFlag to "0"
                            set end of outLines to (prefixText & itemName & "|||" & enabledFlag)
                            try
                                set outLines to outLines & my walkMenu(menu 1, prefixText & itemName & " > ")
                            end try
                        end if
                    end tell
                end try
            end repeat
            return outLines
        end walkMenu

        tell application "System Events"
            tell process "\(escapedName)"
                set outLines to {}
                try
                    set topItems to every menu bar item of menu bar 1
                on error
                    return ""
                end try
                repeat with mbi in topItems
                    try
                        set menuName to (name of mbi as text)
                        if menuName is not "" then
                            set end of outLines to (menuName & "|||1")
                            try
                                set outLines to outLines & my walkMenu(menu 1 of mbi, menuName & " > ")
                            end try
                        end if
                    end try
                end repeat
                set AppleScript's text item delimiters to linefeed
                return outLines as text
            end tell
        end tell
        """

        return runAppleScript(script) ?? runOsaScriptProcess(script)
    }

    private func scriptedMenuItems(
        fromOutput raw: String,
        pid: pid_t,
        bundleIdentifier: String?
    ) -> [AXMenuItem] {
        let appElement = AXUIElementCreateApplication(pid)
        return raw
            .components(separatedBy: .newlines)
            .compactMap { line -> AXMenuItem? in
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return nil }
                let parts = trimmed.components(separatedBy: "|||")
                guard let rawPath = parts.first?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !rawPath.isEmpty else { return nil }
                let path = rawPath
                    .components(separatedBy: " > ")
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                guard let title = path.last, !title.isEmpty else { return nil }
                if let topMenu = path.first,
                   path.count > 1,
                   Self.shouldSkipRecursion(menuTitle: topMenu, bundleIdentifier: bundleIdentifier),
                   !BrowserStableMenuCommand.isStable(title: title)
                {
                    return nil
                }
                let enabled = (parts.count > 1 ? Int(parts[1]) : 1) != 0
                return AXMenuItem(
                    title: title,
                    path: path,
                    isEnabled: enabled,
                    element: appElement,
                    children: [],
                    isAppleMenu: path.first == "Apple",
                    shortcutChar: nil,
                    shortcutModifiers: 0
                )
            }
    }

    nonisolated private static func runAppleScript(_ source: String) -> (output: String?, error: String?)? {
        var error: NSDictionary?
        guard let script = NSAppleScript(source: source) else { return (nil, "failed to compile AppleScript") }
        let result = script.executeSerialized(error: &error)
        if let error {
            let message = error[NSAppleScript.errorMessage] as? String
                ?? error.description
            return (nil, message)
        }
        return (result.stringValue, nil)
    }

    nonisolated private static func runOsaScriptProcess(_ source: String) -> (output: String?, error: String?) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", source]

        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        process.standardInput = FileHandle.nullDevice

        do { try process.run() } catch { return (nil, error.localizedDescription) }
        let grp = DispatchGroup()
        let outBox = NSMutableData(); let errBox = NSMutableData()
        grp.enter(); Thread.detachNewThread { outBox.setData(stdout.fileHandleForReading.readDataToEndOfFile()); grp.leave() }
        grp.enter(); Thread.detachNewThread { errBox.setData(stderr.fileHandleForReading.readDataToEndOfFile()); grp.leave() }
        grp.enter(); Thread.detachNewThread { process.waitUntilExit(); grp.leave() }
        grp.wait()

        let out = String(data: outBox as Data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let err = String(data: errBox as Data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if process.terminationStatus == 0 {
            return (out, err?.isEmpty == false ? err : nil)
        }
        return (out, err ?? "osascript exit \(process.terminationStatus)")
    }

    private func clickMenuItemViaSystemEvents(path: [String], in pid: pid_t) -> Bool {
        let cleanPath = path
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard cleanPath.count >= 2,
              let app = NSWorkspace.shared.runningApplications.first(where: {
                  $0.processIdentifier == pid && !$0.isTerminated
              }),
              let appName = app.localizedName,
              !appName.isEmpty
        else { return false }

        let appNameLiteral = appleScriptStringLiteral(appName)
        let pathList = cleanPath.map(appleScriptStringLiteral).joined(separator: ", ")
        let script = """
        tell application "System Events"
            tell process \(appNameLiteral)
                set frontmost to true
                set pathParts to {\(pathList)}
                set topName to item 1 of pathParts
                set currentMenu to menu 1 of menu bar item topName of menu bar 1
                repeat with i from 2 to (count of pathParts)
                    set itemName to item i of pathParts
                    if i is (count of pathParts) then
                        click menu item itemName of currentMenu
                    else
                        set currentMenu to menu 1 of menu item itemName of currentMenu
                    end if
                end repeat
            end tell
        end tell
        """

        let result = Self.runAppleScript(script) ?? Self.runOsaScriptProcess(script)
        return result.error == nil
    }

    private func isMenuItemEnabledViaSystemEvents(path: [String], appName: String) -> Bool? {
        let cleanPath = path
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard cleanPath.count >= 2 else { return nil }

        let appNameLiteral = appleScriptStringLiteral(appName)
        let pathList = cleanPath.map(appleScriptStringLiteral).joined(separator: ", ")
        let script = """
        tell application "System Events"
            try
                tell process \(appNameLiteral)
                    set frontmost to true
                    delay 0.05
                    set pathParts to {\(pathList)}
                    set topName to item 1 of pathParts
                    set currentMenu to menu 1 of menu bar item topName of menu bar 1
                    repeat with i from 2 to (count of pathParts)
                        set itemName to item i of pathParts
                        if i is (count of pathParts) then
                            try
                                return (enabled of menu item itemName of currentMenu)
                            on error
                                repeat with mi in (every menu item of currentMenu)
                                    set n to (name of mi as text)
                                    if n is itemName or n is (itemName & "…") or (itemName is (n & "…")) then
                                        return (enabled of mi)
                                    end if
                                end repeat
                                return "error"
                            end try
                        else
                            set currentMenu to menu 1 of menu item itemName of currentMenu
                        end if
                    end repeat
                end tell
            on error
                return "error"
            end try
        end tell
        """
        let result = Self.runAppleScript(script) ?? Self.runOsaScriptProcess(script)
        guard let output = result.output?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else {
            return nil
        }
        if output == "true" { return true }
        if output == "false" { return false }
        return nil
    }

    private func appleScriptStringLiteral(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }

    private func attributeElement(_ element: AXUIElement, attribute: CFString) -> AXUIElement? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &ref) == .success,
              let resolved = ref else { return nil }
        return unsafeBitCast(resolved, to: AXUIElement.self)
    }

    private func childElements(of element: AXUIElement) -> [AXUIElement]? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &ref) == .success else {
            return nil
        }
        return ref as? [AXUIElement]
    }

    /// Some apps expose submenu contents under AXMenu instead of AXChildren on the menu bar item itself.
    private func submenuContainer(for element: AXUIElement) -> AXUIElement? {
        if let children = childElements(of: element), !children.isEmpty {
            return element
        }
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, "AXMenu" as CFString, &ref) == .success,
              let menu = ref else { return nil }
        return unsafeBitCast(menu, to: AXUIElement.self)
    }

    private func flatten(_ items: [AXMenuItem], includeGroups: Bool = false) -> [AXMenuItem] {
        var out: [AXMenuItem] = []
        for item in items {
            if includeGroups || item.isLeaf { out.append(item) }
            if !item.children.isEmpty {
                out += flatten(item.children, includeGroups: includeGroups)
            }
        }
        return out
    }

    private func dedupeKey(for path: [String]) -> String {
        path.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
            .joined(separator: " > ")
    }

    private func normalizedPath(_ path: [String]) -> String {
        path
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
            .joined(separator: " > ")
    }

    /// Targeted single-path live AX probe (<5ms, zero full-tree crawl, never opens menus or runs
    /// AppleScript). Walks only the exact `path` segments (e.g. `["Edit", "Copy"]`) to read live
    /// `AXEnabled` and `AXMenuItemMarkChar` (`✓` toggle state).
    func probeMenuItemState(path: [String], pid: pid_t) -> (isEnabled: Bool, isChecked: Bool)? {
        guard pid > 0, !path.isEmpty, AXIsProcessTrusted(),
              let menuBar = menuBarElement(for: pid)
        else { return nil }
        return probeElement(in: menuBar, path: path)
    }

    private func probeElement(
        in element: AXUIElement,
        path: [String]
    ) -> (isEnabled: Bool, isChecked: Bool)? {
        guard let targetRaw = path.first else { return nil }
        let target = Self.normalizeProbeTitle(targetRaw)
        let rest = Array(path.dropFirst())
        let container = submenuContainer(for: element) ?? element
        guard let children = childElements(of: container), !children.isEmpty else { return nil }

        for child in children {
            let role = strAttr(child, kAXRoleAttribute as CFString) ?? ""
            if role == "AXMenu" {
                if let found = probeElement(in: child, path: path) { return found }
                continue
            }
            let title = strAttr(child, kAXTitleAttribute as CFString) ?? ""
            guard Self.normalizeProbeTitle(title) == target else { continue }
            if rest.isEmpty {
                let enabled = boolAttr(child, kAXEnabledAttribute as CFString) ?? true
                let mark = strAttr(child, "AXMenuItemMarkChar" as CFString) ?? ""
                return (isEnabled: enabled, isChecked: !mark.isEmpty)
            }
            return probeElement(in: submenuContainer(for: child) ?? child, path: rest)
        }
        return nil
    }

    private static func normalizeProbeTitle(_ raw: String) -> String {
        raw.replacingOccurrences(of: "…", with: "")
            .replacingOccurrences(of: "...", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
    }

    // MARK: - Private — clicking

    /// Recursively descend the AX tree matching path components to item titles.
    @discardableResult
    private func traverse(element: AXUIElement, path: [String]) -> Bool {
        guard !path.isEmpty else { return false }
        let target = path[0].lowercased()
        let rest   = Array(path.dropFirst())

        let container = submenuContainer(for: element) ?? element
        guard let children = childElements(of: container), !children.isEmpty else { return false }

        for child in children {
            let role  = strAttr(child, kAXRoleAttribute as CFString) ?? ""
            let title = strAttr(child, kAXTitleAttribute as CFString) ?? ""

            // AXMenu containers are transparent — pass through without consuming a path level
            if role == "AXMenu" {
                if traverse(element: child, path: path) { return true }
                continue
            }

            guard title.lowercased() == target else { continue }

            if rest.isEmpty {
                // Reached the target — press it
                return AXUIElementPerformAction(child, kAXPressAction as CFString) == .success
            }

            // Open this submenu and wait for children to appear (retry up to 150 ms)
            AXUIElementPerformAction(child, kAXPressAction as CFString)
            var waited: TimeInterval = 0
            while waited < 0.15 {
                Thread.sleep(forTimeInterval: 0.04)
                waited += 0.04
                if let menuContainer = submenuContainer(for: child),
                   let kids = childElements(of: menuContainer),
                   !kids.isEmpty {
                    break
                }
            }
            return traverse(element: submenuContainer(for: child) ?? child, path: rest)
        }
        return false
    }

    // MARK: - AX attribute helpers

    private func strAttr(_ el: AXUIElement, _ attr: CFString) -> String? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attr, &ref) == .success else { return nil }
        return ref as? String
    }

    private func boolAttr(_ el: AXUIElement, _ attr: CFString) -> Bool? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attr, &ref) == .success else { return nil }
        if let n = ref as? NSNumber { return n.boolValue }
        return nil
    }

    private func intAttr(_ el: AXUIElement, _ attr: CFString) -> Int? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attr, &ref) == .success else { return nil }
        if let n = ref as? NSNumber { return n.intValue }
        return nil
    }

    // MARK: - Shortcut execution

    /// Execute a menu item via its keyboard shortcut — faster than AX menu traversal.
    /// Sends a CGEvent directly to the target process. Call from background thread after app activation.
    /// Returns false if the key code is unknown (caller should fall back to AX menu click).
    @discardableResult
    func executeShortcut(char: String, modifiers: Int, in pid: pid_t) -> Bool {
        guard let src = CGEventSource(stateID: .hidSystemState),
              let ch = char.unicodeScalars.first else { return false }

        var cgMods: CGEventFlags = []
        if modifiers & 8 == 0 { cgMods.insert(.maskCommand) }  // bit 3 set = no-command shortcut
        if modifiers & 1 != 0 { cgMods.insert(.maskShift) }
        if modifiers & 2 != 0 { cgMods.insert(.maskAlternate) }
        if modifiers & 4 != 0 { cgMods.insert(.maskControl) }
        if modifiers & 16 != 0 { cgMods.insert(.maskSecondaryFn) }

        let keyCode = MenuShortcutFormatter.virtualKeyCode(for: ch.value)
        guard keyCode != 0xFFFF else { return false }  // unsupported key — let caller fall back

        // Post through the global HID stream, not postToPid: many apps ignore postToPid for
        // command-key equivalents (Xcode ⌘., etc.), so the event silently no-ops while we
        // still report success — which then blocks the AX-click fallback. Callers activate the
        // target app before invoking this, so the frontmost app receives the keystroke.
        guard let down = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: true),
            let up = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: false)
        else { return false }
        down.flags = cgMods
        up.flags = cgMods
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        return true
    }

    /// Execute a shortcut through the normal HID event stream. Use only after
    /// target app has been activated; some apps ignore postToPid for command
    /// equivalents such as Xcode's Stop (⌘.).
    @discardableResult
    func executeShortcutToFrontmost(char: String, modifiers: Int) -> Bool {
        guard let src = CGEventSource(stateID: .hidSystemState),
              let ch = char.unicodeScalars.first else { return false }

        var cgMods: CGEventFlags = []
        if modifiers & 8 == 0 { cgMods.insert(.maskCommand) }
        if modifiers & 1 != 0 { cgMods.insert(.maskShift) }
        if modifiers & 2 != 0 { cgMods.insert(.maskAlternate) }
        if modifiers & 4 != 0 { cgMods.insert(.maskControl) }
        if modifiers & 16 != 0 { cgMods.insert(.maskSecondaryFn) }

        let keyCode = MenuShortcutFormatter.virtualKeyCode(for: ch.value)
        guard keyCode != 0xFFFF else { return false }

        if let down = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: true),
           let up = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: false) {
            down.flags = cgMods
            up.flags = cgMods
            down.post(tap: .cghidEventTap)
            up.post(tap: .cghidEventTap)
            return true
        }
        return false
    }

}
