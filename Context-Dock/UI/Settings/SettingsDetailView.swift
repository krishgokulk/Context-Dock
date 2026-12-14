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
        page == .integrations || page == .plugins || page == .mcpServers || SettingsRouteResolver.destination(for: page) != nil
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
        case .mcpServers:
            MCPServersSettingsPage()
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
        case .crashAndUsage:
            CrashUsageSettingsPage()
        case .appearance:
            AppearanceSettingsPage()
        case .hotkeys:
            HotkeysSettingsPage()
        case .searchSources:
            SearchSourcesSettingsPage()
        case .receiptsHistory:
            ReceiptsHistorySettingsPage()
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
        case .feedback:
            FeedbackSettingsPage()
        }
    }
}

struct SettingsPageHeader: View {
    let page: SettingsPage
    var contentWidth: CGFloat? = nil
    @ScaledMetric(relativeTo: .title2) private var badgeSize: CGFloat = 38

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.accentColor.opacity(0.12))
                    .frame(width: badgeSize, height: badgeSize)
                Image(systemName: page.icon)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
            }
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(page.title)
                    .font(.title2.bold())
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text(page.subtitle)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer()
        }
        .padding(.horizontal, 24)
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
                Label {
                    Text(title)
                } icon: {
                    Image(systemName: icon)
                        .accessibilityHidden(true)
                }
                .font(.headline)
                .accessibilityAddTraits(.isHeader)

                Text(message)
                    .font(.body)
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
