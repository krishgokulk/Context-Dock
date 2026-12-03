import SwiftUI

struct SettingsSidebar: View {
    @Binding var selectedPage: SettingsPage
    @State private var query = ""
    @FocusState private var searchFocused: Bool

    private var results: [SettingsPage] {
        query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? SettingsNavigation.destinations.compactMap { $0.first }
            : SettingsSearch.matches(query)
    }

    var body: some View {
        VStack(spacing: 6) {
            TextField("Search Settings", text: $query)
                .textFieldStyle(.roundedBorder)
                .focused($searchFocused)
                .onSubmit {
                    if let first = results.first { selectedPage = first }
                }
                .padding(.horizontal, 12)
                .padding(.top, 12)
            List(selection: Binding(
                get: { query.isEmpty ? SettingsNavigation.group(for: selectedPage).first ?? selectedPage : selectedPage },
                set: { if $0 != selectedPage { selectedPage = $0 } }
            )) {
                ForEach(results) { page in
                    Label(page.title, systemImage: page.icon)
                        .tag(page)
                }
            }
            .listStyle(.sidebar)
            if results.isEmpty {
                Text("No matching settings")
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 12)
            }
        }
        .background(alignment: .topLeading) {
            Button("Search Settings") { searchFocused = true }
                .keyboardShortcut("f", modifiers: .command)
                .hidden()
        }
    }
}
