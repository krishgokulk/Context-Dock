// ComputerUseSession.swift
// Context-Dock
//
// Phase 3.6: the user can always see that DoraX is operating an app, and can always stop it.
//
// A small floating pill — "DoraX is operating Pages · Stop" — is shown while `ax_act` steps
// are running, and disappears a few seconds after the last one. Stop (the button, or Esc
// pressed anywhere) refuses every further window action for a cooldown, so a model that is
// mid-loop cannot simply carry on with its next step.

import AppKit
import ApplicationServices
import Combine
import SwiftUI

enum ComputerUseSessionState: String, Codable, Equatable {
    case idle, observing, awaitingApproval, acting, settling, verifying
    case paused, stopped, completed, failed
}

enum ComputerUsePermissionState: String, Codable, Equatable {
    case unknown, pending, approved, denied
}

struct ComputerUseTargetIdentity: Codable, Equatable, Sendable {
    let bundleID: String
    let processID: Int32
    let windowID: CGWindowID?
}

struct ComputerUseActionToken: Equatable {
    let sessionID: UUID
    let targetGeneration: Int
}

/// The host-owned, bounded state machine shared by every Computer Use route.
struct ComputerUseSessionContract: Equatable {
    let id: UUID
    let conversationID: String
    let scopeID: String
    let intent: String
    let target: ComputerUseTargetIdentity
    let maxActions: Int
    let maxDuration: TimeInterval
    let startedAt: Date

    private(set) var state: ComputerUseSessionState = .idle
    private(set) var permission: ComputerUsePermissionState = .unknown
    private(set) var actionsUsed = 0
    private(set) var currentStep: String?
    private(set) var targetGeneration = 0

    init(
        conversationID: String,
        scopeID: String,
        intent: String,
        target: ComputerUseTargetIdentity,
        maxActions: Int = 25,
        maxDuration: TimeInterval = 120,
        startedAt: Date = Date(),
        id: UUID = UUID()
    ) {
        self.id = id
        self.conversationID = conversationID
        self.scopeID = scopeID
        self.intent = intent
        self.target = target
        self.maxActions = max(1, maxActions)
        self.maxDuration = max(0, maxDuration)
        self.startedAt = startedAt
    }

    var isTerminal: Bool {
        switch state {
        case .stopped, .completed, .failed: return true
        default: return false
        }
    }

    func isExpired(at now: Date) -> Bool {
        now.timeIntervalSince(startedAt) >= maxDuration
    }

    func accepts(_ identity: ComputerUseTargetIdentity) -> Bool {
        target == identity
    }

    @discardableResult
    mutating func observe(at now: Date = Date()) -> Bool {
        guard !isExpired(at: now), state == .idle || state == .observing else {
            return false
        }
        state = .observing
        return true
    }

    @discardableResult
    mutating func requestApproval() -> Bool {
        guard state == .observing else { return false }
        permission = .pending
        state = .awaitingApproval
        return true
    }

    @discardableResult
    mutating func approve() -> Bool {
        guard state == .awaitingApproval else { return false }
        permission = .approved
        state = .observing
        return true
    }

    @discardableResult
    mutating func deny() -> Bool {
        guard state == .awaitingApproval else { return false }
        permission = .denied
        state = .failed
        return true
    }

    @discardableResult
    mutating func beginAction(step: String, at now: Date = Date()) -> Bool {
        guard !isExpired(at: now), state == .observing,
            actionsUsed < maxActions else {
            if !isTerminal { state = .failed }
            return false
        }
        actionsUsed += 1
        currentStep = step
        state = .acting
        return true
    }

    @discardableResult
    mutating func settle() -> Bool {
        guard state == .acting else { return false }
        state = .settling
        return true
    }

    @discardableResult
    mutating func verify() -> Bool {
        guard state == .settling else { return false }
        state = .verifying
        return true
    }

    /// Closes one observe → act → settle → verify turn while keeping the bounded session alive.
    @discardableResult
    mutating func finishAction() -> Bool {
        guard settle(), verify() else { return false }
        state = .observing
        currentStep = nil
        return true
    }

    @discardableResult
    mutating func complete() -> Bool {
        guard state == .verifying else { return false }
        state = .completed
        return true
    }

    @discardableResult
    mutating func pause() -> Bool {
        guard !isTerminal else { return false }
        state = .paused
        targetGeneration += 1
        return true
    }

    @discardableResult
    mutating func resume() -> Bool {
        guard state == .paused else { return false }
        state = .observing
        return true
    }

    @discardableResult
    mutating func stop() -> Bool {
        guard !isTerminal else { return false }
        state = .stopped
        targetGeneration += 1
        return true
    }

    @discardableResult
    mutating func fail() -> Bool {
        guard !isTerminal else { return false }
        state = .failed
        targetGeneration += 1
        return true
    }
}

@MainActor
final class ComputerUseSession: ObservableObject {
    static let shared = ComputerUseSession()

    @Published private(set) var appName: String?
    @Published private(set) var state: ComputerUseSessionState = .idle
    private var bundleID: String?
    private(set) var actionToken: ComputerUseActionToken?
    private(set) var contract: ComputerUseSessionContract?

    /// How long a Stop holds. Long enough to outlast the model's next few tool calls, short
    /// enough that asking again a moment later is not blocked all session.
    static let stopCooldown: TimeInterval = 30
    /// The pill hides this long after the last step.
    static let idleHide: TimeInterval = 6

    private var stoppedAt: Date?
    private var hideTask: Task<Void, Never>?
    private var panel: NSPanel?
    private var escMonitor: Any?
    private var userInputMonitor: Any?

    private init() {}

    static func windowID(for processID: pid_t) -> CGWindowID? {
        let app = AXUIElementCreateApplication(processID)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            app, kAXFocusedWindowAttribute as CFString, &value) == .success,
            let window = value, CFGetTypeID(window) == AXUIElementGetTypeID()
        else { return nil }
        var id = CGWindowID(0)
        return _AXUIElementGetWindow(window as! AXUIElement, &id) == .success ? id : nil
    }

    var isStopped: Bool {
        if let stoppedAt, Date().timeIntervalSince(stoppedAt) < Self.stopCooldown { return true }
        return false
    }

    /// Starts one host-owned session, or admits another observation/action into it.
    @discardableResult
    func began(
        appName: String,
        bundleID: String,
        conversationID: String = "general",
        scopeID: String = "general",
        processID: pid_t = 0,
        windowID: CGWindowID? = nil,
        intent: String = "Computer Use"
    ) -> Bool {
        self.appName = appName
        self.bundleID = bundleID
        if contract == nil || contract?.isTerminal == true {
            contract = ComputerUseSessionContract(
                conversationID: conversationID,
                scopeID: scopeID,
                intent: intent,
                target: ComputerUseTargetIdentity(
                    bundleID: bundleID, processID: processID, windowID: windowID))
        }
        guard let windowID,
            contract?.conversationID == conversationID,
            contract?.scopeID == scopeID,
            contract?.intent == intent,
            contract?.accepts(ComputerUseTargetIdentity(
                bundleID: bundleID, processID: processID, windowID: windowID)) == true
        else {
            _ = contract?.pause()
            state = contract?.state ?? .paused
            return false
        }
        state = contract?.state ?? .idle
        showPanel()
        armEscape()
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.idleHide * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.idleEnd()
        }
        return true
    }

    @discardableResult
    func beginObservation(
        appName: String, bundleID: String, processID: pid_t, windowID: CGWindowID?,
        scope: GeneralChatScope?, intent: String = "Computer Use"
    ) -> Bool {
        guard began(
            appName: appName, bundleID: bundleID, conversationID: scope?.storageKey ?? "general",
            scopeID: scope?.storageKey ?? "general", processID: processID, windowID: windowID,
            intent: intent), var contract else { return false }
        let accepted = contract.observe()
        self.contract = contract
        state = contract.state
        return accepted
    }

    @discardableResult
    func beginAction(
        appName: String, bundleID: String, processID: pid_t, windowID: CGWindowID?,
        scope: GeneralChatScope?, step: String, intent: String = "Computer Use"
    ) -> Bool {
        guard began(
            appName: appName, bundleID: bundleID, conversationID: scope?.storageKey ?? "general",
            scopeID: scope?.storageKey ?? "general", processID: processID, windowID: windowID,
            intent: intent), var contract else { return false }
        if contract.state == .idle { _ = contract.observe() }
        let accepted = contract.beginAction(step: step)
        self.contract = contract
        state = contract.state
        actionToken = accepted
            ? ComputerUseActionToken(sessionID: contract.id, targetGeneration: contract.targetGeneration)
            : nil
        return accepted
    }

    @discardableResult
    func finishAction() -> Bool {
        guard var contract else { return false }
        let finished = contract.finishAction()
        self.contract = contract
        state = contract.state
        return finished
    }

    @discardableResult
    func failAction() -> Bool {
        guard var contract else { return false }
        let failed = contract.fail()
        self.contract = contract
        state = contract.state
        return failed
    }

    func actionStillValid() -> Bool {
        guard let actionToken else { return false }
        return actionStillValid(actionToken)
    }

    func actionStillValid(_ token: ComputerUseActionToken) -> Bool {
        guard let contract else { return false }
        return contract.id == token.sessionID
            && contract.targetGeneration == token.targetGeneration
            && contract.state == .acting
            && !contract.isExpired(at: Date())
    }

    func stop() {
        stoppedAt = Date()
        _ = contract?.stop()
        state = contract?.state ?? .stopped
        // A stopped run is not a route worth remembering.
        ComputerUseSkillRecorder.shared.discard(bundleID: bundleID)
        end()
    }

    func takeover() {
        guard var contract else { return }
        _ = contract.pause()
        self.contract = contract
        state = contract.state
        ComputerUseSkillRecorder.shared.discard(bundleID: bundleID)
        end()
    }

    /// The run went quiet: save it as a skill if it earned one.
    private func idleEnd() {
        if let bundleID { ComputerUseSkillRecorder.shared.finish(bundleID: bundleID) }
        end()
    }

    private func end() {
        hideTask?.cancel()
        hideTask = nil
        appName = nil
        if contract == nil { state = .idle }
        panel?.orderOut(nil)
        if let escMonitor {
            NSEvent.removeMonitor(escMonitor)
            self.escMonitor = nil
        }
        if let userInputMonitor {
            NSEvent.removeMonitor(userInputMonitor)
            self.userInputMonitor = nil
        }
    }

    // MARK: Esc

    private func armEscape() {
        guard escMonitor == nil else { return }
        escMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53 else { return }  // Esc
            Task { @MainActor in self?.stop() }
        }
        userInputMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown, .scrollWheel]
        ) { [weak self] event in
            guard event.keyCode != 53 else { return }
            Task { @MainActor in self?.takeover() }
        }
    }

    // MARK: Pill

    private func showPanel() {
        if panel == nil {
            let host = NSHostingView(rootView: ComputerUsePill(session: self))
            host.frame = NSRect(x: 0, y: 0, width: 300, height: 40)
            let p = NSPanel(
                contentRect: host.frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered, defer: false)
            p.contentView = host
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.level = .statusBar
            p.hidesOnDeactivate = false
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel = p
        }
        if let screen = NSScreen.main, let panel {
            let frame = screen.visibleFrame
            panel.setFrameOrigin(
                NSPoint(x: frame.midX - panel.frame.width / 2, y: frame.maxY - panel.frame.height - 12))
        }
        panel?.orderFrontRegardless()
    }
}

private struct ComputerUsePill: View {
    @ObservedObject var session: ComputerUseSession

    var body: some View {
        HStack(spacing: 10) {
            Circle().fill(Color.green).frame(width: 8, height: 8)
            Text("DoraX is operating \(session.appName ?? "an app")")
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
            Spacer(minLength: 4)
            Button("Stop  esc") { session.stop() }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .frame(width: 300, height: 40)
        .background(.regularMaterial, in: Capsule())
    }
}
