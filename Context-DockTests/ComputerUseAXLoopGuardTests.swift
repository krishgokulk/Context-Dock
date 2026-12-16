import XCTest

@testable import Context_Dock

final class ComputerUseAXLoopGuardTests: XCTestCase {

    func testDistinctActionsProceed() {
        var g = AXLoopGuard()
        XCTAssertEqual(g.record(actionKey: "click|e1|"), .proceed)
        XCTAssertEqual(g.record(actionKey: "click|e2|"), .proceed)
        XCTAssertEqual(g.record(actionKey: "type|e3|hi"), .proceed)
    }

    func testThirdIdenticalActionStalls() {
        var g = AXLoopGuard()
        XCTAssertEqual(g.record(actionKey: "click|e1|"), .proceed)
        XCTAssertEqual(g.record(actionKey: "click|e1|"), .proceed)
        XCTAssertEqual(g.record(actionKey: "click|e1|"), .stalled)
    }

    func testBudgetExhausts() {
        var g = AXLoopGuard(maxSteps: 3)
        for i in 0..<3 { XCTAssertEqual(g.record(actionKey: "click|e\(i)|"), .proceed) }
        XCTAssertEqual(g.record(actionKey: "click|e9|"), .budgetExhausted)
    }
}

final class ComputerUseSessionContractTests: XCTestCase {

    private let target = ComputerUseTargetIdentity(bundleID: "com.example.App", processID: 42, windowID: 7)

    func testLifecycleKeepsOneBoundedSessionAcrossActions() {
        var session = ComputerUseSessionContract(
            conversationID: "conversation-1", scopeID: "app:com.example.App", intent: "Save",
            target: target, maxActions: 2, startedAt: Date(timeIntervalSince1970: 100))

        XCTAssertEqual(session.state, .idle)
        XCTAssertTrue(session.observe(at: Date(timeIntervalSince1970: 101)))
        XCTAssertTrue(session.requestApproval())
        XCTAssertTrue(session.approve())
        XCTAssertTrue(session.beginAction(step: "menu:Save", at: Date(timeIntervalSince1970: 102)))
        XCTAssertTrue(session.finishAction())
        XCTAssertEqual(session.state, .observing)
        XCTAssertEqual(session.actionsUsed, 1)
        XCTAssertTrue(session.beginAction(step: "verify:file", at: Date(timeIntervalSince1970: 103)))
        XCTAssertTrue(session.finishAction())
        XCTAssertEqual(session.actionsUsed, 2)
        XCTAssertFalse(session.beginAction(step: "third", at: Date(timeIntervalSince1970: 104)))
        XCTAssertEqual(session.state, .failed)
    }

    func testStopInvalidatesPendingWorkAndTargetGeneration() {
        var session = ComputerUseSessionContract(
            conversationID: "conversation-1", scopeID: "general", intent: "Click",
            target: target, startedAt: Date(timeIntervalSince1970: 100))
        XCTAssertTrue(session.observe(at: Date(timeIntervalSince1970: 101)))
        XCTAssertTrue(session.requestApproval())
        let generation = session.targetGeneration
        XCTAssertTrue(session.stop())
        XCTAssertEqual(session.state, .stopped)
        XCTAssertGreaterThan(session.targetGeneration, generation)
        XCTAssertFalse(session.approve())
        XCTAssertFalse(session.resume())
    }

    func testTakeoverPausesAndInvalidatesPendingWork() {
        var session = ComputerUseSessionContract(
            conversationID: "conversation-1", scopeID: "general", intent: "Click",
            target: target, startedAt: Date(timeIntervalSince1970: 100))
        XCTAssertTrue(session.observe(at: Date(timeIntervalSince1970: 101)))
        let generation = session.targetGeneration
        XCTAssertTrue(session.pause())
        XCTAssertEqual(session.state, .paused)
        XCTAssertGreaterThan(session.targetGeneration, generation)
        XCTAssertFalse(session.beginAction(step: "stale", at: Date(timeIntervalSince1970: 102)))
    }

    func testVerificationStatesStayDistinctForTheOverlay() {
        XCTAssertNotEqual(VerificationStatus.verified, .unverified)
        XCTAssertNotEqual(VerificationStatus.unverified, .contradicted)
        XCTAssertEqual(VerificationStatus.verified.chipLabel, "Verified")
        XCTAssertEqual(VerificationStatus.unverified.chipLabel, "Unconfirmed")
        XCTAssertEqual(VerificationStatus.contradicted.chipLabel, "Did not land")
    }

    func testTargetAndTimeBoundsAreStrict() {
        var session = ComputerUseSessionContract(
            conversationID: "conversation-1", scopeID: "general", intent: "Click",
            target: target, maxDuration: 2, startedAt: Date(timeIntervalSince1970: 100))
        XCTAssertTrue(session.accepts(target))
        XCTAssertFalse(session.accepts(ComputerUseTargetIdentity(bundleID: target.bundleID, processID: 43, windowID: 7)))
        XCTAssertTrue(session.isExpired(at: Date(timeIntervalSince1970: 102)))
        XCTAssertFalse(session.observe(at: Date(timeIntervalSince1970: 102)))
        XCTAssertEqual(session.state, .idle)
    }
}
