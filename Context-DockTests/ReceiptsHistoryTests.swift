// ReceiptsHistoryTests.swift
// Context-DockTests
//
// Acceptance tests for Issue #38 (B5 · Receipts & history):
// - Loading, async incremental disk reload, standalone deterministic recording, post-loop
//   receipt merging, and MCP tool receipt capture in `TaskRunStore` using `DoraXActionReceipt`.
// - Grouping ("today" vs "earlier"), summary counts, and scope/text filtering.
// - Honest verification badges (`Verified` vs `Succeeded` vs `Verification failed`).
// - #37 privacy boundaries (provider locality, comprehensive private-read concealment across
//   capabilities/MCP/`dorax_read_data`/`look`/`ax_snapshot`/`route(..., bundleId)`,
//   prefixed withheld-from-cloud detection, secret token redaction, and VoiceOver labels).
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

    @Test("TaskRunStore persists tracked, standalone, merged post-loop, and async incremental disk runs")
    func taskRunStorePersistsMergesAndReloadsAsync() async throws {
        let (dir, store) = makeIsolatedStore()
        defer { try? FileManager.default.removeItem(at: dir) }

        var trackedRunID: UUID?
        try await TaskRunStore.$testStoreOverride.withValue(store) {
            let (_, ids) = try await TaskRunStore.observeTrackedRuns {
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
                    // Standalone call inside an active run merges without duplicating.
                    store.recordStandaloneRun(
                        request: "Nested helper",
                        provider: "deterministic",
                        receipts: [
                            DoraXActionReceipt(
                                command: "route(menuCommand, View ▸ Refresh)",
                                output: "Done",
                                success: true
                            ),
                            // Duplicate content with a newer Date is deduplicated cleanly.
                            DoraXActionReceipt(
                                command: "run_capability(reminders.create)",
                                output: "Created reminder 'Submit invoice'",
                                success: true
                            ),
                        ]
                    )
                }
            }
            trackedRunID = ids.first

            // Post-loop recovery merges new receipts even when the run already has >=1 receipt.
            if let primaryID = trackedRunID {
                store.mergeReceipts([
                    DoraXActionReceipt(
                        command: "run_capability(reminders.create)",
                        output: "Created reminder 'Submit invoice'",
                        success: true
                    ),
                    DoraXActionReceipt(
                        command: "run_command(echo post-loop-recovery)",
                        output: "post-loop-recovery",
                        success: true
                    ),
                ], onto: primaryID)
            }

            // Cold-menu launch + follow-up action combine onto `existingRunID`.
            let launchRun = store.recordStandaloneRun(
                request: "Open Calculator scientific",
                provider: "deterministic",
                receipts: [
                    DoraXActionReceipt(
                        command: "adapter_action(appLaunch:com.apple.calculator)",
                        output: "Opened Calculator",
                        success: true
                    )
                ]
            )
            store.recordStandaloneRun(
                request: "Open Calculator scientific",
                provider: "deterministic",
                receipts: [
                    DoraXActionReceipt(
                        command: "adapter_action(View ▸ Scientific)",
                        output: "Clicked Scientific",
                        success: true
                    )
                ],
                existingRunID: launchRun?.id
            )
        }

        let reopened = TaskRunStore(directory: dir)
        let loaded = await reopened.allRunsAsync(reloadingFromDisk: false)
        #expect(loaded.count == 2)

        let tracked = try #require(loaded.first { $0.request == "Create reminder to submit invoice" })
        #expect(tracked.status == .completed)
        #expect(tracked.receipts.count == 4)
        #expect(tracked.receipts.contains { $0.command == "run_command(echo post-loop-recovery)" })

        let combined = try #require(loaded.first { $0.request == "Open Calculator scientific" })
        #expect(combined.receipts.count == 2)

        // External file written after launch (and rapid in-place rewrite changing size) is picked up by allRunsAsync.
        let externalID = UUID()
        let now = Date.now
        var externalRun = TaskRunStore.Run(
            id: externalID,
            request: "External disk run",
            provider: "deterministic",
            createdAt: now,
            updatedAt: now,
            status: .completed,
            receipts: [],
            finalResponse: nil,
            failure: nil,
            resumedFrom: nil,
            objective: "External disk run",
            currentNode: nil,
            completedNodes: [],
            budget: TaskRunStore.Budget(maxToolCalls: 1, maxAttempts: 1, maxWallClockSeconds: 120),
            failures: [],
            actionCheckpoints: []
        )
        let targetFile = dir.appendingPathComponent("\(externalID.uuidString).json")
        try JSONEncoder.taskRun.encode(externalRun).write(to: targetFile, options: .atomic)
        _ = await reopened.allRunsAsync(reloadingFromDisk: true)

        // Rapid rewrite in the same timestamp tick with added receipt & failure changes file size.
        externalRun.status = .failed
        externalRun.failure = "AppleEvents denied"
        externalRun.receipts = [
            DoraXActionReceipt(
                command: "pack(SystemUtilities/toggle-dark-mode)",
                output: "AppleEvents denied",
                success: false,
                recordedAt: now
            )
        ]
        try JSONEncoder.taskRun.encode(externalRun).write(to: targetFile, options: .atomic)

        let refreshed = await reopened.allRunsAsync(reloadingFromDisk: true)
        #expect(refreshed.count == 3)
        let reloadedExternal = try #require(refreshed.first { $0.id == externalID })
        #expect(reloadedExternal.status == .failed)
        #expect(reloadedExternal.receipts.count == 1)
    }

    @Test("DoraXMCPServer records receipts on tracked turns, falls back for untracked tokens, and marks failures accurately")
    func mcpServerRecordsTrackedUntrackedAndFailedCalls() async throws {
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

            // Untracked AgentTurnToken (created outside TaskRunStore.track) falls back to standalone run instead of dropping.
            let orphanTurn = AgentTurnToken()
            let failedOut = await DoraXMCPServer.shared.callTool(
                named: "dorax_read_data",
                arguments: [:],
                attended: false,
                turn: orphanTurn
            )
            #expect(failedOut.contains("Data source / capability_id is required"))
        }

        let runs = store.allRuns()
        #expect(runs.count == 2)
        let tracked = try #require(runs.first { $0.request == "List capabilities via MCP" })
        #expect(tracked.receipts.count == 1)
        #expect(tracked.receipts.first?.command == "dorax_list_capabilities")
        #expect(tracked.receipts.first?.success == true)

        let fallback = try #require(runs.first { $0.provider == "mcpServer" })
        #expect(fallback.status == .failed)
        #expect(fallback.receipts.first?.success == false)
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
            request: "Command output:\n\nerror\n\nAnswer the original question from this output: Run missing CLI",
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

        #expect(ReceiptsHistoryPresentation.displayTitle(for: failedToday) == "Run missing CLI")

        let runs = [chatOnlyYesterday, internalNoiseToday, failedToday, verifiedToday]

        let allSnapshot = ReceiptsHistoryPresentation.buildSnapshot(
            from: runs, filter: .all, query: "", now: now, calendar: calendar
        )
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

    @Test("Respects #37 privacy boundaries across capabilities, MCP tools, AX snapshots, routes, withheld notices, and VoiceOver")
    func respectsPrivacyBoundariesAndRedactsSecrets() {
        #expect(ReceiptsHistoryPresentation.providerSummary(for: "deterministic").isLocal)
        #expect(ReceiptsHistoryPresentation.providerSummary(for: AIProvider.onDevice.rawValue).isLocal)
        #expect(ReceiptsHistoryPresentation.providerSummary(for: AIProvider.ollama.rawValue).isLocal)
        #expect(!ReceiptsHistoryPresentation.providerSummary(for: AIProvider.anthropic.rawValue).isLocal)
        #expect(!ReceiptsHistoryPresentation.providerSummary(for: AIProvider.chatGPTSubscription.rawValue).isLocal)

        // All #37 private-read commands must be concealed by default:
        let privateCommands = [
            "run_capability(mail.unread)",
            "run_capability(mail.unread) — out of scope",
            "dorax_read_data(messages.recent)",
            "read_data(notes.search)",
            "clipboard.read(latest)",
            "look(elements)",
            "dorax_look(screen)",
            "ax_snapshot(Safari)",
            "run_mcp_tool(list_messages)",
            "search_threads via gmail-mcp",
            "read_tool_result(res-1, offset: 0)",
            "dorax_find_files",
            "read_file(/Users/test/notes.md)",
            "route(adapterAction, Unread Mail, com.apple.mail)",
            "search_mail",
        ]
        for cmd in privateCommands {
            let receipt = DoraXActionReceipt(
                command: cmd,
                output: "Subject: Confidential board packet from CEO",
                success: true
            )
            #expect(ReceiptsHistoryPresentation.isPrivateReadReceipt(receipt), "Expected private read for \(cmd)")
            let concealed = ReceiptsHistoryPresentation.visibleObservation(for: receipt, isRevealed: false)
            #expect(!concealed.contains("Confidential board packet"), "Expected concealed payload for \(cmd)")
            let revealed = ReceiptsHistoryPresentation.visibleObservation(for: receipt, isRevealed: true)
            #expect(revealed.contains("Confidential board packet"))
        }

        // Static menu-structure look is non-private per PrivateContextPolicy.
        let menuLook = DoraXActionReceipt(command: "dorax_look(menus)", output: "File ▸ New", success: true)
        #expect(!ReceiptsHistoryPresentation.isPrivateReadReceipt(menuLook))

        // Unrevealed private-read payloads do not leak through substring search matching.
        let privateMailReceipt = DoraXActionReceipt(
            command: "dorax_read_data(mail.unread)",
            output: "Subject: Confidential board packet from CEO",
            success: true
        )
        let privateRun = makeRun(
            request: "Check unread mail",
            provider: AIProvider.onDevice.rawValue,
            createdAt: Date.now,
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

        // Both direct and MCP-prefixed withheld strings are recognized as Withheld from cloud.
        let directWithheld = DoraXActionReceipt(
            command: "read_selection",
            output: PrivateContextPolicy.withheldToolResult,
            success: false
        )
        let mcpPrefixedWithheld = DoraXMCPServer.mcpActionReceipt(
            name: "dorax_run_capability",
            arguments: ["capability_id": "mail.unread"],
            output: "Did not run — \(PrivateContextPolicy.withheldToolResult)"
        )
        #expect(ReceiptsHistoryPresentation.isWithheldFromCloud(directWithheld))
        #expect(ReceiptsHistoryPresentation.isWithheldFromCloud(mcpPrefixedWithheld))
        #expect(!mcpPrefixedWithheld.success)

        // VoiceOver summary announces "Private local read" and "Withheld from cloud" distinctly.
        let privateVoiceOver = ReceiptsHistoryAccessibility.receiptSummaryLabel(
            command: "dorax_read_data(mail.unread)",
            badgeLabel: "Succeeded",
            timestamp: "14:00:00",
            isWithheld: false,
            isPrivate: true
        )
        #expect(privateVoiceOver.contains("Private local read"))

        let withheldVoiceOver = ReceiptsHistoryAccessibility.receiptSummaryLabel(
            command: "dorax_run_capability(mail.unread)",
            badgeLabel: "Failed",
            timestamp: "14:00:00",
            isWithheld: true,
            isPrivate: false
        )
        #expect(withheldVoiceOver.contains("Withheld from cloud"))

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
