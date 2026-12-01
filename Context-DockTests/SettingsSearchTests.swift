import Testing

@testable import Context_Dock

/// B2 (#35): every Settings page is findable from Global Context.
@Suite("Settings search")
struct SettingsSearchTests {
    @Test func settingsHotkeysFindsHotkeys() {
        #expect(SettingsSearch.matches("settings hotkeys") == [.hotkeys])
    }

    @Test func settingsAloneListsEveryPage() {
        #expect(SettingsSearch.matches("settings") == SettingsSearch.pages)
        #expect(SettingsSearch.matches("preferences") == SettingsSearch.pages)
    }

    @Test func everySidebarPageIsFindableByItsTitle() {
        for page in SettingsSearch.pages {
            #expect(SettingsSearch.matches("settings \(page.title)").contains(page), "\(page.title)")
        }
    }

    @Test func aliasesAndPrefixesFindPages() {
        #expect(SettingsSearch.matches("settings shortcuts").contains(.hotkeys))
        #expect(SettingsSearch.matches("settings api key").contains(.aiProviders))
        #expect(SettingsSearch.matches("settings dark").contains(.appearance))
        #expect(SettingsSearch.matches("hotk") == [.hotkeys])
    }

    @Test func unrelatedWordsFindNothing() {
        #expect(SettingsSearch.matches("settings zzqx").isEmpty)
        #expect(SettingsSearch.matches("h").isEmpty)
    }

    @Test func rowsOpenTheirPageUnderSettings() {
        var opened: SettingsPage?
        let rows = SettingsSearch.rows(for: "settings hotkeys") { opened = $0 }
        #expect(rows.count == 1)
        guard case .dock(let pill) = rows.first else { Issue.record("not a dock row"); return }
        #expect(pill.name == "Hotkeys")
        #expect(GlobalResultSection.title(for: pill) == SettingsSearch.section)
        pill.execute()
        #expect(opened == .hotkeys)
    }
}
