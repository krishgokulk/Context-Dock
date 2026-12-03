import AppKit
import ObjectiveC

/// Shared storage isolation for test-host execution.
///
/// When `AppDelegate.isHostingTests` is true, persisted stores must never read from or mutate the
/// developer's real `UserDefaults.standard` or `~/Library/Application Support/ILauncher/Chats`
/// directory (otherwise unit tests overwrite live General AI transcripts with fixture chats like
/// "Plan a trip to Japan" and seed hundreds of temporary App Pet threads).
enum TestHostIsolation {
    static let defaultTestSuiteName = "com.krishgokul.ContextDock.tests"

    static var resolvedSuiteName: String? {
        if let suite = ProcessInfo.processInfo.environment["CONTEXT_DOCK_DEFAULTS_SUITE"]?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            !suite.isEmpty
        {
            return suite
        }
        return AppDelegate.isHostingTests ? defaultTestSuiteName : nil
    }

    static let userDefaults: UserDefaults = {
        if let suite = resolvedSuiteName,
            let store = UserDefaults(suiteName: suite)
        {
            return store
        }
        return .standard
    }()

    static let appPanelChatsDirectory: URL? = {
        guard AppDelegate.isHostingTests else { return nil }
        let name = (resolvedSuiteName ?? defaultTestSuiteName) + "-AppPanelChats"
        return FileManager.default.temporaryDirectory
            .appendingPathComponent(name, isDirectory: true)
    }()
}

/// In the test host, every Apple Event fails at once with "not permitted" (-1743) — the same
/// answer a person gets for declining the Automation prompt — instead of being sent, and external
/// app/URL launches via `NSWorkspace` fail immediately instead of popping real desktop apps like
/// Calculator, Safari, or Terminal during an offline test run.
///
/// Why: the suite is offline, and on a CI runner nobody answers macOS's "Context-Dock wants to
/// control …" prompt. Each Apple Event then waited out its 120-second timeout on the main
/// thread, stalling whichever test happened to be running. The app sends Apple Events from
/// about thirty files, so the block is applied once, here, to the AppKit entry points
/// they all go through, rather than to each caller.
///
/// Installed only when `AppDelegate.isHostingTests`; the app a person launches never has it.
enum TestHostAppleEventBlocker {
    private static var installed = false

    static func install() {
        guard !installed else { return }
        installed = true
        swap(NSAppleScript.self,
             #selector(NSAppleScript.executeAndReturnError(_:)),
             #selector(NSAppleScript.testHost_executeAndReturnError(_:)))
        swap(NSAppleScript.self,
             #selector(NSAppleScript.executeAppleEvent(_:error:)),
             #selector(NSAppleScript.testHost_executeAppleEvent(_:error:)))
        swap(NSAppleEventDescriptor.self,
             #selector(NSAppleEventDescriptor.sendEvent(options:timeout:)),
             #selector(NSAppleEventDescriptor.testHost_sendEvent(options:timeout:)))
        swap(NSWorkspace.self,
             #selector(NSWorkspace.openApplication(at:configuration:completionHandler:)),
             #selector(NSWorkspace.testHost_openApplication(at:configuration:completionHandler:)))
        swap(NSWorkspace.self,
             #selector(NSWorkspace.open(_:) as (NSWorkspace) -> (URL) -> Bool),
             #selector(NSWorkspace.testHost_open(_:)))
    }

    private static func swap(_ type: AnyClass, _ original: Selector, _ replacement: Selector) {
        guard let a = class_getInstanceMethod(type, original),
              let b = class_getInstanceMethod(type, replacement)
        else { return }
        method_exchangeImplementations(a, b)
    }

    static let notPermitted: [String: Any] = [
        NSAppleScript.errorNumber: -1743,
        NSAppleScript.errorMessage: "Apple Events are blocked in the test host.",
    ]

    static let workspaceLaunchBlocked = NSError(
        domain: NSCocoaErrorDomain,
        code: NSUserCancelledError,
        userInfo: [
            NSLocalizedDescriptionKey: "NSWorkspace launches are blocked in the test host."
        ]
    )
}

extension NSWorkspace {
    @objc fileprivate func testHost_openApplication(
        at applicationURL: URL,
        configuration: NSWorkspace.OpenConfiguration,
        completionHandler: (@Sendable (NSRunningApplication?, (any Error)?) -> Void)?
    ) {
        completionHandler?(nil, TestHostAppleEventBlocker.workspaceLaunchBlocked)
    }

    @objc fileprivate func testHost_open(_ url: URL) -> Bool {
        false
    }
}

extension NSAppleScript {
    @objc fileprivate func testHost_executeAndReturnError(
        _ errorInfo: AutoreleasingUnsafeMutablePointer<NSDictionary?>?
    ) -> NSAppleEventDescriptor {
        errorInfo?.pointee = TestHostAppleEventBlocker.notPermitted as NSDictionary
        return NSAppleEventDescriptor.null()
    }

    @objc fileprivate func testHost_executeAppleEvent(
        _ event: NSAppleEventDescriptor,
        error errorInfo: AutoreleasingUnsafeMutablePointer<NSDictionary?>?
    ) -> NSAppleEventDescriptor {
        errorInfo?.pointee = TestHostAppleEventBlocker.notPermitted as NSDictionary
        return NSAppleEventDescriptor.null()
    }
}

extension NSAppleEventDescriptor {
    @objc fileprivate func testHost_sendEvent(
        options: NSAppleEventDescriptor.SendOptions, timeout: TimeInterval
    ) throws -> NSAppleEventDescriptor {
        throw NSError(domain: NSOSStatusErrorDomain, code: -1743, userInfo: [
            NSLocalizedDescriptionKey: "Apple Events are blocked in the test host.",
        ])
    }
}
