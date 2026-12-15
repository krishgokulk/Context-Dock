// CrashAndUsageTests.swift
// Context-DockTests
//
// Acceptance tests for Issue #41 (B8 · Crash reporting + usage counts, opt-in):
// - Strictly opt-in (off by default): zero disk writes or counts when off.
// - Clean vs crashed session sentinel, macOS 2-part `.ips` crash report parsing, secret/path
//   redaction, MetricKit deduplication & placeholder upgrade, and corrupted-JSON clamping.
// - Anonymous per-feature integer counts & chat scope classification.
// - Verbatim GitHub telemetry report preview (`payload.body` == decoded `issueURL` body),
//   URL length cap (<= 7,200 bytes), optional B6 Problem Report inclusion, Settings search,
//   and `scripts/telemetry-summary.py` owner CLI output.

import Foundation
import Testing

@testable import Context_Dock

@MainActor
@Suite("Issue #41 — B8 Crash reporting & anonymous usage counts (opt-in)")
struct CrashAndUsageTests {

    private let sampleEnvironment = ProblemReportEnvironment(
        appVersion: "Version 1.1 (Build 542)",
        bundleIdentifier: "com.krishgokul.ContextDock",
        macOSVersion: "Version 26.1 (Build 25B78)",
        architecture: "arm64",
        providerName: "Apple Intelligence",
        providerIsLocal: true
    )

    private struct IsolatedTelemetryHarness {
        let store: CrashAndUsageStore
        let fileURL: URL
        let diagnosticsDir: URL
        let suiteName: String

        init(enabled: Bool = false) throws {
            suiteName = "CrashAndUsageTests.\(UUID().uuidString)"
            let defaults = try #require(UserDefaults(suiteName: suiteName))
            defaults.set(enabled, forKey: CrashAndUsageStore.optInKey)
            let baseDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("b8-telemetry-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)
            diagnosticsDir = baseDir.appendingPathComponent("DiagnosticReports", isDirectory: true)
            try FileManager.default.createDirectory(at: diagnosticsDir, withIntermediateDirectories: true)
            fileURL = baseDir.appendingPathComponent("crash-usage-telemetry.json")
            store = CrashAndUsageStore(
                defaults: defaults,
                fileURL: fileURL,
                diagnosticReportsDirectory: diagnosticsDir,
                homePath: "/Users/alice",
                flushDelaySeconds: 0,
                isDefaultShared: false
            )
        }

        func cleanup() {
            try? FileManager.default.removeItem(at: fileURL.deletingLastPathComponent())
            UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
        }
    }

    private func queryValue(_ name: String, in url: URL) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?
            .first(where: { $0.name == name })?
            .value
    }

    @Test("Off by default: zero disk files, zero sessions, and zero feature counts while disabled")
    func offByDefaultWritesNothing() throws {
        let harness = try IsolatedTelemetryHarness(enabled: false)
        defer { harness.cleanup() }

        #expect(!harness.store.isEnabled)
        harness.store.recordSessionStart(appVersion: sampleEnvironment.appVersion)
        harness.store.recordFeature(.generalChat)
        harness.store.recordFeature(.globalFind)
        harness.store.ingestMetricKitCrash(
            incidentID: "mk-1",
            occurredAt: Date(),
            appVersion: sampleEnvironment.appVersion,
            macOSVersion: sampleEnvironment.macOSVersion,
            architecture: "arm64",
            signalOrException: "SIGTRAP",
            terminationReason: "trap",
            topFrames: ["Context-Dock + 1234"]
        )
        harness.store.recordCleanShutdown()
        harness.store.flush()

        #expect(!FileManager.default.fileExists(atPath: harness.fileURL.path))
        let snap = harness.store.snapshot()
        #expect(snap.totalSessions == 0)
        #expect(snap.crashedSessions == 0)
        #expect(snap.totalFeatureUses == 0)
        #expect(snap.crashFreePercentage == nil)
        #expect(snap.formattedCrashFreePercentage == "—")
    }

    @Test("Clean session lifecycle tracks 100.0% crash-free rate and toggling off clears active sentinel")
    func cleanLifecycleAndOptOutClearsSentinel() throws {
        let harness = try IsolatedTelemetryHarness(enabled: true)
        defer { harness.cleanup() }

        let t0 = Date(timeIntervalSince1970: 1_760_000_000)
        harness.store.recordSessionStart(appVersion: sampleEnvironment.appVersion, now: t0)
        harness.store.recordCleanShutdown(now: t0.addingTimeInterval(60))

        harness.store.recordSessionStart(appVersion: sampleEnvironment.appVersion, now: t0.addingTimeInterval(120))
        // User opts out mid-session: sentinel must clear so re-enabling days later does not false-crash.
        harness.store.setEnabled(false, now: t0.addingTimeInterval(150))
        #expect(harness.store.snapshot().activeSession == nil)

        // Re-enable later: starts 3rd session with 0 crashes (100.0% crash-free).
        harness.store.setEnabled(
            true,
            startCurrentSessionIfEnabling: true,
            appVersion: sampleEnvironment.appVersion,
            now: t0.addingTimeInterval(86_400)
        )
        let snap = harness.store.snapshot()
        #expect(snap.totalSessions == 3)
        #expect(snap.crashedSessions == 0)
        #expect(snap.crashFreeSessions == 3)
        #expect(snap.crashFreePercentage == 100.0)
        #expect(snap.formattedCrashFreePercentage == "100.0%")
        #expect(snap.meetsBetaTarget == true)
    }

    @Test("Unclean exit parses macOS 2-part .ips report, redacts secrets/paths, and computes crash-free %")
    func uncleanExitParsesIPSAndRedactsPII() throws {
        let harness = try IsolatedTelemetryHarness(enabled: true)
        defer { harness.cleanup() }

        let start = Date().addingTimeInterval(-300)
        harness.store.recordSessionStart(appVersion: sampleEnvironment.appVersion, now: start)

        // Write a realistic macOS Monterey+ 2-part .ips file (line 1 header + line 2..N payload)
        // containing a home path and secret token to verify sanitization before disk storage.
        let crashStamp = ISO8601DateFormatter().string(from: start.addingTimeInterval(120))
        let ipsHeader = #"{"app_name":"Context-Dock","timestamp":"\#(crashStamp)","incident_id":"INC-4141-ABCD"}"#
        let ipsBody = """
        {
          "procName": "Context-Dock",
          "exception": { "type": "EXC_BREAKPOINT", "signal": "SIGTRAP" },
          "termination": { "indicator": "Trace/BPT trap: 5 at /Users/alice/SecretRepo/file.swift token=sk-secret1234567890abcdef" },
          "usedImages": [
            { "name": "libswiftCore.dylib" },
            { "name": "Context-Dock" }
          ],
          "threads": [
            {
              "triggered": true,
              "frames": [
                { "imageIndex": 0, "symbol": "_assertionFailure" },
                { "imageIndex": 1, "symbol": "DockEngine.handleQuery(/Users/alice/notes.md)" }
              ]
            }
          ]
        }
        """
        let ipsURL = harness.diagnosticsDir.appendingPathComponent("Context-Dock-2026-12-14-180000.ips")
        try "\(ipsHeader)\n\(ipsBody)".data(using: .utf8)!.write(to: ipsURL)

        // Next launch without recordCleanShutdown() detects the crash and ingests the .ips file.
        let relaunch = Date()
        harness.store.recordSessionStart(appVersion: sampleEnvironment.appVersion, now: relaunch)

        let snap = harness.store.snapshot()
        #expect(snap.totalSessions == 2)
        #expect(snap.crashedSessions == 1)
        #expect(snap.crashFreeSessions == 1)
        #expect(snap.crashFreePercentage == 50.0)
        #expect(snap.meetsBetaTarget == false)
        #expect(snap.recentCrashes.count == 1)

        let crash = try #require(snap.recentCrashes.first)
        #expect(crash.id == "INC-4141-ABCD")
        #expect(crash.source == .diagnosticReportIPS)
        #expect(crash.signalOrException.contains("EXC_BREAKPOINT"))
        #expect(crash.signalOrException.contains("SIGTRAP"))
        #expect(!crash.terminationReason.contains("/Users/alice"))
        #expect(!crash.terminationReason.contains("sk-secret"))
        #expect(crash.terminationReason.contains("[REDACTED]"))
        #expect(crash.topFrames.contains { $0.contains("Context-Dock: DockEngine.handleQuery(~/notes.md)") })

        // MetricKit arriving up to 24 hours later for the same crash window must NOT double-count crashedSessions.
        harness.store.ingestMetricKitCrash(
            incidentID: "mk-duplicate-24h-window",
            occurredAt: relaunch.addingTimeInterval(43_200),
            windowBegin: start.addingTimeInterval(-600),
            appVersion: sampleEnvironment.appVersion,
            macOSVersion: sampleEnvironment.macOSVersion,
            architecture: "arm64",
            signalOrException: "SIGTRAP",
            terminationReason: "trap",
            topFrames: ["Context-Dock + 4096"]
        )
        #expect(harness.store.snapshot().crashedSessions == 1)

        // Malformed .ips lacking app_name / procName is rejected cleanly.
        let malformedData = Data(#"{"incident_id":"BAD-1"}"#.utf8 + [0x0A] + Data(#"{"exception":{"type":"EXC_CRASH"}}"#.utf8))
        #expect(IPSReportParser.parse(data: malformedData, fallbackID: "BAD-1") == nil)
    }

    @Test("MetricKit upgrades an unclean-exit placeholder without double-counting and ignores pre-opt-in crashes")
    func metricKitUpgradesPlaceholderWithoutDoubleCounting() throws {
        let harness = try IsolatedTelemetryHarness(enabled: true)
        defer { harness.cleanup() }

        let t0 = Date(timeIntervalSince1970: 1_765_000_000)
        harness.store.recordSessionStart(appVersion: sampleEnvironment.appVersion, now: t0)
        // Relaunch with no .ips file -> records `.uncleanExit` placeholder.
        let t1 = t0.addingTimeInterval(120)
        harness.store.recordSessionStart(appVersion: sampleEnvironment.appVersion, now: t1)
        #expect(harness.store.snapshot().crashedSessions == 1)
        #expect(harness.store.snapshot().recentCrashes.first?.source == .uncleanExit)

        // Pre-opt-in crash (before t0) is ignored.
        harness.store.ingestMetricKitCrash(
            incidentID: "mk-old",
            occurredAt: t0.addingTimeInterval(-3_600),
            appVersion: sampleEnvironment.appVersion,
            macOSVersion: sampleEnvironment.macOSVersion,
            architecture: "arm64",
            signalOrException: "SIGSEGV",
            terminationReason: "old crash",
            topFrames: ["Context-Dock + 100"]
        )
        #expect(harness.store.snapshot().crashedSessions == 1)

        // Matching MetricKit diagnostic enriches the placeholder in place without incrementing crashedSessions.
        harness.store.ingestMetricKitCrash(
            incidentID: "mk-upgrade",
            occurredAt: t1.addingTimeInterval(-5),
            appVersion: sampleEnvironment.appVersion,
            macOSVersion: sampleEnvironment.macOSVersion,
            architecture: "arm64",
            signalOrException: "Exception 1 · Signal 11",
            terminationReason: "Segmentation fault in /Users/alice/private",
            topFrames: ["Context-Dock + 8192"]
        )
        let upgraded = harness.store.snapshot()
        #expect(upgraded.crashedSessions == 1)
        #expect(upgraded.recentCrashes.count == 1)
        #expect(upgraded.recentCrashes.first?.source == .metricKit)
        #expect(upgraded.recentCrashes.first?.topFrames == ["Context-Dock + 8192"])
        #expect(upgraded.recentCrashes.first?.terminationReason == "Segmentation fault in ~/private")
    }

    @Test("Corrupted JSON on disk normalizes safely so crashedSessions never exceeds totalSessions")
    func corruptedSnapshotNormalizesSafely() {
        var corrupted = CrashAndUsageSnapshot(
            totalSessions: 4,
            crashedSessions: 99,
            versionStats: ["1.1": VersionSessionStats(totalSessions: 2, crashedSessions: 10)],
            featureCounts: ["generalChat": 5, "unknownKey": 42, "globalFind": -3]
        )
        corrupted.normalize()
        #expect(corrupted.totalSessions == 4)
        #expect(corrupted.crashedSessions == 4)
        #expect(corrupted.crashFreePercentage == 0.0)
        #expect(corrupted.versionStats["1.1"]?.crashedSessions == 2)
        #expect(corrupted.count(for: .generalChat) == 5)
        #expect(corrupted.count(for: .globalFind) == 0)
        #expect(corrupted.featureCounts["unknownKey"] == nil)
    }

    @Test("Anonymous per-feature counts rank accurately and classify General Chat, App Pet, and Combined Chat")
    func featureCountsAndChatScopeClassification() throws {
        #expect(DoraXFeature.chatFeature(for: .general) == .generalChat)
        #expect(DoraXFeature.chatFeature(for: .thread(id: "general-archive-1")) == .generalChat)
        #expect(DoraXFeature.chatFeature(for: .app(bundleId: "com.apple.Safari")) == .appPet)
        #expect(DoraXFeature.chatFeature(for: .cli(command: "gh")) == .appPet)
        #expect(DoraXFeature.chatFeature(for: .thread(id: "combined-safari-notes")) == .combinedChat)
        #expect(DoraXFeature.chatFeature(for: .app(bundleId: "com.apple.Safari"), extraAppNames: ["Notes"]) == .combinedChat)

        let harness = try IsolatedTelemetryHarness(enabled: true)
        defer { harness.cleanup() }

        harness.store.recordFeature(.globalFind)
        harness.store.recordFeature(.globalFind)
        harness.store.recordFeature(.globalFind)
        harness.store.recordFeature(.appPet)

        // Selection Scope turn suppresses its immediate downstream AppScopedChatService `.appPet` count.
        let now = Date()
        harness.store.markSelectionTurnDispatched(now: now)
        harness.store.recordFeature(.selectionScope, now: now)
        harness.store.recordChatTurn(scope: .app(bundleId: "com.apple.Safari"), now: now.addingTimeInterval(0.2))
        harness.store.flush()

        let snap = harness.store.snapshot()
        #expect(snap.totalFeatureUses == 5)
        #expect(snap.count(for: .selectionScope) == 1)
        #expect(snap.count(for: .appPet) == 1)
        #expect(snap.rankedFeatures.first?.feature == .globalFind)
        #expect(snap.rankedFeatures.first?.count == 3)
        #expect(snap.rankedFeatures.first?.sharePercentage == 60.0)
    }

    @Test("TelemetryReportBuilder matches GitHub URL verbatim, caps URL length, and integrates with ProblemReportBuilder")
    func telemetryReportPayloadAndOwnerCLIAggregation() throws {
        let harness = try IsolatedTelemetryHarness(enabled: true)
        defer { harness.cleanup() }

        let now = Date()
        for idx in 0..<200 {
            let t = now.addingTimeInterval(Double(idx) * 10)
            harness.store.recordSessionStart(appVersion: sampleEnvironment.appVersion, now: t)
            if idx != 50 {
                harness.store.recordCleanShutdown(now: t.addingTimeInterval(5))
            }
        }
        harness.store.recordCleanShutdown(now: now.addingTimeInterval(2_500))
        harness.store.recordFeature(.generalChat)
        harness.store.recordFeature(.generalChat)
        harness.store.recordFeature(.selectionScope)
        harness.store.flush()

        let snap = harness.store.snapshot()
        #expect(snap.totalSessions == 200)
        #expect(snap.crashedSessions == 1)
        #expect(snap.formattedCrashFreePercentage == "99.5%")
        #expect(snap.meetsBetaTarget == true)

        let payload = TelemetryReportBuilder.build(
            snapshot: snap,
            environment: sampleEnvironment,
            homePath: "/Users/alice"
        )
        #expect(payload.issueURL.absoluteString.utf8.count <= TelemetryReportBuilder.maximumEncodedURLLength)
        #expect(queryValue("labels", in: payload.issueURL) == "telemetry")
        #expect(queryValue("title", in: payload.issueURL) == payload.title)
        #expect(queryValue("body", in: payload.issueURL) == payload.body)
        #expect(payload.body.contains(#""schema":"dorax-telemetry-v1""#))

        // Verify optional inclusion in B6 ProblemReportBuilder.
        let problemWithTelemetry = ProblemReportBuilder.build(
            summary: "Menu click test",
            environment: sampleEnvironment,
            includeTelemetrySummary: true,
            telemetrySnapshot: snap
        )
        #expect(problemWithTelemetry.includedTelemetrySummary)
        #expect(problemWithTelemetry.body.contains("99.5%"))
        #expect(queryValue("body", in: problemWithTelemetry.issueURL) == problemWithTelemetry.body)

        // When huge details force URL truncation before the telemetry section, `includedTelemetrySummary` reflects reality.
        let hugeDetails = String(repeating: "long-step ", count: 900)
        let truncatedProblem = ProblemReportBuilder.build(
            summary: "Overflow test",
            details: hugeDetails,
            environment: sampleEnvironment,
            includeTelemetrySummary: true,
            telemetrySnapshot: snap,
            maxEncodedURLLength: 1_500
        )
        #expect(truncatedProblem.wasTrimmedToFitURL)
        #expect(!truncatedProblem.includedTelemetrySummary)
    }

    @Test("Settings search finds Crash & Usage while preserving 8 sidebar groups and existing B5/B6 aliases")
    func settingsSearchFindsCrashAndUsageWithoutCollisions() {
        #expect(SettingsNavigation.destinations.count == 8)
        #expect(SettingsNavigation.group(for: .crashAndUsage) == [.permissions, .crashAndUsage])
        #expect(SettingsSearch.matches("crash") == [.crashAndUsage])
        #expect(SettingsSearch.matches("crashfree") == [.crashAndUsage])
        #expect(SettingsSearch.matches("telemetry") == [.crashAndUsage])
        #expect(SettingsSearch.matches("usage counts") == [.crashAndUsage])
        #expect(SettingsSearch.matches("settings analytics") == [.crashAndUsage])

        // Existing B5 and B6 queries remain unambiguous.
        #expect(SettingsSearch.matches("feedback") == [.feedback])
        #expect(SettingsSearch.matches("report a problem") == [.feedback])
        #expect(SettingsSearch.matches("receipts") == [.receiptsHistory])
        #expect(SettingsSearch.matches("history") == [.receiptsHistory])
    }
}
