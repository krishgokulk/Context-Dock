import AppKit
import SwiftUI

final class OnboardingWindowController: NSWindowController {
    static let shared = OnboardingWindowController()

    private let flow = OnboardingFlow()

    private init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 480),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.center()
        window.setFrameAutosaveName("OnboardingWindow")
        super.init(window: window)
        window.contentView = NSHostingView(rootView: OnboardingView(flow: flow))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func showIfNeeded() {
        guard !AppSettings.shared.hasCompletedOnboarding else { return }
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }
}
