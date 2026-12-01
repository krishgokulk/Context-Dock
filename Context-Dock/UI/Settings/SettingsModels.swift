import SwiftUI

enum SettingsPage: String, CaseIterable, Identifiable {
    case general
    case aiProviders
    case integrations
    case plugins
    case appPacks
    case extensionsGlobalWithSelection
    case extensionsGlobalWithoutSelection
    case extensionsCLIToolScope
    case extensionImport
    case frontmostAppAdapters
    case mediaActions
    case workflows
    case shortcutSheetWorkflows
    case permissions
    case appearance
    case hotkeys
    case dataStorage
    case updates
    case labs
    case advanced
    case about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "General"
        case .aiProviders: return "Ask & Providers"
        case .integrations: return "Apps & Integrations"
        case .plugins: return "Store / Packs"
        case .appPacks: return "App Packs"
        case .extensionsGlobalWithSelection: return "With Selection"
        case .extensionsGlobalWithoutSelection: return "Commands"
        case .extensionsCLIToolScope: return "CLI Tool Scope"
        case .extensionImport: return "Plugin Creator"
        case .frontmostAppAdapters: return "App Pack Actions"
        case .mediaActions: return "Act on this"
        case .workflows: return "Automation / Workflows"
        case .shortcutSheetWorkflows: return "Selection Scope"
        case .permissions: return "Privacy"
        case .appearance: return "Appearance"
        case .hotkeys: return "Hotkeys"
        case .dataStorage: return "Find"
        case .updates: return "Updates"
        case .labs: return "Labs"
        case .advanced: return "Advanced"
        case .about: return "About"
        }
    }

    var subtitle: String {
        switch self {
        case .general: return "Launch, layers, clipboard, and app behavior."
        case .aiProviders: return "Choose provider and verify model access."
        case .integrations: return "Installed macOS applications & per-app capabilities."
        case .plugins: return "Browse, discover, and install community packs & plugins."
        case .appPacks: return "Every app's actions, skills and tools, and the System packs — each on or off."
        case .extensionsGlobalWithSelection: return "Actions shown for selected text, files, URLs, and media."
        case .extensionsGlobalWithoutSelection: return "Always-available global commands."
        case .extensionsCLIToolScope: return "Pinned command-line tools available everywhere."
        case .extensionImport: return "Describe a plugin and draft it with AI, or write the manifest by hand."
        case .frontmostAppAdapters: return "Each app's App Pack and its actions."
        case .mediaActions: return "Actions for a selected image, video, audio file, or PDF."
        case .workflows: return "Context rules and automation flows."
        case .shortcutSheetWorkflows: return "Actions for the Selection Scope — share and act on selected text or files."
        case .permissions: return "Permissions, what DoraX can reach, and AI risk."
        case .appearance: return "Visual preferences for dock and panels."
        case .hotkeys: return "Global keyboard shortcuts and launcher bindings."
        case .dataStorage: return "Search folders, local indexes, backups, cache, and storage."
        case .updates: return "Version and update policy."
        case .labs: return "Experimental features, off by default."
        case .advanced: return "Developer metadata, menu cache, and diagnostics."
        case .about: return "App identity and build information."
        }
    }

    var icon: String {
        switch self {
        case .general: return "gearshape.fill"
        case .aiProviders: return "brain.head.profile"
        case .integrations: return "app.connected.to.app.below.fill"
        case .plugins: return "puzzlepiece.extension.fill"
        case .appPacks: return "shippingbox.fill"
        case .extensionsGlobalWithSelection: return "selection.pin.in.out"
        case .extensionsGlobalWithoutSelection: return "globe"
        case .extensionsCLIToolScope: return "terminal.fill"
        case .extensionImport: return "plus.app.fill"
        case .frontmostAppAdapters: return "app.connected.to.app.below.fill"
        case .mediaActions: return "photo.on.rectangle.angled"
        case .workflows: return "point.topleft.down.curvedto.point.bottomright.up"
        case .shortcutSheetWorkflows: return "command.square"
        case .permissions: return "lock.shield.fill"
        case .appearance: return "paintpalette.fill"
        case .hotkeys: return "keyboard.fill"
        case .dataStorage: return "internaldrive.fill"
        case .updates: return "arrow.down.circle.fill"
        case .labs: return "flask.fill"
        case .advanced: return "slider.horizontal.3"
        case .about: return "info.circle.fill"
        }
    }

    var color: Color {
        switch self {
        case .general: return .blue
        case .aiProviders: return .purple
        case .integrations: return .orange
        case .plugins: return .indigo
        case .appPacks: return .orange
        case .extensionsGlobalWithSelection: return .teal
        case .extensionsGlobalWithoutSelection: return .indigo
        case .extensionsCLIToolScope: return .green
        case .extensionImport: return .purple
        case .frontmostAppAdapters: return .orange
        case .mediaActions: return .pink
        case .workflows: return .red
        case .shortcutSheetWorkflows: return .red
        case .permissions: return .yellow
        case .appearance: return .cyan
        case .hotkeys: return .mint
        case .dataStorage: return .brown
        case .updates: return .blue
        case .labs: return .purple
        case .advanced: return .gray
        case .about: return .secondary
        }
    }

    var automationCategory: AutomationCategory? {
        switch self {
        case .extensionsGlobalWithSelection: return .contextTriggers
        case .extensionsGlobalWithoutSelection: return .systemCommands
        case .extensionsCLIToolScope: return .systemCommands
        case .frontmostAppAdapters: return .appActions
        case .workflows: return .contextTriggers
        case .shortcutSheetWorkflows: return .contextTriggers
        case .advanced: return .menuCache
        default: return nil
        }
    }
}

struct SettingsSidebarSection: Identifiable {
    let id: String
    let title: String
    let rows: [SettingsSidebarRow]
}

struct SettingsSidebarRow: Identifiable {
    let id: String
    let title: String
    let page: SettingsPage?
    let children: [SettingsPage]

    init(_ title: String, page: SettingsPage? = nil, children: [SettingsPage] = []) {
        self.id = page?.id ?? title
        self.title = title
        self.page = page
        self.children = children
    }
}

extension SettingsSidebarSection {
    /// B2 (#35): General · Hotkeys · Find · Ask & Providers · Act on this · Apps & Integrations ·
    /// Privacy · Labs · Updates · About, with Appearance, Store / Packs and Advanced kept beside
    /// their nearest page (owner 2026-12-01). Legacy page cases keep their rawValues for deep links.
    static let all: [SettingsSidebarSection] = [
        section("general", "General", [.general, .appearance, .hotkeys]),
        section("findAsk", "Find & Ask", [.dataStorage, .aiProviders]),
        section("act", "Act", [.mediaActions, .integrations, .plugins]),
        section("system", "System", [.permissions, .labs, .advanced, .updates, .about]),
    ]

    private static func section(_ id: String, _ title: String, _ pages: [SettingsPage]) -> SettingsSidebarSection {
        SettingsSidebarSection(id: id, title: title, rows: pages.map { SettingsSidebarRow($0.title, page: $0) })
    }
}
