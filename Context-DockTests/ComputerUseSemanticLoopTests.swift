import Testing
import Foundation
@testable import Context_Dock

struct ComputerUseSemanticLoopTests {
    private let target = ComputerUseTargetIdentity(bundleID: "com.example.App", processID: 42, windowID: 7)

    @Test(arguments: [
        ComputerUseEvidenceKind.accessibility,
        .menu,
        .script,
        .pixel,
        .pixelOCR,
    ])
    func changedStateIsVerifiedForEveryEvidenceSource(_ kind: ComputerUseEvidenceKind) {
        var loop = ComputerUseSemanticLoop(target: target)
        let before = ComputerUseObservation(kind: kind, target: target, fingerprint: "before", summary: "before")
        let after = ComputerUseObservation(kind: kind, target: target, fingerprint: "after", summary: "after")

        #expect(loop.begin(actionKey: "one", before: before) == nil)
        #expect(loop.finish(before: before, after: after).status == .verified)
    }

    @Test func staleAndChangedWindowCannotClaimSuccess() {
        var loop = ComputerUseSemanticLoop(target: target)
        let before = ComputerUseObservation(kind: .accessibility, target: target, fingerprint: "before", summary: "before")
        let changed = ComputerUseObservation(
            kind: .accessibility,
            target: ComputerUseTargetIdentity(bundleID: target.bundleID, processID: target.processID, windowID: 8),
            fingerprint: "after",
            summary: "after")

        #expect(loop.begin(actionKey: "one", before: before) == nil)
        let outcome = loop.finish(before: before, after: changed)
        #expect(outcome.control == .scopeChanged)
        #expect(!outcome.claimsSuccess)
    }

    @Test func repeatedIdenticalActionStallsSafely() {
        var loop = ComputerUseSemanticLoop(target: target, maxIdenticalStates: 1)
        let observation = ComputerUseObservation(kind: .pixel, target: target, fingerprint: "same", summary: "same")

        #expect(loop.begin(actionKey: "click|t1", before: observation) == nil)
        _ = loop.finish(before: observation, after: observation)
        #expect(loop.begin(actionKey: "click|t1", before: observation) == nil)
        let outcome = loop.finish(before: observation, after: observation)
        #expect(outcome.control == .stalled)
        #expect(outcome.status == .unverified)
    }

    @Test func repeatedIdenticalStateStallsEvenWhenActionsDiffer() {
        var loop = ComputerUseSemanticLoop(target: target, maxIdenticalStates: 1)
        let first = ComputerUseObservation(kind: .menu, target: target, fingerprint: "same", summary: "same")
        let second = ComputerUseObservation(kind: .menu, target: target, fingerprint: "same", summary: "same")

        #expect(loop.begin(actionKey: "open", before: first) == nil)
        _ = loop.finish(before: first, after: second)
        #expect(loop.begin(actionKey: "focus", before: second) == nil)
        let outcome = loop.finish(before: second, after: second)
        #expect(outcome.control == .stalled)
        #expect(!outcome.claimsSuccess)
    }

    @Test func verifierCanContradictChangedEvidence() {
        var loop = ComputerUseSemanticLoop(target: target)
        let before = ComputerUseObservation(kind: .script, target: target, fingerprint: "before", summary: "before")
        let after = ComputerUseObservation(kind: .script, target: target, fingerprint: "after", summary: "still present")

        #expect(loop.begin(actionKey: "move", before: before) == nil)
        let outcome = loop.finish(
            before: before, after: after, verification: .contradicted, message: "The source file is still present.")
        #expect(outcome.status == .contradicted)
        #expect(!outcome.claimsSuccess)
    }
}
