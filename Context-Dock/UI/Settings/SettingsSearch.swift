// SettingsSearch.swift
// Context-Dock
//
// B2 (#35): every Settings page is findable from Global Context — "settings hotkeys" lists
// Settings › Hotkeys, and ↩ opens Settings on that page. "settings" alone lists every page.

import AppKit

enum SettingsSearch {
    static let kind = "settingsPage"
    static let section = "Settings"

    /// Words that name Settings itself rather than a page in it.
    private static let settingsWords: Set<String> = ["settings", "setting", "preferences", "preference", "prefs"]

    /// The pages the sidebar shows, in its order — the ones a user can reach.
    static var pages: [SettingsPage] {
        SettingsNavigation.destinations.flatMap { $0 }
    }

    /// What else a page answers to, beyond its title and subtitle.
    static func aliases(_ page: SettingsPage) -> [String] {
        switch page {
        case .general: return ["launch", "login", "startup", "clipboard"]
        case .aiProviders: return ["ask", "ai", "model", "models", "provider", "api", "key", "openai", "claude", "anthropic", "gemini", "ollama", "codex", "antigravity", "agy", "subscription"]
        case .integrations: return ["apps", "app", "pets", "pet", "integrations", "mcp", "connector"]
        case .plugins: return ["store", "packs", "plugins", "extensions", "install"]
        case .mcpServers: return ["mcp", "server", "servers", "rex", "sse", "stdio", "http", "protocol", "superlogical"]
        case .permissions: return ["permissions", "accessibility", "privacy", "automation", "security", "full", "disk", "access", "microphone", "browser", "safari"]
        case .appearance: return ["theme", "dark", "light", "look", "colour", "color"]
        case .hotkeys: return ["shortcut", "shortcuts", "keyboard", "keys", "hotkey", "hotkeys"]
        case .searchSources: return ["find", "index", "folders", "search"]
        case .receiptsHistory: return ["receipt", "receipts", "history", "audit", "runs", "run", "today", "actions", "activity", "verified", "verification", "trace"]
        case .dataStorage: return ["data", "storage", "backup", "cache", "memory", "pet", "pets", "remember", "facts"]
        case .updates: return ["update", "version", "upgrade"]
        case .mediaActions: return ["act", "media", "image", "video", "audio", "pdf", "selection"]
        case .labs: return ["labs", "experimental", "beta", "features"]
        case .advanced: return ["debug", "diagnostics", "developer", "logs"]
        case .about: return ["version", "build", "info"]
        case .feedback: return ["feedback", "report", "problem", "bug", "issue", "support", "turn", "turns"]
        default: return []
        }
    }

    /// The pages for what is typed: every page when the words only name Settings, else each
    /// page holding every other word as a prefix of its title, subtitle or aliases. A page's
    /// own name finds it without "settings" ("hotkeys"), so long as two letters are typed.
    static func matches(_ query: String) -> [SettingsPage] {
        let typed = GlobalQuery.words(query)
        guard query.trimmingCharacters(in: .whitespaces).count >= 2, !typed.isEmpty else { return [] }
        let asked = typed.filter { !settingsWords.contains($0) && !GlobalQuery.glueWords.contains($0) }
        if asked.isEmpty { return pages }
        return pages.filter { page in
            let hay = GlobalQuery.words("\(page.title) \(page.subtitle)") + aliases(page)
            return asked.allSatisfy { word in hay.contains { $0.hasPrefix(word) } }
        }
    }

    static func rows(for query: String, open: @escaping (SettingsPage) -> Void = SettingsSearch.open) -> [AppChatRow] {
        matches(query).map { page in
            var pill = DockPill(
                id: "settings-\(page.rawValue)", name: page.title, icon: page.icon, badge: nil,
                execute: { open(page) })
            pill.rankingKind = kind
            pill.resultSection = section
            pill.menuContext = "Settings · " + page.subtitle
            pill.searchTerms = ["settings", page.title.lowercased()] + aliases(page)
            return AppChatRow.dock(pill)
        }
    }

    /// Opens Settings on the page.
    static func open(_ page: SettingsPage) {
        // Defer one turn so the Corner prompt finishes dismissing and resigning its field
        // editor before Settings calls makeKeyAndOrderFront (avoids NSUndoReplaceCharacters
        // range crash when clearing the field synchronously on Return).
        DispatchQueue.main.async {
            AppDelegate.shared?.showSettings()
            // The settings window has to exist before it can be navigated.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                NotificationCenter.default.post(
                    name: .openSettingsPage, object: nil, userInfo: ["page": page.rawValue])
            }
        }
    }
}
