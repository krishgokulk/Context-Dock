// ReceiptsHistoryTests.swift
// Context-DockTests
//
// Acceptance tests for Issue #38 (B5 · Receipts & history):
// - Loading, incremental disk reload, standalone deterministic recording, and MCP tool
//   receipt capture in `TaskRunStore` using `DoraXActionReceipt`.
// - Grouping ("today" vs "earlier"), summary counts, and scope/text filtering.
// - Honest verification badges (`Verified` vs `Succeeded` vs `Verification failed`).
// - #37 privacy boundaries (provider locality, private-read concealment by default,
//   withheld-from-cloud detection, and secret token redaction).
// - Settings search discoverability for `"receipts"` and `"history"`.

import Foundation
import Testing

@testable import Context_Dock

@MainActor
@Suite("Issue #38 — B5 Receipts & History")
struct ReceiptsHistoryTests {

    private func makeIsolatedStore() -> (URL, TaskRunStore) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ReceiptsHistoryTests-\(UUID().uuidString)", isDirectory: true)
        let store = TaskRunStore(directory: dir)
        return (dir, store)
    }

    @Test("Settings search finds Receipts & History for 'receipts' and 'history' while keeping 8 sidebar groups")
    func settingsSearchFindsReceiptsAndHistory() {
        #expect(SettingsNavigation.destinations.count == 8)
        #expect(SettingsNavigation.group(for: .receiptsHistory).first == .advanced)
        #expect(SettingsSearch.matches("receipts") == [.receiptsHistory])
        #expect(SettingsSearch.matches("history") == [.receiptsHistory])
        #expect(SettingsSearch.matches("settings receipts") == [.receiptsHistory])
        #expect(SettingsSearch.matches("settings history") == [.receiptsHistory])

        var opened: SettingsPage?
        let rows = SettingsSearch.rows(for: "receipts") { opened = $0 }
        #expect(rows.count == 1)
        if case .dock(let pill) = rows.first {
            #expect(pill.name == "Receipts & History")
            pill.execute()
            #expect(opened == .receiptsHistory)
        } else {
            Issue.record("Expected dock row for Receipts & History")
        }
    }

    @Test("TaskRunStore persists tracked, standalone, and incremental disk runs with DoraXActionReceipt")
    func taskRunStorePersistsAndReloadsRunsAndReceipts() async throws {
        let (dir, store) = makeIsolatedStore()
        defer { try? FileManager.default.removeItem(at: dir) }

        try await TaskRunStore.$testStoreOverride.withValue(store) {
            try await store.track(
                request: "Create reminder to submit invoice",
                provider: AIProvider.onDevice.rawValue,
                resumedFrom: nil,
                maxToolCalls: 4
            ) {
                _ = AIProviderService.ExecutedCommand(
                    command: "run_capability(reminders.create)",
                    output: "Created reminder 'Submit invoice'",
                    success: true
                )
                _ = AIProviderService.ExecutedCommand(
                    command: "verify_outcome(reminders.create)",
                    output: "Observed 'Submit invoice' in open reminders",
                    success: true,
                    isVerification: true
                )
                // Standalone call inside an active run appends instead of duplicating the run.
                store.recordStandaloneRun(
                    request: "Nested helper",
                    provider: "deterministic",
                    receipts: [
                        DoraXActionReceipt(
                            command: "route(menuCommand, View ▸ Refresh)",
                            output: "Done",
                            success: true
                        )
                    ]
                )
            }

            store.recordStandaloneRun(
                request: "Split window left",
                provider: "deterministic",
                receipts: [
                    DoraXActionReceipt(
                        command: "window.left(Finder)",
                        output: "Applied Split Left to Finder",
                        success: true
                    )
                ]
            )
        }

        let reopened = TaskRunStore(directory: dir)
        let loaded = reopened.allRuns()
        #expect(loaded.count == 2)

        let tracked = try #require(loaded.first { $0.request == "Create reminder to submit invoice" })
        #expect(tracked.status == .completed)
        #expect(tracked.receipts.count == 3)
        #expect(tracked.receipts.contains { $0.command == "verify_outcome(reminders.create)" && $0.isVerification })

        // External file written after launch appears on `allRuns(reloadingFromDisk: true)`.
        let externalID = UUID()
        let now = Date()
        let externalRun = TaskRunStore.Run(
            id: externalID,
            request: "External disk run",
            provider: "deterministic",
            createdAt: now,
            updatedAt: now,
            status: .failed,
            receipts: [
                DoraXActionReceipt(
                    command: "pack(SystemUtilities/toggle-dark-mode)",
                    output: "AppleEvents denied",
                    success: false,
                    recordedAt: now
                )
            ],
            finalResponse: nil,
            failure: "AppleEvents denied",
            resumedFrom: nil,
            objective: "External disk run",
            currentNode: nil,
            completedNodes: [],
            budget: TaskRunStore.Budget(maxToolCalls: 1, maxAttempts: 1, maxWallClockSeconds: 120),
            failures: [],
            actionCheckpoints: []
        )
        let data = try JSONEncoder.taskRun.encode(externalRun)
        try data.write(to: dir.appendingPathComponent("\(externalID.uuidString).json"), options: .atomic)

        let refreshed = reopened.allRuns(reloadingFromDisk: true)
        #expect(refreshed.count == 3)
        #expect(refreshed.contains { $0.id == externalID && $0.status == .failed })
    }

    @Test("DoraXMCPServer tool execution records a DoraXActionReceipt onto the active CLI turn run")
    func mcpServerToolCallRecordsReceiptOnActiveRun() async throws {
        let (dir, store) = makeIsolatedStore()
        defer { try? FileManager.default.removeItem(at: dir) }

        try await TaskRunStore.$testStoreOverride.withValue(store) {
            try await store.track(
                request: "List capabilities via MCP",
                provider: AIProvider.claudeCode.rawValue,
                resumedFrom: nil,
                maxToolCalls: 3
            ) {
                let turn = AgentToolRegistry.shared.beginTurn(userText: ["list capabilities"])
                defer { AgentToolRegistry.shared.endTurn(turn) }

                let out = await DoraXMCPServer.shared.callTool(
                    named: "dorax_list_capabilities",
                    arguments: [:],
                    attended: false,
                    turn: turn
                )
                #expect(!out.isEmpty)
            }
        }

        let run = try #require(store.allRuns().first)
        #expect(run.receipts.count == 1)
        #expect(run.receipts.first?.command == "dorax_list_capabilities")
        #expect(run.receipts.first?.success == true)
    }

    @Test("Grouping separates Today from Earlier, computes Today summary, and filters by scope and text")
    func groupingAndFilteringTodayVsEarlier() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 15, minute: 30)))
        let earlierToday = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 9, minute: 15)))
        let yesterday = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 21, minute: 0)))

        let verifiedToday = makeRun(
            request: "Create folder Reports",
            provider: "deterministic",
            createdAt: now,
            status: .completed,
            receipts: [
                DoraXActionReceipt(command: "run_capability(finder.newFolder)", output: "Created Reports", success: true, recordedAt: now),
                DoraXActionReceipt(command: "verify_adapter_outcome(New Folder)", output: "Directory exists", success: true, isVerification: true, recordedAt: now),
            ]
        )
        let failedToday = makeRun(
            request: "Run missing CLI",
            provider: AIProvider.anthropic.rawValue,
            createdAt: earlierToday,
            status: .failed,
            failure: "Command not found",
            receipts: [
                DoraXActionReceipt(command: "run_command(missing-tool)", output: "not found", success: false, recordedAt: earlierToday)
            ]
        )
        let internalNoiseToday = makeRun(
            request: "Ran `Search Notes` for Notes. Output:\n\n2 notes",
            provider: AIProvider.claudeCode.rawValue,
            createdAt: earlierToday,
            status: .completed,
            receipts: []
        )
        let chatOnlyYesterday = makeRun(
            request: "Explain Swift actors",
            provider: AIProvider.onDevice.rawValue,
            createdAt: yesterday,
            status: .completed,
            receipts: []
        )

        let runs = [chatOnlyYesterday, internalNoiseToday, failedToday, verifiedToday]

        let allSnapshot = ReceiptsHistoryPresentation.buildSnapshot(
            from: runs, filter: .all, query: "", now: now, calendar: calendar
        )
        // Internal zero-receipt phrasing pass is filtered out automatically.
        #expect(allSnapshot.totalVisibleCount == 3)
        #expect(allSnapshot.todayRuns.map(\.id) == [verifiedToday.id, failedToday.id])
        #expect(allSnapshot.earlierRuns.map(\.id) == [chatOnlyYesterday.id])
        #expect(allSnapshot.todaySummary == ReceiptsHistoryTodaySummary(
            runCount: 2,
            actionReceiptCount: 2,
            verifiedCount: 1,
            failedCount: 1
        ))

        let todayOnly = ReceiptsHistoryPresentation.buildSnapshot(
            from: runs, filter: .today, query: "", now: now, calendar: calendar
        )
        #expect(todayOnly.todayRuns.count == 2)
        #expect(todayOnly.earlierRuns.isEmpty)

        let actionsOnly = ReceiptsHistoryPresentation.buildSnapshot(
            from: runs, filter: .withReceipts, query: "", now: now, calendar: calendar
        )
        #expect(actionsOnly.todayRuns.count == 2)
        #expect(actionsOnly.earlierRuns.isEmpty)

        let failedOnly = ReceiptsHistoryPresentation.buildSnapshot(
            from: runs, filter: .failed, query: "", now: now, calendar: calendar
        )
        #expect(failedOnly.todayRuns.map(\.id) == [failedToday.id])
        #expect(failedOnly.earlierRuns.isEmpty)

        let queryFiltered = ReceiptsHistoryPresentation.buildSnapshot(
            from: runs, filter: .all, query: "finder.newFolder", now: now, calendar: calendar
        )
        #expect(queryFiltered.todayRuns.map(\.id) == [verifiedToday.id])
        #expect(queryFiltered.earlierRuns.isEmpty)
    }

    @Test("Honest verification badges never mark unverified executor output as Verified")
    func honestVerificationBadgesAndTimestamps() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 14, minute: 0)))
        let earlier = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 8, minute: 30)))

        let actionOnly = DoraXActionReceipt(command: "route(menuCommand, New Tab)", output: "Done", success: true, isVerification: false)
        let actionFailed = DoraXActionReceipt(command: "route(menuCommand, Save)", output: "Disabled", success: false, isVerification: false)
        let readBackPass = DoraXActionReceipt(command: "verify_menu_outcome(Safari)", output: "Tab count +1", success: true, isVerification: true)
        let readBackFail = DoraXActionReceipt(command: "verify_menu_outcome(Safari)", output: "No window diff", success: false, isVerification: true)

        #expect(ReceiptsHistoryPresentation.badge(for: actionOnly) == .actionSucceeded)
        #expect(ReceiptsHistoryPresentation.badge(for: actionFailed) == .actionFailed)
        #expect(ReceiptsHistoryPresentation.badge(for: readBackPass) == .verified)
        #expect(ReceiptsHistoryPresentation.badge(for: readBackFail) == .verificationFailed)

        let unverifiedRun = makeRun(request: "Open new tab", provider: "deterministic", createdAt: now, status: .completed, receipts: [actionOnly])
        let verifiedRun = makeRun(request: "Open new tab", provider: "deterministic", createdAt: now, status: .completed, receipts: [actionOnly, readBackPass])
        let contradictedRun = makeRun(request: "Open new tab", provider: "deterministic", createdAt: now, status: .completed, receipts: [actionOnly, readBackFail])

        #expect(ReceiptsHistoryPresentation.runVerification(for: unverifiedRun) == .noIndependentReadBack)
        #expect(ReceiptsHistoryPresentation.runVerification(for: verifiedRun) == .verified)
        #expect(ReceiptsHistoryPresentation.runVerification(for: contradictedRun) == .verificationFailed)

        let todayStamp = ReceiptsHistoryPresentation.formatTimestamp(now, now: now, calendar: calendar)
        let earlierStamp = ReceiptsHistoryPresentation.formatTimestamp(earlier, now: now, calendar: calendar)
        #expect(!todayStamp.isEmpty)
        #expect(!earlierStamp.isEmpty)
        #expect(todayStamp != earlierStamp)
    }

    @Test("Respects #37 privacy boundaries: locality classification, private-read concealment, withheld badge, and secret redaction")
    func respectsPrivacyBoundariesAndRedactsSecrets() {
        #expect(ReceiptsHistoryPresentation.providerSummary(for: "deterministic").isLocal)
        #expect(ReceiptsHistoryPresentation.providerSummary(for: AIProvider.onDevice.rawValue).isLocal)
        #expect(ReceiptsHistoryPresentation.providerSummary(for: AIProvider.ollama.rawValue).isLocal)
        #expect(!ReceiptsHistoryPresentation.providerSummary(for: AIProvider.anthropic.rawValue).isLocal)
        #expect(!ReceiptsHistoryPresentation.providerSummary(for: AIProvider.chatGPTSubscription.rawValue).isLocal)

        let privateMailReceipt = DoraXActionReceipt(
            command: "run_capability(mail.unread)",
            output: "Subject: Confidential board packet from CEO",
            success: true
        )
        #expect(ReceiptsHistoryPresentation.isPrivateReadReceipt(privateMailReceipt))
        let concealed = ReceiptsHistoryPresentation.visibleObservation(for: privateMailReceipt, isRevealed: false)
        #expect(!concealed.contains("Confidential board packet"))
        let revealed = ReceiptsHistoryPresentation.visibleObservation(for: privateMailReceipt, isRevealed: true)
        #expect(revealed.contains("Confidential board packet"))

        // Unrevealed private-read payloads are not leaked through substring search matching.
        let privateRun = makeRun(
            request: "Check unread mail",
            provider: AIProvider.onDevice.rawValue,
            createdAt: Date(),
            status: .completed,
            receipts: [privateMailReceipt]
        )
        let leakedMatch = ReceiptsHistoryPresentation.buildSnapshot(
            from: [privateRun], filter: .all, query: "Confidential board packet"
        )
        #expect(leakedMatch.isEmpty)

        // Write-only capabilities in private domains are actions, not private-data reads.
        let mailSendReceipt = DoraXActionReceipt(
            command: "run_capability(mail.createDraft)",
            output: "Created draft in Mail",
            success: true
        )
        #expect(!ReceiptsHistoryPresentation.isPrivateReadReceipt(mailSendReceipt))

        let withheldReceipt = DoraXActionReceipt(
            command: "read_selection",
            output: PrivateContextPolicy.withheldToolResult,
            success: true
        )
        #expect(ReceiptsHistoryPresentation.isWithheldFromCloud(withheldReceipt))
        #expect(!ReceiptsHistoryPresentation.isPrivateReadReceipt(withheldReceipt))

        let secretBearing = DoraXActionReceipt(
            command: "run_command(curl -H 'Authorization: Bearer secretToken123456789')",
            output: "Using key sk-proj-1234567890abcdefghijklmnop",
            success: true
        )
        #expect(!ReceiptsHistoryPresentation.scrubSecrets(secretBearing.command).contains("secretToken123456789"))
        #expect(!ReceiptsHistoryPresentation.visibleObservation(for: secretBearing, isRevealed: false).contains("sk-proj-"))
    }

    private func makeRun(
        request: String,
        provider: String,
        createdAt: Date,
        status: TaskRunStore.Status,
        failure: String? = nil,
        receipts: [DoraXActionReceipt]
    ) -> TaskRunStore.Run {
        TaskRunStore.Run(
            id: UUID(),
            request: request,
            provider: provider,
            createdAt: createdAt,
            updatedAt: createdAt,
            status: status,
            receipts: receipts,
            finalResponse: nil,
            failure: failure,
            resumedFrom: nil,
            objective: request,
            currentNode: nil,
            completedNodes: receipts.filter(\.success).map(\.command),
            budget: TaskRunStore.Budget(maxToolCalls: 5, maxAttempts: 1, maxWallClockSeconds: 120),
            failures: [],
            actionCheckpoints: []
        )
    }
}
