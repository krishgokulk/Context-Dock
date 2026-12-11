import AppKit
import Combine
import SwiftUI

/// Shared chrome state for the settings window so a native titlebar button and
/// window-wide keyboard shortcuts (such as ⌘F) can drive sidebar and search state.
final class SettingsChromeState: ObservableObject {
    static let shared = SettingsChromeState()
    @Published var sidebarVisible = true
    @Published private(set) var searchFocusRequestID: Int = 0
    private init() {}

    func toggleSidebar() {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            sidebarVisible.toggle()
        } else {
            withAnimation(.snappy(duration: 0.18)) { sidebarVisible.toggle() }
        }
    }

    func focusSearch(reduceMotion: Bool = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) {
        if !sidebarVisible {
            if reduceMotion {
                sidebarVisible = true
            } else {
                withAnimation(.snappy(duration: 0.18)) { sidebarVisible = true }
            }
        }
        searchFocusRequestID &+= 1
    }
}
