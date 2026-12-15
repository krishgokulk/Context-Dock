// ProblemReportBuilder.swift
// Context-Dock
//
// B6 (#39): Pure model, turn-log tail loader, secret/path sanitizer, and GitHub issue URL
// builder for "Report a problem". What `ProblemReportPayload.body` returns is shown verbatim
// in "What will be sent" and encoded verbatim into `issueURL` — zero hidden fields and zero
// background network calls.

import Foundation

nonisolated struct ProblemReportEnvironment: Equatable, Sendable {
    let appVersion: String
    let bundleIdentifier: String
    let macOSVersion: String
    let architecture: String
    let providerName: String
    let providerIsLocal: Bool

    var localityLabel: String {
        providerIsLocal ? "Local" : "Cloud"
    }

    static var currentArchitecture: String {
        #if arch(arm64)
        return "arm64"
        #elseif arch(x86_64)
        return "x86_64"
        #else
        return "unknown"
        #endif
    }

    @MainActor
    static func current(settings: AppSettings = .shared) -> ProblemReportEnvironment {
        let provider = settings.selectedAIProvider
        return ProblemReportEnvironment(
            appVersion: AppVersionInfo.full,
            bundleIdentifier: Bundle.main.bundleIdentifier ?? "com.krishgokul.ContextDock",
            macOSVersion: ProcessInfo.processInfo.operatingSystemVersionString,
            architecture: currentArchitecture,
            providerName: provider.displayName,
            providerIsLocal: AISafetyPolicy.shared.isLocal(provider)
        )
    }
}

nonisolated struct TurnLogExcerpt: Equatable, Sendable {
    let lines: [String]
    let totalRecentLineCount: Int
    let fileExists: Bool

    static let empty = TurnLogExcerpt(lines: [], totalRecentLineCount: 0, fileExists: false)

    var isEmpty: Bool { lines.isEmpty }
}

nonisolated struct ProblemReportPayload: Equatable, Sendable {
    let title: String
    let body: String
    let issueURL: URL
    let includedTurnLogLineCount: Int
    let wasTrimmedToFitURL: Bool
    var includedTelemetrySummary: Bool = false

    /// Full text placed on the clipboard when the user selects "Copy Report".
    var clipboardMarkdown: String {
        "# \(title)\n\n\(body)"
    }
}

nonisolated enum ProblemReportBuilder {
    static let newIssueEndpoint = "https://github.com/krishgokulk/Context-Dock/issues/new"
    /// Stay safely below GitHub's ~8,192-byte HTTP request-line limit so one-click open never 414s.
    static let maximumEncodedURLLength = 7_200
    static let defaultMaxExcerptLines = 25
    static let defaultMaxTailBytes = 65_536

    private static let fallbackEndpointURL = URL(
        string: "https://github.com/krishgokulk/Context-Dock/issues"
    )

    private static let secretPatterns: [NSRegularExpression] = [
        try? NSRegularExpression(pattern: #"sk-[A-Za-z0-9_-]{16,}"#),
        try? NSRegularExpression(pattern: #"gh[pousr]_[A-Za-z0-9]{20,}"#),
        try? NSRegularExpression(pattern: #"github_pat_[A-Za-z0-9_]{20,}"#),
        try? NSRegularExpression(pattern: #"AIza[A-Za-z0-9_-]{20,}"#),
        try? NSRegularExpression(pattern: #"xox[baprs]-[A-Za-z0-9-]{10,}"#),
        try? NSRegularExpression(pattern: #"(?i)Bearer\s+[A-Za-z0-9._+\-/=]{12,}"#),
        try? NSRegularExpression(
            pattern: #"(?i)(?:api[_-]?key|access[_-]?token|auth[_-]?token|token|secret|password)\s*[:=]\s*["']?[A-Za-z0-9._+\-/=]{8,}["']?"#
        ),
    ].compactMap { $0 }

    private static let genericUserHomePattern: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"/(?:Users|home)/[A-Za-z0-9._-]+(?=$|/|\s|["'`),;:])"#
    )

    // MARK: - Turn Log Tail Loading

    @concurrent
    static func loadExcerptAsync(
        from fileURL: URL?,
        maxLines: Int = defaultMaxExcerptLines,
        maxTailBytes: Int = defaultMaxTailBytes,
        homePath: String = NSHomeDirectory()
    ) async -> TurnLogExcerpt {
        loadExcerptCore(
            from: fileURL,
            maxLines: maxLines,
            maxTailBytes: maxTailBytes,
            homePath: homePath,
            respectTaskCancellation: true
        )
    }

    static func loadExcerptSync(
        from fileURL: URL?,
        maxLines: Int = defaultMaxExcerptLines,
        maxTailBytes: Int = defaultMaxTailBytes,
        homePath: String = NSHomeDirectory()
    ) -> TurnLogExcerpt {
        loadExcerptCore(
            from: fileURL,
            maxLines: maxLines,
            maxTailBytes: maxTailBytes,
            homePath: homePath,
            respectTaskCancellation: false
        )
    }

    private static func loadExcerptCore(
        from fileURL: URL?,
        maxLines: Int,
        maxTailBytes: Int,
        homePath: String,
        respectTaskCancellation: Bool
    ) -> TurnLogExcerpt {
        if respectTaskCancellation && Task.isCancelled { return .empty }
        guard let fileURL,
              FileManager.default.fileExists(atPath: fileURL.path),
              let handle = try? FileHandle(forReadingFrom: fileURL)
        else {
            return .empty
        }
        defer { try? handle.close() }

        let totalBytes = (try? handle.seekToEnd()) ?? 0
        guard totalBytes > 0 else {
            return TurnLogExcerpt(lines: [], totalRecentLineCount: 0, fileExists: true)
        }

        let boundedTail = UInt64(max(1_024, maxTailBytes))
        let startOffset = totalBytes > boundedTail ? (totalBytes - boundedTail) : 0
        try? handle.seek(toOffset: startOffset)
        let rawData = (try? handle.readToEnd()) ?? Data()
        if respectTaskCancellation && Task.isCancelled { return .empty }

        let decoded = String(decoding: rawData, as: UTF8.self)

        var segments = decoded
            .replacing("\r\n", with: "\n")
            .replacing("\r", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map(String.init)

        // When seeking mid-file, drop the first fragment unless the seek landed right after a newline.
        if startOffset > 0, !decoded.hasPrefix("\n"), segments.count > 1 {
            segments.removeFirst()
        }

        if respectTaskCancellation && Task.isCancelled { return .empty }

        let cappedLimit = max(1, maxLines)
        let selected = Array(segments.suffix(cappedLimit))
            .map { sanitizeLine($0, homePath: homePath) }

        return TurnLogExcerpt(
            lines: selected,
            totalRecentLineCount: segments.count,
            fileExists: true
        )
    }

    // MARK: - Sanitization

    static func scrubSecrets(_ text: String) -> String {
        guard !text.isEmpty else { return text }
        var current = text
        for regex in secretPatterns {
            let range = NSRange(current.startIndex..<current.endIndex, in: current)
            current = regex.stringByReplacingMatches(
                in: current,
                options: [],
                range: range,
                withTemplate: "[REDACTED]"
            )
        }
        return current
    }

    static func redactHomePaths(_ text: String, homePath: String = NSHomeDirectory()) -> String {
        guard !text.isEmpty else { return text }
        var cleaned = text
        var normalizedHome = homePath.trimmingCharacters(in: .whitespacesAndNewlines)
        while normalizedHome.count > 1 && normalizedHome.hasSuffix("/") {
            normalizedHome.removeLast()
        }
        if normalizedHome.count > 1,
           let homeRegex = try? NSRegularExpression(
               pattern: NSRegularExpression.escapedPattern(for: normalizedHome) + #"(?=$|/|\s|["'`),;:])"#
           )
        {
            let range = NSRange(cleaned.startIndex..<cleaned.endIndex, in: cleaned)
            cleaned = homeRegex.stringByReplacingMatches(
                in: cleaned,
                options: [],
                range: range,
                withTemplate: "~"
            )
        }
        if let regex = genericUserHomePattern {
            let range = NSRange(cleaned.startIndex..<cleaned.endIndex, in: cleaned)
            cleaned = regex.stringByReplacingMatches(
                in: cleaned,
                options: [],
                range: range,
                withTemplate: "~"
            )
        }
        return cleaned
    }

    static func redactSecretsAndPaths(_ text: String, homePath: String = NSHomeDirectory()) -> String {
        redactHomePaths(scrubSecrets(text), homePath: homePath)
    }

    static func sanitizeLine(_ line: String, homePath: String = NSHomeDirectory()) -> String {
        var cleaned = redactSecretsAndPaths(line, homePath: homePath)
        // Keep single huge JSON trace lines bounded so one outlier cannot consume the whole URL budget.
        if cleaned.count > 1_200 {
            cleaned = String(cleaned.prefix(1_197)) + "..."
        }
        return cleaned
    }

    // MARK: - Payload & Prefilled GitHub Issue URL

    static func build(
        summary: String = "",
        details: String = "",
        environment: ProblemReportEnvironment,
        includeTurnLog: Bool = false,
        excerpt: TurnLogExcerpt = .empty,
        includeTelemetrySummary: Bool = false,
        telemetrySnapshot: CrashAndUsageSnapshot? = nil,
        homePath: String = NSHomeDirectory(),
        maxEncodedURLLength: Int = maximumEncodedURLLength
    ) -> ProblemReportPayload {
        let cleanedSummary = redactSecretsAndPaths(
            summary
                .replacing("\n", with: " ")
                .replacing("\r", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines),
            homePath: homePath
        )
        let title = cleanedSummary.isEmpty
            ? "Problem report — \(environment.appVersion)"
            : String(cleanedSummary.prefix(140))

        let cleanedDetails = redactSecretsAndPaths(
            details.trimmingCharacters(in: .whitespacesAndNewlines),
            homePath: homePath
        )

        let problemSection: String
        if !cleanedSummary.isEmpty && !cleanedDetails.isEmpty {
            problemSection = "\(cleanedSummary)\n\n\(cleanedDetails)"
        } else if !cleanedDetails.isEmpty {
            problemSection = cleanedDetails
        } else if !cleanedSummary.isEmpty {
            problemSection = cleanedSummary
        } else {
            problemSection = "_Describe what went wrong and what you expected._"
        }

        let hasTelemetrySection = includeTelemetrySummary && (telemetrySnapshot?.hasAnyRecordedData == true)
        var baseSections = """
        ## Problem
        \(problemSection)

        ## Environment
        - App: Context-Dock \(environment.appVersion) (`\(environment.bundleIdentifier)`)
        - macOS: \(environment.macOSVersion) (`\(environment.architecture)`)
        - Provider: \(environment.providerName) (\(environment.localityLabel))
        """
        if hasTelemetrySection, let telemetrySnapshot {
            baseSections += "\n\n" + TelemetryReportBuilder.problemReportSection(
                snapshot: telemetrySnapshot,
                homePath: homePath
            )
        }

        let budget = max(1_200, maxEncodedURLLength)

        guard includeTurnLog, !excerpt.lines.isEmpty else {
            let fittedBase = fitPlainBody(
                baseSections,
                title: title,
                maxEncodedURLLength: budget
            )
            return ProblemReportPayload(
                title: title,
                body: fittedBase.body,
                issueURL: fittedBase.url,
                includedTurnLogLineCount: 0,
                wasTrimmedToFitURL: fittedBase.trimmed,
                includedTelemetrySummary: hasTelemetrySection
                    && fittedBase.body.contains("## Crash & Anonymous Usage Summary")
            )
        }

        var candidateLines = excerpt.lines
        var trimmedForURL = excerpt.totalRecentLineCount > candidateLines.count

        while !candidateLines.isEmpty {
            let candidateBody = composeBodyWithTurnLog(
                baseSections: baseSections,
                lines: candidateLines,
                totalAvailable: max(excerpt.totalRecentLineCount, excerpt.lines.count),
                trimmed: trimmedForURL
            )
            let url = makeIssueURL(title: title, body: candidateBody)
            if url.absoluteString.utf8.count <= budget {
                return ProblemReportPayload(
                    title: title,
                    body: candidateBody,
                    issueURL: url,
                    includedTurnLogLineCount: candidateLines.count,
                    wasTrimmedToFitURL: trimmedForURL,
                    includedTelemetrySummary: hasTelemetrySection
                )
            }
            // Drop oldest line first so the latest diagnostic lines around the failure remain.
            trimmedForURL = true
            if candidateLines.count > 1 {
                candidateLines.removeFirst()
            } else {
                // Even a single line exceeded the remaining URL budget: shorten that line.
                let shortened = String(candidateLines[0].prefix(240)) + "..."
                if shortened == candidateLines[0] {
                    candidateLines.removeAll()
                } else {
                    candidateLines[0] = shortened
                }
            }
        }

        let fallback = fitPlainBody(
            baseSections + "\n\n## Turn Log Excerpt\n_Turn log omitted to stay within browser URL limits. Use Reveal in Finder to attach turns.log manually._",
            title: title,
            maxEncodedURLLength: budget
        )
        return ProblemReportPayload(
            title: title,
            body: fallback.body,
            issueURL: fallback.url,
            includedTurnLogLineCount: 0,
            wasTrimmedToFitURL: true,
            includedTelemetrySummary: hasTelemetrySection
                && fallback.body.contains("## Crash & Anonymous Usage Summary")
        )
    }

    private static func composeBodyWithTurnLog(
        baseSections: String,
        lines: [String],
        totalAvailable: Int,
        trimmed: Bool
    ) -> String {
        let countLabel = lines.count == 1 ? "1 sanitized line" : "\(lines.count) sanitized lines"
        let trimNote = trimmed
            ? "\n_(Showing latest \(lines.count) of \(totalAvailable) recent lines to fit GitHub URL limit.)_"
            : ""
        let joined = lines.joined(separator: "\n")
        return """
        \(baseSections)

        ## Turn Log Excerpt
        <details>
        <summary>Recent turn log (\(countLabel))</summary>

        ```text
        \(joined)
        ```
        </details>\(trimNote)
        """
    }

    private static func fitPlainBody(
        _ rawBody: String,
        title: String,
        maxEncodedURLLength: Int
    ) -> (body: String, url: URL, trimmed: Bool) {
        let initialURL = makeIssueURL(title: title, body: rawBody)
        if initialURL.absoluteString.utf8.count <= maxEncodedURLLength {
            return (rawBody, initialURL, false)
        }

        let suffix = "\n\n_(Report text trimmed to fit browser URL limit.)_"
        var low = 64
        var high = rawBody.count
        var bestBody = String(rawBody.prefix(low)) + suffix
        var bestURL = makeIssueURL(title: title, body: bestBody)

        while low <= high {
            let limit = (low + high) / 2
            let candidate = String(rawBody.prefix(limit)) + suffix
            let url = makeIssueURL(title: title, body: candidate)
            if url.absoluteString.utf8.count <= maxEncodedURLLength {
                bestBody = candidate
                bestURL = url
                low = limit + 1
            } else {
                high = limit - 1
            }
        }
        return (bestBody, bestURL, true)
    }

    static func makeIssueURL(title: String, body: String) -> URL {
        guard var components = URLComponents(string: newIssueEndpoint) else {
            return fallbackEndpointURL ?? URL(filePath: "/")
        }
        components.queryItems = [
            URLQueryItem(name: "labels", value: "bug"),
            URLQueryItem(name: "title", value: title),
            URLQueryItem(name: "body", value: body),
        ]
        return components.url ?? fallbackEndpointURL ?? URL(filePath: "/")
    }
}
