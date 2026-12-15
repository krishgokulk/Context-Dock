import SwiftUI

enum SettingsPage: String, CaseIterable, Identifiable {
    case general
    case aiProviders
    case integrations
    case plugins
    case mcpServers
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
    case crashAndUsage
    case appearance
    case hotkeys
    case searchSources
    case receiptsHistory
    case dataStorage
    case updates
    case labs
    case advanced
    case about
    case feedback

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "General"
        case .aiProviders: return "AI Providers"
        case .integrations: return "Apps & Integrations"
        case .plugins: return "Packs"
        case .mcpServers: return "MCP Servers"
        case .appPacks: return "App Packs"
        case .extensionsGlobalWithSelection: return "With Selection"
        case .extensionsGlobalWithoutSelection: return "Commands"
        case .extensionsCLIToolScope: return "CLI Tool Scope"
        case .extensionImport: return "Plugin Creator"
        case .frontmostAppAdapters: return "App Pack Actions"
        case .mediaActions: return "Act on this"
        case .workflows: return "Automation / Workflows"
        case .shortcutSheetWorkflows: return "Selection Scope"
        case .permissions: return "Privacy & Permissions"
        case .crashAndUsage: return "Crash & Usage"
        case .appearance: return "Appearance"
        case .hotkeys: return "Shortcuts"
        case .searchSources: return "Search & Actions"
        case .receiptsHistory: return "Receipts & History"
        case .dataStorage: return "Storage & Backups"
        case .updates: return "Updates"
        case .labs: return "Labs"
        case .advanced: return "Advanced"
        case .about: return "About"
        case .feedback: return "Feedback"
        }
    }

    var sectionTitle: String {
        self == .searchSources ? "Search Sources" : title
    }

    var subtitle: String {
        switch self {
        case .general: return "Launch, layers, clipboard, and app behavior."
        case .aiProviders: return "Choose provider and verify model access."
        case .integrations: return "Installed macOS applications & per-app capabilities."
        case .plugins: return "Browse, discover, and install community packs & plugins."
        case .mcpServers: return "Manage stdio and HTTP+SSE MCP servers, tokens, and app links."
        case .appPacks: return "Every app's actions, skills and tools, and the System packs — each on or off."
        case .extensionsGlobalWithSelection: return "Actions shown for selected text, files, URLs, and media."
        case .extensionsGlobalWithoutSelection: return "Always-available global commands."
        case .extensionsCLIToolScope: return "Pinned command-line tools available everywhere."
        case .extensionImport: return "Describe a plugin and draft it with AI, or write the manifest by hand."
        case .frontmostAppAdapters: return "Each app's App Pack and its actions."
        case .mediaActions: return "Actions for a selected image, video, audio file, or PDF."
        case .workflows: return "Context rules and automation flows."
        case .shortcutSheetWorkflows: return "Actions for the Selection Scope — share and act on selected text or files."
        case .permissions: return "What leaves your Mac, and what DoraX can reach."
        case .crashAndUsage: return "Opt-in crash diagnostics, crash-free rate, and anonymous feature counts."
        case .appearance: return "Visual preferences for dock and panels."
        case .hotkeys: return "Global keyboard shortcuts and launcher bindings."
        case .searchSources: return "Choose where to search and manage your actions."
        case .receiptsHistory: return "What DoraX did today and recent runs, with status and verification."
        case .dataStorage: return "Local data, cache, and backups."
        case .updates: return "Version and update policy."
        case .labs: return "Experimental features, off by default."
        case .advanced: return "Developer metadata, menu cache, and diagnostics."
        case .about: return "App identity and build information."
        case .feedback: return "Report a problem and preview what is sent, with an optional turn-log excerpt."
        }
    }

    var icon: String {
        switch self {
        case .general: return "gearshape.fill"
        case .aiProviders: return "brain.head.profile"
        case .integrations: return "app.connected.to.app.below.fill"
        case .plugins: return "puzzlepiece.extension.fill"
        case .mcpServers: return "server.rack"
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
        case .crashAndUsage: return "waveform.path.ecg.rectangle.fill"
        case .appearance: return "paintpalette.fill"
        case .hotkeys: return "keyboard.fill"
        case .searchSources: return "magnifyingglass"
        case .receiptsHistory: return "checklist.checked"
        case .dataStorage: return "internaldrive.fill"
        case .updates: return "arrow.down.circle.fill"
        case .labs: return "flask.fill"
        case .advanced: return "slider.horizontal.3"
        case .about: return "info.circle.fill"
        case .feedback: return "exclamationmark.bubble.fill"
        }
    }

    var color: Color {
        switch self {
        case .general: return .blue
        case .aiProviders: return .purple
        case .integrations: return .orange
        case .plugins: return .indigo
        case .mcpServers: return .orange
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
        case .crashAndUsage: return .green
        case .appearance: return .cyan
        case .hotkeys: return .mint
        case .searchSources, .dataStorage: return .brown
        case .receiptsHistory: return .teal
        case .updates: return .blue
        case .labs: return .purple
        case .advanced: return .gray
        case .about: return .secondary
        case .feedback: return .orange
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

extension SettingsPage: Sendable {}

struct SettingsSidebarSection: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let pages: [SettingsPage]
}

enum SettingsNavigation {
    static let destinations: [[SettingsPage]] = [
        [.general, .about, .updates, .feedback],
        [.appearance],
        [.hotkeys],
        [.searchSources, .extensionsGlobalWithoutSelection, .extensionsGlobalWithSelection, .mediaActions, .workflows],
        [.aiProviders],
        [.integrations, .plugins, .mcpServers],
        [.permissions, .crashAndUsage],
        [.advanced, .receiptsHistory, .dataStorage, .labs]
    ]

    static let sidebarSections: [SettingsSidebarSection] = [
        SettingsSidebarSection(
            id: "workspace",
            title: "Workspace",
            pages: [.general, .appearance, .hotkeys, .searchSources]
        ),
        SettingsSidebarSection(
            id: "ai-extensions",
            title: "AI & Extensions",
            pages: [.aiProviders, .integrations]
        ),
        SettingsSidebarSection(
            id: "privacy-system",
            title: "Privacy & System",
            pages: [.permissions, .advanced]
        )
    ]

    static func group(for page: SettingsPage) -> [SettingsPage] {
        destinations.first { $0.contains(page) } ?? [page]
    }

    static func isSidebarRowSelected(
        _ rowPage: SettingsPage,
        selectedPage: SettingsPage,
        isSearching: Bool
    ) -> Bool {
        isSearching ? rowPage == selectedPage : group(for: rowPage).contains(selectedPage)
    }

    static func sidebarItemValue(
        for rowPage: SettingsPage,
        selectedPage: SettingsPage,
        isSearching: Bool
    ) -> String {
        guard !isSearching else { return "" }
        let pages = group(for: rowPage)
        guard pages.contains(selectedPage), selectedPage != rowPage else { return "" }
        return selectedPage.sectionTitle
    }

    static func sectionPickerAccessibilityLabel(for selectedPage: SettingsPage) -> String {
        let primary = group(for: selectedPage).first ?? selectedPage
        return "\(primary.title) section"
    }
}
