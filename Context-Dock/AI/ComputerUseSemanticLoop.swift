import Foundation

/// The evidence source is descriptive only; every route still returns VerificationStatus.
enum ComputerUseEvidenceKind: String, Codable, Sendable {
    case accessibility
    case menu
    case script
    case pixel
}

struct ComputerUseObservation: Equatable, Sendable {
    let kind: ComputerUseEvidenceKind
    let target: ComputerUseTargetIdentity
    let fingerprint: String
    let summary: String
}

struct ComputerUseLoopOutcome: Equatable, Sendable {
    enum Control: Equatable, Sendable {
        case proceed
        case staleTarget
        case scopeChanged
        case stalled
    }

    let control: Control
    let status: VerificationStatus
    let message: String

    var claimsSuccess: Bool { status.claimsSuccess && control == .proceed }
}

/// Pure observe → one action → settle → verify policy shared by every Computer Use route.
/// Execution stays in the route-specific host; this type only decides what the evidence proves.
struct ComputerUseSemanticLoop: Equatable, Sendable {
    let target: ComputerUseTargetIdentity
    let maxActions: Int
    let maxIdenticalStates: Int

    private(set) var actionsUsed = 0
    private var lastActionKey: String?
    private var identicalStates = 0

    init(
        target: ComputerUseTargetIdentity,
        maxActions: Int = 25,
        maxIdenticalStates: Int = 2
    ) {
        self.target = target
        self.maxActions = max(1, maxActions)
        self.maxIdenticalStates = max(1, maxIdenticalStates)
    }

    mutating func begin(actionKey: String, before: ComputerUseObservation) -> ComputerUseLoopOutcome? {
        guard before.target == target else {
            return outcome(.staleTarget, .unverified, "The target changed before the action ran.")
        }
        guard actionsUsed < maxActions else {
            return outcome(.stalled, .unverified, "The Computer Use action budget is exhausted.")
        }
        actionsUsed += 1
        if actionKey == lastActionKey {
            identicalStates += 1
        } else {
            lastActionKey = actionKey
            identicalStates = 1
        }
        guard identicalStates <= maxIdenticalStates else {
            return outcome(.stalled, .unverified, "The same action produced no progress; the run is stalled.")
        }
        return nil
    }

    func finish(
        before: ComputerUseObservation,
        after: ComputerUseObservation,
        verification: VerificationStatus? = nil,
        message: String? = nil
    ) -> ComputerUseLoopOutcome {
        guard before.target == target, after.target == target else {
            return outcome(.scopeChanged, .unverified, "The app or window changed while the action settled.")
        }
        if let verification, verification != .notApplicable {
            return outcome(.proceed, verification, message ?? after.summary)
        }
        guard before.kind == after.kind else {
            return outcome(.proceed, .unverified, "The evidence source changed before verification.")
        }
        guard before.fingerprint != after.fingerprint else {
            return outcome(.proceed, .unverified, "The observed state did not change after the action.")
        }
        return outcome(
            .proceed,
            .verified,
            message ?? ("The observed " + after.kind.rawValue + " state changed."))
    }

    private func outcome(
        _ control: ComputerUseLoopOutcome.Control,
        _ status: VerificationStatus,
        _ message: String
    ) -> ComputerUseLoopOutcome {
        ComputerUseLoopOutcome(control: control, status: status, message: message)
    }
}
