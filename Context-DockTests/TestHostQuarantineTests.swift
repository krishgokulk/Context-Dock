//
//  TestHostQuarantineTests.swift
//  Context-DockTests
//
//  Verifies that when running in the test host, all GUI window creation,
//  AX monitoring, and background loops are quarantined and inactive.
//

import Foundation
import Testing

@testable import Context_Dock

@MainActor
struct TestHostQuarantineTests {
    @Test func testHostRecognizesHostingEnvironment() {
        #expect(AppDelegate.isHostingTests)
    }

    @Test func cornerDockControllerIsHeadlessAndHasNoLiveWindow() {
        #expect(CornerDockController.shared.isHeadless == true)
        #expect(CornerDockController.shared.window == nil)
    }

    @Test func menuWarmingIsInactiveInTestHost() {
        #expect(MenuWarmCacheService.shared.isWarmingActive == false)
    }

    @Test func axObserverManagerPoolIsEmptyInTestHost() {
        #expect(AXObserverManager.shared.activeObserverCount == 0)
    }

    @Test func watchdogReportsNoStallAtBaseline() {
        #expect(TestHostMainActorWatchdog.shared.isMainActorStalled == false)
    }

    @Test func chatAndPetStoresUseIsolatedStorageInTestHost() throws {
        #expect(TestHostIsolation.userDefaults !== UserDefaults.standard)
        let chatsDir = try #require(TestHostIsolation.appPanelChatsDirectory)
        #expect(chatsDir.path.hasPrefix(FileManager.default.temporaryDirectory.path))

        let markerKey = "dorax.test.isolation.\(UUID().uuidString)"
        let markerMsg = [AIChatMessage(role: .user, content: "Test-only trip check")]
        GeneralAIChatConversationStore.save(markerMsg, key: markerKey)
        defer { TestHostIsolation.userDefaults.removeObject(forKey: markerKey) }

        #expect(UserDefaults.standard.data(forKey: markerKey) == nil)
        #expect(GeneralAIChatConversationStore.load(key: markerKey).map(\.content) == ["Test-only trip check"])
    }

    @Test func detachedPetsStayHeadlessInTestHost() {
        let manager = DetachedPetManager.shared
        defer { manager.closeAll() }
        let petID = AppPetID.app(bundleID: "com.example.quarantine-\(UUID().uuidString)")
        let controller = manager.detachPet(petID: petID, appName: "QuarantinePet", at: CGPoint(x: 100, y: 100))
        defer { DetachedPetStore.removeRecord(for: petID) }

        #expect(controller.isHeadless == true)
        #expect(controller.panel.isVisible == false)
    }
}
