// ProblemReportTests.swift
// Context-DockTests
//
// Acceptance tests for Issue #39 (B6 · Feedback):
// - "Report a problem" with version + optional turn log.
// - "One click, user sees what is sent": `payload.body` shown in "What will be sent" is
//   byte-for-byte identical to the decoded `body` parameter of `payload.issueURL`.
// - Turn log stays opt-in (excluded by default), loads asynchronously from an isolated sink
//   without touching `UserDefaults.standard` (#169), redacts secrets/home paths (#37), and
//   trims oldest lines to stay within GitHub's URL length limit.
// - Settings navigation keeps the 8-group sidebar and makes Feedback / Report a Problem /
//   Send Feedback findable from Global Context and Settings search (`B2`).

import Foundation
import Testing

@testable import Context_Dock

@MainActor
@Suite("Issue #39 — B6 Feedback & Report a Problem")
struct ProblemReportTests {

    private let sampleEnvironment = ProblemReportEnvironment(
        appVersion: "Version 1.1 (Build 540)",
        bundleIdentifier: "com.krishgokul.ContextDock",
        macOSVersion: "Version 26.1 (Build 25B78)",
        architecture: "arm64",
        providerName: "Apple Intelligence",
        providerIsLocal: true
    )

    private struct IsolatedTurnLog {
        let sink: DoraXTurnLog.Sink
        let fileURL: URL
        let suiteName: String

        init(enabled: Bool) throws {
            suiteName = "ProblemReportTests.\(UUID().uuidString)"
            let defaults = try #require(UserDefaults(suiteName: suiteName))
            defaults.set(enabled, forKey: DoraXTurnLog.enabledKey)
            fileURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("problem-report-\(UUID().uuidString).log")
            sink = DoraXTurnLog.Sink(defaults: defaults, fileURL: fileURL)
        }

        func cleanup() {
            try? FileManager.default.removeItem(at: fileURL)
            UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
        }
    }

    private func queryValue(_ name: String, in url: URL) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?
            .first(where: { $0.name == name })?
            .value
    }

    @Test("Settings search finds Feedback for 'feedback', 'send feedback', and 'report a problem' while preserving 8 sidebar groups")
    func settingsSearchFindsFeedback() {
        #expect(SettingsNavigation.destinations.count == 8)
        #expect(SettingsNavigation.group(for: .feedback) == [.general, .about, .updates, .feedback])
        #expect(SettingsSearch.matches("feedback") == [.feedback])
        #expect(SettingsSearch.matches("settings feedback") == [.feedback])
        #expect(SettingsSearch.matches("send feedback") == [.feedback])
        #expect(SettingsSearch.matches("report a problem") == [.feedback])
        #expect(SettingsSearch.matches("report bug") == [.feedback])

        var opened: SettingsPage?
        let rows = SettingsSearch.rows(for: "report a problem") { opened = $0 }
        #expect(rows.count == 1)
        if case .dock(let pill) = rows.first {
            #expect(pill.name == "Feedback")
            pill.execute()
            #expect(opened == .feedback)
        } else {
            Issue.record("Expected Settings dock row for Feedback")
        }
    }

    @Test("One-click default payload includes version and environment, omits turn log, and matches GitHub URL verbatim")
    func defaultPayloadMatchesEncodedURLVerbatim() throws {
        let log = try IsolatedTurnLog(enabled: true)
        defer { log.cleanup() }
        log.sink.record("turn prepared — provider=onDevice")
        log.sink.flush()

        let excerpt = ProblemReportBuilder.loadExcerptSync(from: log.fileURL)
        #expect(excerpt.lines.count == 1)

        // Default: includeTurnLog is false even when a log exists on disk.
        let payload = ProblemReportBuilder.build(
            environment: sampleEnvironment,
            includeTurnLog: false,
            excerpt: excerpt
        )

        #expect(payload.includedTurnLogLineCount == 0)
        #expect(!payload.wasTrimmedToFitURL)
        #expect(payload.title == "Problem report — Version 1.1 (Build 540)")
        #expect(payload.body.contains("Context-Dock Version 1.1 (Build 540)"))
        #expect(payload.body.contains("com.krishgokul.ContextDock"))
        #expect(payload.body.contains("Version 26.1 (Build 25B78) (`arm64`)"))
        #expect(payload.body.contains("Apple Intelligence (Local)"))
        #expect(!payload.body.contains("Turn Log Excerpt"))
        #expect(!payload.body.contains("turn prepared"))

        #expect(payload.issueURL.host == "github.com")
        #expect(payload.issueURL.path == "/krishgokulk/Context-Dock/issues/new")
        #expect(queryValue("labels", in: payload.issueURL) == "bug")
        #expect(queryValue("title", in: payload.issueURL) == payload.title)
        #expect(queryValue("body", in: payload.issueURL) == payload.body)
    }

    @Test("Opting in to turn log attaches sanitized recent lines, redacts Base64/JWT tokens and home paths at boundaries across summary/details/logs, and matches URL body")
    func optInTurnLogSanitizesSecretsAndHomePaths() async throws {
        let log = try IsolatedTurnLog(enabled: true)
        defer { log.cleanup() }

        log.sink.record("turn prepared — provider=anthropic key=sk-ant-api03-abcdefghijklmnopqrstuvwxyz1234")
        log.sink.record("trace reading /opt/customhome/al/Documents/secret-plan.md and /Users/alice/Desktop/note.md with Bearer eyJhbGci+OiJI/UzI1NiIsInR5cCI6IkpXVCJ9==")
        log.sink.record("trace github ghp_1234567890abcdefghijklmnopqrstuvwx gemini AIzaSyA1234567890abcdefghijk_LMNOP auth_token=tok_abc+123/xyz==")
        log.sink.flush()

        // Use a short prefix-overlapping custom homePath (`/opt/customhome/al/`) to prove boundary matching
        // does not corrupt `/opt/customhome/alice/project` into `~ice/project`.
        let excerpt = await ProblemReportBuilder.loadExcerptAsync(
            from: log.fileURL,
            maxLines: 10,
            homePath: "/opt/customhome/al/"
        )
        #expect(excerpt.fileExists)
        #expect(excerpt.lines.count == 3)

        let payload = ProblemReportBuilder.build(
            summary: "Crash opening /opt/customhome/al/work.txt with token sk-proj-1234567890abcdefghijkl",
            details: "Sibling path /opt/customhome/alice/keep.txt and /Users/bob/private.txt tested with token: myBase64+Secret/Value==",
            environment: ProblemReportEnvironment(
                appVersion: "Version 1.1 (Build 540)",
                bundleIdentifier: "com.krishgokul.ContextDock",
                macOSVersion: "Version 26.1",
                architecture: "arm64",
                providerName: "Anthropic",
                providerIsLocal: false
            ),
            includeTurnLog: true,
            excerpt: excerpt,
            homePath: "/opt/customhome/al/"
        )

        #expect(payload.includedTurnLogLineCount == 3)
        #expect(payload.title.contains("~/work.txt"))
        #expect(payload.body.contains("Anthropic (Cloud)"))
        #expect(payload.body.contains("## Turn Log Excerpt"))
        #expect(payload.body.contains("Recent turn log (3 sanitized lines)"))
        #expect(payload.body.contains("~/Documents/secret-plan.md"))
        #expect(payload.body.contains("~/Desktop/note.md"))
        #expect(payload.body.contains("~/private.txt"))
        // Boundary check: `/opt/customhome/alice/keep.txt` must NOT be mangled to `~ice/keep.txt`.
        #expect(payload.body.contains("/opt/customhome/alice/keep.txt"))
        #expect(!payload.body.contains("~ice/keep.txt"))

        for forbidden in [
            "sk-ant-api03",
            "sk-proj-1234567890",
            "eyJhbGci+OiJI/UzI1NiIsInR5cCI6IkpXVCJ9==",
            "UzI1NiIsInR5cCI6IkpXVCJ9==",
            "ghp_1234567890",
            "AIzaSyA1234567890",
            "tok_abc+123/xyz==",
            "123/xyz==",
            "myBase64+Secret/Value==",
            "Secret/Value==",
            "/opt/customhome/al/work.txt",
            "/opt/customhome/al/Documents",
            "/Users/alice",
            "/Users/bob",
        ] {
            #expect(!payload.title.contains(forbidden), "Title leaked \(forbidden)")
            #expect(!payload.body.contains(forbidden), "Body leaked \(forbidden)")
            #expect(!payload.issueURL.absoluteString.contains(forbidden), "URL leaked \(forbidden)")
        }

        // Exact "user sees what is sent" guarantee.
        #expect(queryValue("title", in: payload.issueURL) == payload.title)
        #expect(queryValue("body", in: payload.issueURL) == payload.body)
    }

    @Test("Large turn logs seek from tail, drop partial leading lines, and trim oldest lines to fit GitHub URL limit")
    func largeTurnLogTailSeekAndURLBudgetTrimming() throws {
        let log = try IsolatedTurnLog(enabled: false)
        defer { log.cleanup() }

        // Write ~120 KB of numbered diagnostic lines so tail seeking (> 64 KB) activates.
        let lines = (1...600).map { index in
            "2026-12-13T01:00:00Z turn.trace {\"index\":\(index),\"provider\":\"onDevice\",\"detail\":\"\(String(repeating: "x", count: 160))\"}"
        }
        try (lines.joined(separator: "\n") + "\n").write(to: log.fileURL, atomically: true, encoding: .utf8)

        let excerpt = ProblemReportBuilder.loadExcerptSync(
            from: log.fileURL,
            maxLines: 25,
            maxTailBytes: 8_192
        )
        #expect(excerpt.lines.count == 25)
        #expect(excerpt.lines.last?.contains("\"index\":600") == true)
        #expect(excerpt.lines.first?.hasPrefix("2026-12-13T01:00:00Z") == true)

        // Force a tight URL budget so oldest excerpt lines are trimmed while keeping the newest line (#600).
        let tightBudget = 2_400
        let payload = ProblemReportBuilder.build(
            summary: "Budget check",
            details: "Steps: 1. Run turn 2. Open Feedback",
            environment: sampleEnvironment,
            includeTurnLog: true,
            excerpt: excerpt,
            maxEncodedURLLength: tightBudget
        )

        #expect(payload.wasTrimmedToFitURL)
        #expect(payload.includedTurnLogLineCount > 0)
        #expect(payload.includedTurnLogLineCount < 25)
        #expect(payload.body.contains("\"index\":600"))
        #expect(payload.issueURL.absoluteString.utf8.count <= tightBudget)
        #expect(queryValue("body", in: payload.issueURL) == payload.body)
    }
}
