import SwiftUI

struct SettingsDetailView: View {
    let page: SettingsPage
    let integrationDestination: IntegrationDestination?

    var body: some View {
        VStack(spacing: 0) {
            // Integrations renders its own header so the scope switch and integration list
            // sit flush beneath it; a shared header here would stack two. Pages it
            // superseded render it too, for the same reason.
            if !rendersOwnHeader {
                SettingsPageHeader(page: page, contentWidth: 812)
                Divider()
            }
            if rendersOwnHeader {
                pageContent
            } else {
                pageContent
                    .frame(maxWidth: 812)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
        .background(Color(NSColor.windowBackgroundColor))
    }

    private var rendersOwnHeader: Bool {
        page == .integrations || page == .plugins || SettingsRouteResolver.destination(for: page) != nil
    }

    @ViewBuilder
    private var pageContent: some View {
        switch page {
        case .general:
            GeneralSettingsPage()
        case .aiProviders:
            AIProvidersSettingsPage()
        case .integrations:
            IntegrationsSettingsPage(destination: integrationDestination)
        case .plugins, .extensionImport:
            PluginsSettingsPage()
        case .appPacks,
             .extensionsGlobalWithSelection,
             .extensionsGlobalWithoutSelection,
             .extensionsCLIToolScope,
             .frontmostAppAdapters,
             .workflows,
             .shortcutSheetWorkflows:
            // Superseded by the workspace. SettingsView resolves these before selection, so
            // this is only reached if a page is set directly; it lands in the same scope
            // rather than reviving a page with no sidebar row.
            IntegrationsSettingsPage(destination: SettingsRouteResolver.destination(for: page))
        case .mediaActions:
            MediaActionsSettingsPage()
        case .permissions:
            PermissionsSettingsPage()
        case .appearance:
            AppearanceSettingsPage()
        case .hotkeys:
            HotkeysSettingsPage()
        case .searchSources:
            ScrollView {
                CardSection(title: "Search Directories", systemImage: "folder.fill") {
                    SearchDirectoriesListView().padding(.vertical, 12)
                }
                .frame(maxWidth: 720)
                .padding(24)
            }
        case .dataStorage:
            DataStorageSettingsPage()
        case .updates:
            UpdatesSettingsPage()
        case .advanced:
            AdvancedSettingsPage()
        case .labs:
            LabsSettingsPage()
        case .about:
            AboutSettingsPage()
        }
    }
}

struct SettingsPageHeader: View {
    let page: SettingsPage
    var contentWidth: CGFloat? = nil

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.accentColor.opacity(0.12))
                    .frame(width: 38, height: 38)
                Image(systemName: page.icon)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(page.title)
                    .font(.system(size: 22, weight: .bold))
                Text(page.subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Spacer()
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 12)
        .frame(maxWidth: contentWidth ?? .infinity)
        .frame(maxWidth: .infinity)
        .background(Color(NSColor.controlBackgroundColor))
    }
}

struct SettingsPlaceholderPage: View {
    let icon: String
    let title: String
    let message: String

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Label(title, systemImage: icon)
                    .font(.system(size: 16, weight: .semibold))
                Text(message)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: 720, alignment: .leading)
            .padding(28)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}


extension EnvironmentValues {
    @Entry var usesSettingsCards = false
}
