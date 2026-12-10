import SwiftUI

struct SettingsSidebar: View {
    @Binding var selectedPage: SettingsPage
    @ObservedObject private var chrome = SettingsChromeState.shared
    @State private var query = ""
    @FocusState private var searchFocused: Bool

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isSearching: Bool {
        !trimmedQuery.isEmpty
    }

    private var results: [SettingsPage] {
        isSearching
            ? SettingsSearch.matches(trimmedQuery)
            : SettingsNavigation.destinations.compactMap { $0.first }
    }

    private var sidebarSelection: Binding<SettingsPage> {
        Binding(
            get: {
                isSearching
                    ? selectedPage
                    : (SettingsNavigation.group(for: selectedPage).first ?? selectedPage)
            },
            set: { newPage in
                if newPage != selectedPage {
                    selectedPage = newPage
                }
            }
        )
    }

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                TextField("Search Settings", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .focused($searchFocused)
                    .accessibilityLabel("Search Settings")
                    .accessibilityHint("Type to filter settings pages. Press Return to open the first match.")
                    .onSubmit {
                        if let first = results.first { selectedPage = first }
                    }
                    .onExitCommand {
                        if !query.isEmpty { query = "" }
                    }
                    .onKeyPress(.downArrow) {
                        stepSelection(by: 1)
                        return .handled
                    }
                    .onKeyPress(.upArrow) {
                        stepSelection(by: -1)
                        return .handled
                    }

                if !query.isEmpty {
                    Button("Clear settings search", systemImage: "xmark.circle.fill") {
                        query = ""
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("Clear search")
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)

            List(selection: sidebarSelection) {
                if isSearching {
                    Section {
                        ForEach(results) { page in
                            sidebarRow(page)
                        }
                    } header: {
                        Text(results.isEmpty ? "Search Results" : "Search Results (\(results.count))")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityAddTraits(.isHeader)
                    }
                } else {
                    ForEach(SettingsNavigation.sidebarSections) { section in
                        Section {
                            ForEach(section.pages) { page in
                                sidebarRow(page)
                            }
                        } header: {
                            Text(section.title)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .accessibilityAddTraits(.isHeader)
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .accessibilityLabel("Settings categories")

            if results.isEmpty {
                Text("No matching settings")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 12)
                    .accessibilityLabel("No matching settings for \(trimmedQuery)")
            }
        }
        .onAppear {
            if chrome.searchFocusRequestID > 0 {
                searchFocused = true
            }
        }
        .onChange(of: chrome.searchFocusRequestID) { _, _ in
            searchFocused = true
        }
    }

    private func sidebarRow(_ page: SettingsPage) -> some View {
        let isSelected = SettingsNavigation.isSidebarRowSelected(
            page,
            selectedPage: selectedPage,
            isSearching: isSearching
        )
        let activeSubpage = SettingsNavigation.sidebarItemValue(
            for: page,
            selectedPage: selectedPage,
            isSearching: isSearching
        )

        return Label {
            Text(page.title)
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: page.icon)
                .accessibilityHidden(true)
        }
        .tag(page)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(page.title)
        .accessibilityValue(activeSubpage)
        .accessibilityHint(page.subtitle)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func stepSelection(by delta: Int) {
        let pages = results
        guard !pages.isEmpty else { return }
        let currentTarget = isSearching
            ? selectedPage
            : (SettingsNavigation.group(for: selectedPage).first ?? selectedPage)
        guard let currentIndex = pages.firstIndex(of: currentTarget) else {
            selectedPage = delta >= 0 ? pages[0] : pages[pages.count - 1]
            return
        }
        let nextIndex = min(max(currentIndex + delta, 0), pages.count - 1)
        selectedPage = pages[nextIndex]
    }
}
