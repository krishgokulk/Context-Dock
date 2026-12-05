import SwiftUI

struct SearchSourcesSettingsPage: View {
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var commands = SystemCommandsRegistryObserver.shared
    @ObservedObject private var selection = UserSelectionExtensionStore.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                CardSection(title: "File Search", systemImage: "folder.fill") {
                    VStack(alignment: .leading, spacing: 12) {
                        Toggle("Limit file search to selected folders", isOn: $settings.useCustomSearchDirectories)
                        Text("Choose the folders DoraX can search. Removing a folder does not delete its files.")
                            .font(.caption).foregroundStyle(.secondary)
                        SearchDirectoriesListView(showsTitle: false)
                    }
                    .padding(.vertical, 12)
                }
                CardSection(title: "Actions", systemImage: "command") {
                    VStack(spacing: 0) {
                        let _ = commands.revision
                        destination(.extensionsGlobalWithoutSelection, title: "Commands",
                                    subtitle: "\(SystemCommandsRegistry.shared.commands.count) commands used by Global Context and the Corner.")
                        Divider()
                        destination(.extensionsGlobalWithSelection, title: "Selection Actions",
                                    subtitle: "Configure actions for selected text and files, including \(selection.items.count) custom actions.")
                        Divider()
                        destination(.mediaActions, title: "Media Actions", subtitle: "Choose actions for images, video, audio, and PDFs.")
                        Divider()
                        destination(.workflows, title: "Workflows", subtitle: "Manage context rules and automation flows.")
                    }
                }
            }
            .frame(maxWidth: 760, alignment: .leading)
            .padding(24)
        }
    }

    private func destination(_ page: SettingsPage, title: String, subtitle: String) -> some View {
        SettingsPageRow(icon: page.icon, iconColor: .accentColor, title: title, subtitle: subtitle) {
            Button("Manage") { SettingsSearch.open(page) }
                .accessibilityLabel("Manage \(title)")
        }
    }
}
