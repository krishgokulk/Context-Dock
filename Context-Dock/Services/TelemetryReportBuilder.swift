// TelemetryReportBuilder.swift
// Context-Dock
//
// B8 (#41): Pure report & prefilled GitHub issue URL builder for opt-in crash reporting and
// anonymous per-feature usage counts. What `TelemetryReportPayload.body` returns is rendered
// verbatim in "What will be sent" and encoded byte-for-byte into `issueURL` — zero hidden
// fields and zero silent background network calls.

import Foundation

nonisolated struct TelemetryReportPayload: Equatable, Sendable {
    let title: String
    let body: String
    let issueURL: URL
    let includedCrashCount: Int
    let wasTrimmedToFitURL: Bool

    var clipboardMarkdown: String {
        "# \(title)\n\n\(body)"
    }
}

nonisolated struct TelemetryWireSummaryV1: Codable, Equatable, Sendable {
    struct FeatureEntry: Codable, Equatable, Sendable {
        let id: String
        let count: Int
    }

    struct CrashEntry: Codable, Equatable, Sendable {
        let appVersion: String
        let signalOrException: String
        let terminationReason: String
        let topFrame: String?
    }

    var schema: String = "dorax-telemetry-v1"
    let appVersion: String
    let macOSVersion: String
    let architecture: String
    let totalSessions: Int
    let crashedSessions: Int
    let crashFreePercentage: Double?
    let totalFeatureUses: Int
    let features: [FeatureEntry]
    let recentCrashes: [CrashEntry]
}

nonisolated enum TelemetryReportBuilder {
    static let newIssueEndpoint = ProblemReportBuilder.newIssueEndpoint
    static let maximumEncodedURLLength = ProblemReportBuilder.maximumEncodedURLLength

    private static let fallbackEndpointURL = URL(
        string: "https://github.com/krishgokulk/Context-Dock/issues"
    )

    static func wireSummary(
        snapshot: CrashAndUsageSnapshot,
        environment: ProblemReportEnvironment,
        maxCrashes: Int = 5,
        homePath: String = NSHomeDirectory()
    ) -> TelemetryWireSummaryV1 {
        let features = DoraXFeature.allCases.compactMap { feature -> TelemetryWireSummaryV1.FeatureEntry? in
            let count = snapshot.count(for: feature)
            guard count > 0 else { return nil }
            return TelemetryWireSummaryV1.FeatureEntry(id: feature.rawValue, count: count)
        }
        let crashes = snapshot.recentCrashes.prefix(max(0, maxCrashes)).map { record in
            TelemetryWireSummaryV1.CrashEntry(
                appVersion: ProblemReportBuilder.sanitizeLine(record.appVersion, homePath: homePath),
                signalOrException: ProblemReportBuilder.sanitizeLine(record.signalOrException, homePath: homePath),
                terminationReason: ProblemReportBuilder.sanitizeLine(record.terminationReason, homePath: homePath),
                topFrame: record.topFrames.first.map {
                    ProblemReportBuilder.sanitizeLine($0, homePath: homePath)
                }
            )
        }
        return TelemetryWireSummaryV1(
            appVersion: ProblemReportBuilder.sanitizeLine(environment.appVersion, homePath: homePath),
            macOSVersion: ProblemReportBuilder.sanitizeLine(environment.macOSVersion, homePath: homePath),
            architecture: ProblemReportBuilder.sanitizeLine(environment.architecture, homePath: homePath),
            totalSessions: snapshot.totalSessions,
            crashedSessions: snapshot.crashedSessions,
            crashFreePercentage: snapshot.crashFreePercentage.map { (round($0 * 10) / 10) },
            totalFeatureUses: snapshot.totalFeatureUses,
            features: features,
            recentCrashes: crashes
        )
    }

    /// Compact Markdown section suitable for optional inclusion inside B6 `ProblemReportBuilder`.
    static func problemReportSection(
        snapshot: CrashAndUsageSnapshot,
        homePath: String = NSHomeDirectory(),
        maxCrashes: Int = 2
    ) -> String {
        var lines: [String] = []
        lines.append("## Crash & Anonymous Usage Summary (Opt-in)")
        if snapshot.totalSessions > 0 {
            lines.append(
                "- Crash-free sessions: **\(snapshot.formattedCrashFreePercentage)** "
                    + "(\(snapshot.crashFreeSessions) of \(snapshot.totalSessions) sessions, "
                    + "\(snapshot.crashedSessions) crashed)"
            )
        } else {
            lines.append("- Crash-free sessions: No sessions recorded yet")
        }

        let usedFeatures = snapshot.rankedFeatures.filter { $0.count > 0 }
        if usedFeatures.isEmpty {
            lines.append("- Feature usage: 0 actions recorded")
        } else {
            let summaryList = usedFeatures
                .map { "\($0.feature.title): \($0.count) (\(String(format: "%.0f%%", $0.sharePercentage)))" }
                .joined(separator: ", ")
            lines.append("- Feature usage (\(snapshot.totalFeatureUses) total): \(summaryList)")
        }

        let crashes = Array(snapshot.recentCrashes.prefix(max(0, maxCrashes)))
        if !crashes.isEmpty {
            lines.append("- Recent crash diagnostics (\(crashes.count) of \(snapshot.recentCrashes.count)):")
            for crash in crashes {
                let signal = ProblemReportBuilder.sanitizeLine(crash.signalOrException, homePath: homePath)
                let reason = ProblemReportBuilder.sanitizeLine(crash.terminationReason, homePath: homePath)
                let version = ProblemReportBuilder.sanitizeLine(crash.appVersion, homePath: homePath)
                if let top = crash.topFrames.first {
                    let topClean = ProblemReportBuilder.sanitizeLine(top, homePath: homePath)
                    lines.append("  - `\(version)` · \(signal) — \(reason) (`\(topClean)`)")
                } else {
                    lines.append("  - `\(version)` · \(signal) — \(reason)")
                }
            }
        }
        return lines.joined(separator: "\n")
    }

    static func build(
        snapshot: CrashAndUsageSnapshot,
        environment: ProblemReportEnvironment,
        homePath: String = NSHomeDirectory(),
        maxEncodedURLLength: Int = maximumEncodedURLLength
    ) -> TelemetryReportPayload {
        let cleanVersion = ProblemReportBuilder.sanitizeLine(environment.appVersion, homePath: homePath)
        let title = "Telemetry & crash health — \(cleanVersion) (\(snapshot.formattedCrashFreePercentage) crash-free)"
        let budget = max(1_400, maxEncodedURLLength)

        var maxCrashes = min(snapshot.recentCrashes.count, 5)
        var maxFramesPerCrash = 4
        var trimmed = snapshot.recentCrashes.count > maxCrashes

        while true {
            let candidateBody = composeBody(
                snapshot: snapshot,
                environment: environment,
                maxCrashes: maxCrashes,
                maxFramesPerCrash: maxFramesPerCrash,
                wasTrimmed: trimmed,
                homePath: homePath
            )
            let url = makeIssueURL(title: title, body: candidateBody)
            if url.absoluteString.utf8.count <= budget {
                return TelemetryReportPayload(
                    title: title,
                    body: candidateBody,
                    issueURL: url,
                    includedCrashCount: maxCrashes,
                    wasTrimmedToFitURL: trimmed
                )
            }
            trimmed = true
            if maxFramesPerCrash > 1 {
                maxFramesPerCrash -= 1
            } else if maxCrashes > 0 {
                maxCrashes -= 1
            } else {
                let fallbackBody = composeCompactFallbackBody(
                    snapshot: snapshot,
                    environment: environment,
                    homePath: homePath
                )
                let fallbackURL = makeIssueURL(title: title, body: fallbackBody)
                return TelemetryReportPayload(
                    title: title,
                    body: fallbackBody,
                    issueURL: fallbackURL,
                    includedCrashCount: 0,
                    wasTrimmedToFitURL: true
                )
            }
        }
    }

    // MARK: - Formatting

    private static func composeBody(
        snapshot: CrashAndUsageSnapshot,
        environment: ProblemReportEnvironment,
        maxCrashes: Int,
        maxFramesPerCrash: Int,
        wasTrimmed: Bool,
        homePath: String
    ) -> String {
        let currentVersionStats = snapshot.versionStats[environment.appVersion]
        let currentVersionLine: String
        if let currentVersionStats, let pct = currentVersionStats.crashFreePercentage {
            currentVersionLine = String(
                format: "%.1f%% (%d of %d sessions)",
                pct,
                currentVersionStats.crashFreeSessions,
                currentVersionStats.totalSessions
            )
        } else {
            currentVersionLine = "No sessions recorded on this build"
        }

        let targetBadge: String
        if let meets = snapshot.meetsBetaTarget {
            targetBadge = meets ? "Meets ≥ 99.5% beta target" : "Below 99.5% beta target"
        } else {
            targetBadge = "Awaiting session data"
        }

        var sections: [String] = []
        sections.append(
            """
            ## Session Health (Opt-in)
            - Crash-free rate: **\(snapshot.formattedCrashFreePercentage)** (\(snapshot.crashFreeSessions) of \(snapshot.totalSessions) sessions · \(targetBadge))
            - Unclean exits / crashes: \(snapshot.crashedSessions)
            - Current build (`\(ProblemReportBuilder.sanitizeLine(environment.appVersion, homePath: homePath))`): \(currentVersionLine)
            - macOS: \(ProblemReportBuilder.sanitizeLine(environment.macOSVersion, homePath: homePath)) (`\(environment.architecture)`)
            """
        )

        var usageLines = [
            "## Anonymous Per-Feature Usage",
            "| Feature | Count | Share |",
            "|---|---:|---:|",
        ]
        for row in snapshot.rankedFeatures {
            let shareText = snapshot.totalFeatureUses > 0
                ? String(format: "%.1f%%", row.sharePercentage)
                : "0.0%"
            usageLines.append("| \(row.feature.title) | \(row.count) | \(shareText) |")
        }
        sections.append(usageLines.joined(separator: "\n"))

        if snapshot.recentCrashes.isEmpty {
            sections.append("## Crash Diagnostics\nNo crashes recorded while opt-in reporting was enabled.")
        } else {
            var crashLines: [String] = []
            let headerNote = wasTrimmed
                ? "Showing \(maxCrashes) of \(snapshot.recentCrashes.count) recent sanitized crash records (trimmed to fit GitHub URL limit):"
                : "Recent sanitized crash records (\(maxCrashes)):"
            crashLines.append("## Crash Diagnostics\n\(headerNote)")
            let formatter = ISO8601DateFormatter()
            for record in snapshot.recentCrashes.prefix(maxCrashes) {
                let signal = ProblemReportBuilder.sanitizeLine(record.signalOrException, homePath: homePath)
                let reason = ProblemReportBuilder.sanitizeLine(record.terminationReason, homePath: homePath)
                let version = ProblemReportBuilder.sanitizeLine(record.appVersion, homePath: homePath)
                crashLines.append("- **\(formatter.string(from: record.occurredAt))** · `\(version)` · \(signal) — \(reason)")
                for frame in record.topFrames.prefix(maxFramesPerCrash) {
                    crashLines.append("  - `\(ProblemReportBuilder.sanitizeLine(frame, homePath: homePath))`")
                }
            }
            sections.append(crashLines.joined(separator: "\n"))
        }

        let summary = wireSummary(
            snapshot: snapshot,
            environment: environment,
            maxCrashes: maxCrashes,
            homePath: homePath
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        if let jsonData = try? encoder.encode(summary),
           let jsonText = String(data: jsonData, encoding: .utf8)
        {
            sections.append("## Machine-Readable Digest\n```json\n\(jsonText)\n```")
        }

        return sections.joined(separator: "\n\n")
    }

    private static func composeCompactFallbackBody(
        snapshot: CrashAndUsageSnapshot,
        environment: ProblemReportEnvironment,
        homePath: String
    ) -> String {
        let summary = wireSummary(
            snapshot: snapshot,
            environment: environment,
            maxCrashes: 0,
            homePath: homePath
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let jsonText = (try? encoder.encode(summary)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        return """
        ## Session Health (Opt-in)
        - Crash-free rate: **\(snapshot.formattedCrashFreePercentage)** (\(snapshot.crashFreeSessions) of \(snapshot.totalSessions) sessions)
        - Total feature uses: \(snapshot.totalFeatureUses)

        ## Machine-Readable Digest
        ```json
        \(jsonText)
        ```
        """
    }

    static func makeIssueURL(title: String, body: String) -> URL {
        guard var components = URLComponents(string: newIssueEndpoint) else {
            return fallbackEndpointURL ?? URL(fileURLWithPath: "/")
        }
        components.queryItems = [
            URLQueryItem(name: "labels", value: "telemetry"),
            URLQueryItem(name: "title", value: title),
            URLQueryItem(name: "body", value: body),
        ]
        return components.url ?? fallbackEndpointURL ?? URL(fileURLWithPath: "/")
    }
}
