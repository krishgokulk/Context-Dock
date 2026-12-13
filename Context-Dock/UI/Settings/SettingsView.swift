import SwiftUI
import AppKit

struct SettingsView: View {
    @State private var selectedPage: SettingsPage
    @State private var integrationDestination: IntegrationDestination?
    // Sidebar visibility lives in shared chrome state so the native titlebar
    // button (added in AppDelegate) toggles the same value.
    @ObservedObject private var chrome = SettingsChromeState.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var sidebarBaseWidth: CGFloat = 204

    init(initialPage: SettingsPage = .general) {
        if SettingsNavigation.group(for: initialPage).first == .searchSources {
            _selectedPage = State(initialValue: initialPage)
            _integrationDestination = State(initialValue: nil)
        } else if let destination = SettingsRouteResolver.destination(for: initialPage) {
            _selectedPage = State(initialValue: .integrations)
            _integrationDestination = State(initialValue: destination)
        } else if initialPage == .extensionImport {
            _selectedPage = State(initialValue: .plugins)
            _integrationDestination = State(initialValue: nil)
        } else {
            _selectedPage = State(initialValue: initialPage)
            _integrationDestination = State(initialValue: nil)
        }
    }

    private var effectiveSidebarWidth: CGFloat {
        min(max(sidebarBaseWidth, 204), 280)
    }

    var body: some View {
        HStack(spacing: 0) {
            if chrome.sidebarVisible {
                SettingsSidebar(selectedPage: $selectedPage)
                    .frame(width: effectiveSidebarWidth)
                    .transition(reduceMotion ? .opacity : .move(edge: .leading).combined(with: .opacity))

                Divider()
            }

            VStack(spacing: 0) {
                let group = SettingsNavigation.group(for: selectedPage)
                if group.count > 1 {
                    Picker("Section", selection: $selectedPage) {
                        ForEach(group) { page in
                            Text(page.sectionTitle).tag(page)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .accessibilityLabel(SettingsNavigation.sectionPickerAccessibilityLabel(for: selectedPage))
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                }
                SettingsDetailView(
                    page: selectedPage,
                    integrationDestination: integrationDestination
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(alignment: .topLeading) {
            Button("Search Settings") {
                chrome.focusSearch(reduceMotion: reduceMotion)
            }
            .keyboardShortcut("f", modifiers: .command)
            .frame(width: 0, height: 0)
            .opacity(0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .environment(\.usesSettingsCards, true)
        .onReceive(NotificationCenter.default.publisher(for: .openSettingsPage)) { note in
            // The one decoder: typed integration payloads and bare legacy page raw values
            // both arrive here, and selection plus destination move together.
            if let raw = note.userInfo?["page"] as? String,
               let page = SettingsPage(rawValue: raw),
               SettingsNavigation.group(for: page).first == .searchSources {
                selectedPage = page
                return
            }
            if let destination = SettingsRouteResolver.destination(from: note.userInfo) {
                integrationDestination = destination
                selectedPage = .integrations
                return
            }
            guard let raw = note.userInfo?["page"] as? String,
                let page = SettingsPage(rawValue: raw)
            else { return }
            if page == .extensionImport {
                selectedPage = .plugins
                GeneralChatWindowController.shared.showCreator()
                return
            }
            selectedPage = page
        }
    }
}

extension Notification.Name {
    /// Deep-link request to open the settings window to a specific page.
    /// userInfo["page"] carries a `SettingsPage` rawValue.
    static let openSettingsPage = Notification.Name("openSettingsPage")
}
