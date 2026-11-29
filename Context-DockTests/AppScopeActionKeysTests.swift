// Context-DockTests/AppScopeActionKeysTests.swift
//
// #134 follow-up 2 (owner 2026-10-20): the app's settings card shows each action's existing
// shortcut key beside it. A menu-press action has its menu item's binding; nothing else does.

import Foundation
import Testing

@testable import Context_Dock

@Suite("App settings card — shortcut keys")
struct AppScopeActionKeysTests {

    private static func action(
        _ type: AdapterActionType, menuPath: [String]? = nil
    ) -> AdapterAction {
        AdapterAction(
            id: "t.\(type)", name: "New Message", icon: "square.and.pencil",
            description: "", triggers: [], type: type, menuPath: menuPath,
            requiresApproval: false, isDestructive: false)
    }

    private static func record(
        _ path: [String], char: String?, modifiers: Int = 0
    ) -> AppMenuCapabilityRecord {
        AppMenuCapabilityRecord(
            bundleIdentifier: "com.apple.mail", appName: "Mail", bundleVersion: "1",
            localeIdentifier: "en_US", title: path.last ?? "", path: path,
            shortcutChar: char, shortcutModifiers: modifiers, isAppleMenu: false,
            lastSeen: Date())
    }

    @Test("A menu action shows its menu item's own shortcut")
    func menuActionShowsBinding() {
        let path = ["File", "New Message"]
        var asked: ([String], String)?
        let keys = AppScopeActionKeys.display(
            for: Self.action(.menubar, menuPath: path), bundleID: "com.apple.mail"
        ) { p, b in
            asked = (p, b)
            return Self.record(p, char: "N")
        }
        #expect(keys == "⌘N")
        #expect(asked?.0 == path)
        #expect(asked?.1 == "com.apple.mail")
    }

    @Test("Modifiers are drawn the way the app's menu draws them")
    func modifiers() {
        // AX: 1 = shift, 2 = option, 4 = control, 8 = no command.
        let keys = AppScopeActionKeys.display(
            for: Self.action(.menubar, menuPath: ["Message", "Reply All"]),
            bundleID: "com.apple.mail"
        ) { p, _ in Self.record(p, char: "R", modifiers: 1) }
        #expect(keys == "⇧⌘R")
    }

    @Test("A menu item with no binding shows nothing")
    func unboundMenuItem() {
        let keys = AppScopeActionKeys.display(
            for: Self.action(.menubar, menuPath: ["Mailbox", "Rebuild"]),
            bundleID: "com.apple.mail"
        ) { p, _ in Self.record(p, char: nil) }
        #expect(keys == nil)
    }

    @Test("A menu item the cache has not seen shows nothing")
    func uncachedMenuItem() {
        let keys = AppScopeActionKeys.display(
            for: Self.action(.menubar, menuPath: ["File", "Nope"]),
            bundleID: "com.apple.mail"
        ) { _, _ in nil }
        #expect(keys == nil)
    }

    @Test("Script, shell and URL actions have no binding, so none is invented")
    func nonMenuActions() {
        for type in [AdapterActionType.applescript, .shell, .urlScheme] {
            var called = false
            let keys = AppScopeActionKeys.display(
                for: Self.action(type, menuPath: ["File", "New Message"]),
                bundleID: "com.apple.mail"
            ) { p, _ in
                called = true
                return Self.record(p, char: "N")
            }
            #expect(keys == nil)
            #expect(!called)
        }
    }
}
