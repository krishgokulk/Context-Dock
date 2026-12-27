#if DEBUG
import AppKit
import SwiftUI

/// Scriptable summon for hand checks. DEBUG only.
///
/// ⌘⌘ and ⌥⌥ are read from a global `flagsChanged` monitor, which synthetic key events from
/// an agent's input tools never reach — so an agent could not open the Corner at all and
/// spent its hand checks guessing. `scripts/corner.sh <command>` posts a distributed
/// notification that lands here and calls the same entry points the hotkeys call.
///
/// After every command the resulting state is written to `corner-state.json` beside
/// `turns.log`, so "did it open, where, in which scope" is read, not guessed from pixels.
@MainActor
enum DevCornerRemote {
    static let notificationName = Notification.Name("com.krishgokul.ContextDock.dev.corner")
    private static var observer: NSObjectProtocol?
    private static var liveFixtureWindow: NSWindow?
    private static var diagnosticsWindow: NSWindow?

    static func start() {
        guard observer == nil else { return }
        observer = DistributedNotificationCenter.default().addObserver(
            forName: notificationName, object: nil, queue: .main
        ) { note in
            let command = note.object as? String ?? ""
            MainActor.assumeIsolated { run(command) }
        }
    }

    static func run(_ raw: String) {
        let parts = raw.split(separator: ":", maxSplits: 1).map(String.init)
        let command = parts.first ?? ""
        let argument = parts.count > 1 ? parts[1] : ""
        let controller = CornerDockController.shared
        let presentation = controller.chatPresentation
        DoraXTurnLog.record("dev.corner \(command)")

        switch command {
        case "centre", "center":
            controller.showCentred()
        case "bottom":
            // Leaving the centre resets its placement on the next main-actor hop; open the
            // bottom dock after that, or it opens in the middle again.
            if presentation.isCentred { presentation.dismiss() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                controller.showBottomGlobalContext()
            }
        case "global":
            presentation.showGlobalContext()
            controller.armKeyboard()
        case "general":
            presentation.showGeneralFromPreview()
            controller.armKeyboard()
        case "cmd":
            presentation.applyCommandTap()
        case "ask":
            // General Chat has its own composer; the Corner prompt's submit is App Chat's.
            if "\(presentation.mode)" == "general" {
                GeneralChatWindowModel.shared.input = argument
                GeneralChatWindowModel.shared.send()
            } else {
                controller.prompt.query = argument
                _ = controller.prompt.submit()
            }
        case "attach":
            // The same entry point a drop or the + picker calls; the next `ask` sends it.
            if "\(presentation.mode)" == "general" {
                GeneralChatWindowModel.shared.attachments.append(URL(fileURLWithPath: argument))
            } else {
                controller.prompt.attach(URL(fileURLWithPath: argument))
            }
        case "clear":
            // Hand checks clean up after themselves: no argument deletes the General Chat
            // thread, a bundle id deletes that app's thread.
            if argument.isEmpty {
                GeneralChatWindowModel.shared.openGeneralSession()
                GeneralChatWindowModel.shared.clearActiveThread()
            } else {
                GeneralChatSessionStore.purge(scope: .app(bundleId: argument))
            }
        case "hide":
            presentation.dismiss()
        case "type":
            if !presentation.isVisible {
                controller.showCentred()
            }
            controller.prompt.query = argument
            controller.prompt.queryChanged()
            controller.refresh()
        case "chat":
            _ = controller.prompt.forceOpenChat()
            controller.refresh()
        case "v3":
            let v3Parts = argument.split(separator: "/", maxSplits: 1).map(String.init)
            if v3Parts.count == 2,
               let pack = DoraxPackV3Registry.shared.pack(id: v3Parts[0]),
               let cmd = pack.metadata.commands?.first(where: { $0.id == v3Parts[1] })
            {
                if !presentation.isVisible {
                    controller.showCentred()
                }
                controller.prompt.scopeIntoV3Command(DoraxBoundCommand(
                    pack: pack, command: cmd, sectionTitle: pack.name, isContextual: false))
                controller.refresh()
            }
        case "studio":
            if !presentation.isVisible {
                controller.showCentred()
            }
            if argument.hasPrefix("upgrade:") {
                let packID = String(argument.dropFirst("upgrade:".count))
                controller.prompt.openExtensionStudio(
                    target: .appPlugin,
                    upgradePackID: packID,
                    packStudioMode: .upgradeExisting)
            } else if argument == "raycast" {
                controller.prompt.openExtensionStudio(
                    target: .appPlugin,
                    packStudioMode: .importRaycast)
            } else if argument == "plugin" {
                controller.prompt.openExtensionStudio(target: .appPlugin)
            } else {
                controller.prompt.openExtensionStudio(target: .globalCommand)
            }
            controller.refresh()
        case "notch":
            if argument == "dismiss" {
                DynamicNotchState.shared.dismissPackActivity()
            }
        case "live-fixture":
            startLiveFixture()
        case "down":
            _ = controller.prompt.moveMenuFocus(by: 1)
            controller.refresh()
        case "enter":
            _ = controller.prompt.runFocusedRow()
            controller.refresh()
        case "back":
            _ = controller.prompt.leaveScopeForGlobal()
            controller.refresh()
        case "scope":
            let scopeParts = argument.split(separator: "|", maxSplits: 1).map(String.init)
            let bundleID = scopeParts.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !bundleID.isEmpty {
                if !presentation.isVisible {
                    controller.showCentred()
                }
                let explicitName = scopeParts.count > 1
                    ? scopeParts[1].trimmingCharacters(in: .whitespacesAndNewlines) : ""
                let resolvedName: String = {
                    if !explicitName.isEmpty { return explicitName }
                    if let running = NSWorkspace.shared.runningApplications.first(where: {
                        $0.bundleIdentifier?.caseInsensitiveCompare(bundleID) == .orderedSame
                    })?.localizedName, !running.isEmpty {
                        return running
                    }
                    return bundleID
                }()
                controller.prompt.scopeIntoApp(name: resolvedName, bundleID: bundleID)
                controller.refresh()
            }
        case "card":
            let open = argument != "close"
            if open, !presentation.isVisible {
                controller.showCentred()
            }
            controller.prompt.isShowingScopeCard = open
            controller.refresh()
        case "inspect":
            runInspect(argument)
        case "diagnostics":
            runDiagnostics(argument)
        case "state":
            break
        default:
            DoraXTurnLog.record("dev.corner unknown command \(raw)")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { writeState(after: raw) }
    }

    /// DEBUG-only real-window fixture for ScreenCaptureKit hand checks. It contains no owner data.
    private static func runInspect(_ argument: String) {
        let inspector = InspectorSessionController.shared
        switch argument {
        case "on":
            inspector.enable()
        case "off":
            inspector.disable()
        case "toggle":
            inspector.toggle()
        case "lock-sample":
            let registry = InspectRegistry.shared
            let windowID = registry.windowIDs().first
            let registration = windowID.flatMap { registry.registrations(in: $0).first }
                ?? InspectRegistration(
                    key: InspectRegistryKey(
                        windowID: InspectWindowID(rawValue: CornerDockController.shared.window?.windowNumber ?? 0),
                        id: .generalChat.thread,
                        instanceToken: UUID()
                    ),
                    frameInWindowRoot: CGRect(x: 24, y: 80, width: 472, height: 220),
                    source: InspectSource(
                        file: "Context-Dock/Search/GeneralChatSurface.swift",
                        line: 38,
                        type: "GeneralChatSurface"
                    ),
                    depth: 1
                )
            inspector.lockForHandCheck(registration)
        default:
            inspector.toggle()
        }
    }

    private static func runDiagnostics(_ argument: String) {
        switch argument {
        case "close":
            diagnosticsWindow?.orderOut(nil)
        case "clear":
            DoraXDiagnosticCapture.shared.clear()
        case "capture-sample":
            let registry = InspectRegistry.shared
            let reg: InspectRegistration
            if let wid = registry.windowIDs().first,
               let live = registry.registrations(in: wid).first {
                reg = live
            } else {
                reg = InspectRegistration(
                    key: InspectRegistryKey(
                        windowID: InspectWindowID(rawValue: CornerDockController.shared.window?.windowNumber ?? 0),
                        id: .generalChat.thread,
                        instanceToken: UUID()
                    ),
                    frameInWindowRoot: CGRect(x: 24, y: 80, width: 472, height: 220),
                    source: InspectSource(
                        file: "Context-Dock/Search/GeneralChatSurface.swift",
                        line: 38,
                        type: "GeneralChatSurface"
                    ),
                    depth: 1
                )
            }
            let binding = InspectRootBindings.shared.binding(for: reg.key.windowID)
            let targetWindow = binding?.window ?? CornerDockController.shared.window
            let packet = UIBugPacketBuilder.capture(
                registration: reg,
                ordinal: registry.ordinal(for: reg.key),
                isExactRegion: true,
                note: "Hand-check sample capture",
                expectedBounds: "height >= 240",
                window: targetWindow,
                rootView: binding?.rootView ?? targetWindow?.contentView
            )
            DoraXDiagnosticCapture.shared.recordBugPacket(packet)
            writePacketDump(packet)
            showDiagnosticsWindow()
        default:
            showDiagnosticsWindow()
        }
    }

    private static func showDiagnosticsWindow() {
        let window: NSWindow
        if let existing = diagnosticsWindow {
            window = existing
        } else {
            let created = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 520, height: 340),
                styleMask: [.titled, .closable, .resizable],
                backing: .buffered,
                defer: false
            )
            created.title = "DoraX Diagnostics (Hand Check)"
            created.isReleasedWhenClosed = false
            created.contentView = NSHostingView(
                rootView: DiagnosticsPanel()
                    .padding(16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            )
            created.center()
            diagnosticsWindow = created
            window = created
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private static func writePacketDump(_ packet: UIBugPacket) {
        guard let directory = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Context-Dock") else { return }
        try? packet.markdown().write(
            to: directory.appendingPathComponent("last-ui-bug-packet.md"),
            atomically: true,
            encoding: .utf8
        )
    }

    private static func startLiveFixture() {
        let window: NSWindow
        if let existing = liveFixtureWindow {
            window = existing
        } else {
            let created = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 680, height: 420),
                styleMask: [.titled, .closable, .resizable],
                backing: .buffered,
                defer: false)
            created.title = "DoraX Safe Canvas Fixture"
            created.isReleasedWhenClosed = false
            created.contentView = NSHostingView(rootView: SafeCanvasFixtureView())
            created.center()
            liveFixtureWindow = created
            window = created
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        let session = ComputerUseSession.shared
        let target = ComputerUseTargetIdentity(
            bundleID: Bundle.main.bundleIdentifier ?? "com.krishgokul.ContextDock",
            processID: ProcessInfo.processInfo.processIdentifier,
            windowID: CGWindowID(window.windowNumber))
        guard session.began(
            appName: "Safe Canvas Fixture",
            bundleID: target.bundleID,
            processID: target.processID,
            windowID: target.windowID,
            intent: "Read the safe canvas fixture") else { return }
        guard session.beginAction(
            appName: "Safe Canvas Fixture",
            bundleID: target.bundleID,
            processID: target.processID,
            windowID: target.windowID,
            scope: nil,
            step: "Capture the pinned canvas window",
            intent: "Read the safe canvas fixture") else { return }

        Task { @MainActor in
            var captured = false
            for await _ in ComputerUseVision.visualObservations(
                target: target,
                appName: "Safe Canvas Fixture",
                providerSupportsLiveVision: true,
                maxDuration: 5,
                frameInterval: 0.5) {
                captured = true
                break
            }
            if captured {
                window.title = "DoraX Safe Canvas Fixture — live frame verified"
                // Leave the captured action visible for a human takeover/Stop hand-check.
                try? await Task.sleep(nanoseconds: 15 * 1_000_000_000)
                if session.state == .acting {
                    _ = session.finishAction(verification: .verified)
                }
            } else {
                _ = session.failAction()
                window.title = "DoraX Safe Canvas Fixture — capture failed"
            }
        }
    }

    private static func writeState(after command: String) {
        let controller = CornerDockController.shared
        let presentation = controller.chatPresentation
        let prompt = controller.prompt
        let state: [String: Any] = [
            "after": command,
            "visible": presentation.isVisible,
            "windowID": controller.window?.windowNumber ?? 0,
            "centred": presentation.isCentred,
            "autoHidden": controller.isAutoHidden,
            "mode": "\(presentation.mode)",
            "focus": "\(presentation.surfaceFocus)",
            "onScreen": controller.isCornerChatVisible && !controller.isAutoHidden,
            "phase": "\(prompt.phase)",
            "shellWidth": Double(DockShellWidth.current),
            "app": prompt.appName,
            "appBundleID": prompt.appBundleID,
            "scopeCardOpen": prompt.isShowingScopeCard,
            "query": prompt.query,
            "attachments": prompt.attachments.map(\.lastPathComponent),
            "rowCount": prompt.rows.count,
            "rowTitles": Array(prompt.rows.prefix(8).map(\.title)),
            "scopedV3": prompt.scopedV3Command?.id ?? "",
            "notchActivity": DynamicNotchState.shared.activePackActivity?.payload.wingText ?? "",
            "writtenAt": ISO8601DateFormatter().string(from: Date()),
        ]
        guard
            let directory = FileManager.default
                .urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
                .appendingPathComponent("Context-Dock"),
            let data = try? JSONSerialization.data(
                withJSONObject: state, options: [.prettyPrinted, .sortedKeys])
        else { return }
        try? data.write(to: directory.appendingPathComponent("corner-state.json"), options: .atomic)
    }
}

private struct SafeCanvasFixtureView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("SAFE CANVAS FIXTURE")
                .font(.title2.weight(.bold))
            Text("Disposable target window · no owner data · no network")
                .foregroundStyle(.secondary)
            RoundedRectangle(cornerRadius: 12)
                .fill(Color.blue.opacity(0.18))
                .overlay {
                    Text("Live visual target")
                        .font(.headline)
                }
                .frame(height: 150)
            HStack {
                Label("Canvas ready", systemImage: "checkmark.circle")
                Spacer()
                Text("Fixture only")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
#endif
