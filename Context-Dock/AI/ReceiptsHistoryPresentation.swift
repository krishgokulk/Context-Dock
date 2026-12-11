// ReceiptsHistoryPresentation.swift
// Context-Dock
//
// B5 (#38): Pure presentation, grouping, filtering, privacy redaction (#37), and
// VoiceOver accessibility helpers for `TaskRunStore.Run` and `DoraXActionReceipt`.
// Reuses the canonical durable store and receipt model — no second receipt type or
// shadow execution history store.

import Foundation

enum ReceiptsHistoryFilterScope: String, CaseIterable, Identifiable, Sendable {
    case all
    case today
    case withReceipts
    case failed

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "All"
        case .today: return "Today"
        case .withReceipts: return "Actions"
        case .failed: return "Failed"
        }
    }
}

enum ReceiptsHistoryReceiptBadge: Equatable, Sendable {
    /// `isVerification == true && success == true` — honest green check from read-back.
    case verified
    /// `isVerification == true && success == false` — read-back disproved or could not confirm.
    case verificationFailed
    /// `isVerification == false && success == true` — executor succeeded (not a read-back).
    case actionSucceeded
    /// `isVerification == false && success == false` — executor reported failure.
    case actionFailed

    var label: String {
        switch self {
        case .verified: return "Verified"
        case .verificationFailed: return "Verification failed"
        case .actionSucceeded: return "Succeeded"
        case .actionFailed: return "Failed"
        }
    }

    var systemImage: String {
        switch self {
        case .verified: return "checkmark.seal.fill"
        case .verificationFailed: return "xmark.seal.fill"
        case .actionSucceeded: return "checkmark.circle"
        case .actionFailed: return "xmark.circle.fill"
        }
    }
}

enum ReceiptsHistoryRunVerification: Equatable, Sendable {
    case verified
    case verificationFailed
    case noIndependentReadBack
    case noActions

    var label: String {
        switch self {
        case .verified: return "Verified"
        case .verificationFailed: return "Verification failed"
        case .noIndependentReadBack: return "No independent read-back"
        case .noActions: return "No actions executed"
        }
    }

    var systemImage: String {
        switch self {
        case .verified: return "checkmark.seal.fill"
        case .verificationFailed: return "xmark.seal.fill"
        case .noIndependentReadBack: return "questionmark.circle"
        case .noActions: return "text.bubble"
        }
    }
}

struct ReceiptsHistoryTodaySummary: Equatable, Sendable {
    let runCount: Int
    let actionReceiptCount: Int
    let verifiedCount: Int
    let failedCount: Int
}

struct ReceiptsHistorySnapshot: Sendable {
    let todaySummary: ReceiptsHistoryTodaySummary
    let todayRuns: [TaskRunStore.Run]
    let earlierRuns: [TaskRunStore.Run]
    let totalVisibleCount: Int

    var isEmpty: Bool {
        todayRuns.isEmpty && earlierRuns.isEmpty
    }
}

enum ReceiptsHistoryPresentation {

    // MARK: - Snapshot, Grouping & Filtering

    @MainActor
    static func buildSnapshot(
        from rawRuns: [TaskRunStore.Run],
        filter: ReceiptsHistoryFilterScope = .all,
        query: String = "",
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> ReceiptsHistorySnapshot {
        let sorted = rawRuns
            .filter { !shouldHideInternalNoise($0) }
            .sorted {
                if $0.createdAt != $1.createdAt { return $0.createdAt > $1.createdAt }
                return $0.id.uuidString > $1.id.uuidString
            }

        let allToday = sorted.filter { calendar.isDate($0.createdAt, inSameDayAs: now) }
        let summary = summarizeToday(runs: allToday)

        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matching = sorted.filter { run in
            matchesScope(run, filter: filter, now: now, calendar: calendar)
                && matchesQuery(run, trimmedQuery: trimmedQuery)
        }

        var todayRuns: [TaskRunStore.Run] = []
        var earlierRuns: [TaskRunStore.Run] = []
        for run in matching {
            if calendar.isDate(run.createdAt, inSameDayAs: now) {
                todayRuns.append(run)
            } else {
                earlierRuns.append(run)
            }
        }

        return ReceiptsHistorySnapshot(
            todaySummary: summary,
            todayRuns: todayRuns,
            earlierRuns: earlierRuns,
            totalVisibleCount: sorted.count
        )
    }

    static func summarizeToday(runs: [TaskRunStore.Run]) -> ReceiptsHistoryTodaySummary {
        var actionCount = 0
        var verifiedCount = 0
        var failedCount = 0

        for run in runs {
            let actions = run.receipts.filter { !$0.isVerification }
            let verifications = run.receipts.filter(\.isVerification)
            actionCount += actions.count
            verifiedCount += verifications.filter(\.success).count
            if runHasFailure(run) {
                failedCount += 1
            }
        }

        return ReceiptsHistoryTodaySummary(
            runCount: runs.count,
            actionReceiptCount: actionCount,
            verifiedCount: verifiedCount,
            failedCount: failedCount
        )
    }

    static func runHasFailure(_ run: TaskRunStore.Run) -> Bool {
        if run.status == .failed || run.status == .interrupted { return true }
        if !(run.failure?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) { return true }
        if !run.failures.isEmpty { return true }
        return run.receipts.contains { !$0.success }
    }

    private static func matchesScope(
        _ run: TaskRunStore.Run,
        filter: ReceiptsHistoryFilterScope,
        now: Date,
        calendar: Calendar
    ) -> Bool {
        switch filter {
        case .all:
            return true
        case .today:
            return calendar.isDate(run.createdAt, inSameDayAs: now)
        case .withReceipts:
            return !run.receipts.isEmpty
        case .failed:
            return runHasFailure(run)
        }
    }

    @MainActor
    private static func matchesQuery(_ run: TaskRunStore.Run, trimmedQuery: String) -> Bool {
        guard !trimmedQuery.isEmpty else { return true }
        if displayTitle(for: run).localizedCaseInsensitiveContains(trimmedQuery) { return true }
        if statusLabel(for: run).localizedCaseInsensitiveContains(trimmedQuery) { return true }
        let providerInfo = providerSummary(for: run.provider)
        if providerInfo.displayName.localizedCaseInsensitiveContains(trimmedQuery) { return true }
        if (providerInfo.isLocal ? "local" : "cloud").localizedCaseInsensitiveContains(trimmedQuery) {
            return true
        }
        if let failure = run.failure, scrubSecrets(failure).localizedCaseInsensitiveContains(trimmedQuery) {
            return true
        }
        return run.receipts.contains { receipt in
            if scrubSecrets(receipt.command).localizedCaseInsensitiveContains(trimmedQuery) {
                return true
            }
            if badge(for: receipt).label.localizedCaseInsensitiveContains(trimmedQuery) {
                return true
            }
            // Respect #37: do not match against unrevealed private-read payloads.
            guard !isPrivateReadReceipt(receipt) || isWithheldFromCloud(receipt) else {
                return false
            }
            return scrubSecrets(receipt.observation).localizedCaseInsensitiveContains(trimmedQuery)
        }
    }

    // MARK: - Badges & Status Formatting

    static func badge(for receipt: DoraXActionReceipt) -> ReceiptsHistoryReceiptBadge {
        if receipt.isVerification {
            return receipt.success ? .verified : .verificationFailed
        }
        return receipt.success ? .actionSucceeded : .actionFailed
    }

    static func runVerification(for run: TaskRunStore.Run) -> ReceiptsHistoryRunVerification {
        guard !run.receipts.isEmpty else { return .noActions }
        let verifications = run.receipts.filter(\.isVerification)
        if verifications.contains(where: { !$0.success }) {
            return .verificationFailed
        }
        if verifications.contains(where: \.success) {
            return .verified
        }
        return .noIndependentReadBack
    }

    static func statusLabel(for run: TaskRunStore.Run) -> String {
        switch run.status {
        case .completed:
            return run.receipts.contains(where: { !$0.success }) ? "Completed with warnings" : "Completed"
        case .failed:
            return "Failed"
        case .interrupted:
            return "Interrupted"
        case .running:
            return "Running"
        }
    }

    static func statusIcon(for run: TaskRunStore.Run) -> String {
        switch run.status {
        case .completed:
            return run.receipts.contains(where: { !$0.success })
                ? "exclamationmark.triangle.fill"
                : "checkmark.circle.fill"
        case .failed:
            return "xmark.octagon.fill"
        case .interrupted:
            return "pause.circle.fill"
        case .running:
            return "clock.arrow.trianglehead.2.counterclockwise.rotate.90"
        }
    }

    // MARK: - Titles, Timestamps & Internal Prompts

    static func isInternalFollowUpPrompt(_ request: String) -> Bool {
        let trimmed = request.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("SYSTEM NOTE")
            || trimmed.hasPrefix("Resume this interrupted task:")
            || trimmed.hasPrefix("You told the user: \"")
            || trimmed.hasPrefix("Ran `")
            || trimmed.hasPrefix("Command output:\n")
            || trimmed.hasPrefix("Command output of `")
    }

    /// Hides zero-receipt internal phrasing/retry passes so legacy turns don't triple-list,
    /// while keeping any internal pass that recorded actual receipts or failed.
    static func shouldHideInternalNoise(_ run: TaskRunStore.Run) -> Bool {
        isInternalFollowUpPrompt(run.request)
            && run.receipts.isEmpty
            && run.status == .completed
            && (run.failure?.isEmpty ?? true)
            && run.failures.isEmpty
    }

    static func displayTitle(for run: TaskRunStore.Run) -> String {
        let trimmed = run.request.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("Ran `"),
           let endTick = trimmed.dropFirst(5).firstIndex(of: "`")
        {
            let action = String(trimmed.dropFirst(5)[..<endTick])
            return scrubSecrets(oneLine(action, limit: 120))
        }
        if trimmed.hasPrefix("Resume this interrupted task:") {
            let rest = trimmed
                .dropFirst("Resume this interrupted task:".count)
                .split(separator: "\n", maxSplits: 1)
                .first
                .map(String.init) ?? "Resumed task"
            return "Resumed: \(scrubSecrets(oneLine(rest, limit: 110)))"
        }
        if trimmed.hasPrefix("You told the user: \"") {
            return "Evidence verification retry"
        }
        if trimmed.hasPrefix("SYSTEM NOTE") {
            return "System verification pass"
        }
        let firstLine = trimmed
            .split(whereSeparator: \.isNewline)
            .first
            .map(String.init) ?? trimmed
        let cleaned = scrubSecrets(oneLine(firstLine, limit: 120))
        return cleaned.isEmpty ? (run.receipts.first.map { scrubSecrets($0.command) } ?? "DoraX task") : cleaned
    }

    static func formatTimestamp(
        _ date: Date,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> String {
        if calendar.isDate(date, inSameDayAs: now) {
            return date.formatted(date: .omitted, time: .standard)
        }
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        if sameYear {
            return date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
        }
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    // MARK: - #37 Privacy Boundaries (Locality, Private Reads & Secret Redaction)

    @MainActor
    static func providerSummary(for rawProvider: String) -> (displayName: String, isLocal: Bool) {
        switch rawProvider {
        case "deterministic":
            return ("Direct Action", true)
        case "mcpServer":
            return ("Local MCP Server", true)
        default:
            if let provider = AIProvider(rawValue: rawProvider) {
                return (provider.displayName, AISafetyPolicy.shared.isLocal(provider))
            }
            return (rawProvider.isEmpty ? "DoraX" : rawProvider, false)
        }
    }

    static func isWithheldFromCloud(_ receipt: DoraXActionReceipt) -> Bool {
        receipt.output.trimmingCharacters(in: .whitespacesAndNewlines)
            == PrivateContextPolicy.withheldToolResult
    }

    /// True when the receipt's output comes from a `#37` private local data source (Mail,
    /// Messages, Notes, Calendar, Contacts, Reminders, Browser pages/history, Clipboard, or
    /// live selection/app-state reads), so its raw payload is hidden on screen by default
    /// until explicitly revealed on this Mac.
    static func isPrivateReadReceipt(_ receipt: DoraXActionReceipt) -> Bool {
        if isWithheldFromCloud(receipt) { return false }
        let cmd = receipt.command.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = cmd.lowercased()

        let directPrefixes = [
            "read_selection", "read_page", "local browser data", "read_local_data(",
            "read_app_state(", "dorax_selection", "dorax_browser_tabs", "dorax_frontmost_app",
            "get_today_events", "calendar.list",
        ]
        if directPrefixes.contains(where: { lower.hasPrefix($0) }) {
            return true
        }

        if let capabilityID = extractedCapabilityID(from: cmd) {
            if PrivateContextPolicy.isPrivateRead(
                toolName: "run_capability",
                arguments: ["capability_id": capabilityID]
            ) {
                return true
            }
        }
        return false
    }

    static func visibleObservation(
        for receipt: DoraXActionReceipt,
        isRevealed: Bool
    ) -> String {
        if isWithheldFromCloud(receipt) {
            return PrivateContextPolicy.withheldToolResult
        }
        if isPrivateReadReceipt(receipt) && !isRevealed {
            return "Private local data — hidden by default. Select Show Output to inspect on this Mac."
        }
        return scrubSecrets(receipt.observation)
    }

    private static let secretPatterns: [NSRegularExpression] = [
        try? NSRegularExpression(pattern: #"sk-[A-Za-z0-9_-]{16,}"#),
        try? NSRegularExpression(pattern: #"gh[pousr]_[A-Za-z0-9]{20,}"#),
        try? NSRegularExpression(pattern: #"AIza[A-Za-z0-9_-]{20,}"#),
        try? NSRegularExpression(pattern: #"(?i)Bearer\s+[A-Za-z0-9._\-]{12,}"#),
    ].compactMap { $0 }

    static func scrubSecrets(_ text: String) -> String {
        guard !text.isEmpty else { return text }
        var current = text
        for regex in secretPatterns {
            let range = NSRange(current.startIndex..<current.endIndex, in: current)
            current = regex.stringByReplacingMatches(
                in: current, options: [], range: range, withTemplate: "[REDACTED]")
        }
        return current
    }

    private static func extractedCapabilityID(from command: String) -> String? {
        for wrapper in ["run_capability(", "dorax_run_capability(", "adapter_action("] {
            if command.hasPrefix(wrapper), command.hasSuffix(")") {
                let inner = command.dropFirst(wrapper.count).dropLast()
                let id = inner.split(separator: ",").first.map {
                    $0.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if let id, !id.isEmpty { return id }
            }
        }
        // Bare capability ID such as `mail.unread` or `notes.search`.
        if !command.contains("("), command.contains(".") {
            return command
        }
        return nil
    }

    private static func oneLine(_ text: String, limit: Int) -> String {
        let collapsed = text
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        guard collapsed.count > limit else { return collapsed }
        return String(collapsed.prefix(limit - 1)) + "…"
    }
}

enum ReceiptsHistoryAccessibility {
    static func runHeaderLabel(
        title: String,
        status: String,
        verification: String,
        receiptCount: Int,
        timestamp: String,
        providerName: String,
        isLocal: Bool
    ) -> String {
        let locality = isLocal ? "Local" : "Cloud"
        let receiptPart = "\(receiptCount) receipt\(receiptCount == 1 ? "" : "s")"
        return "\(title), \(status), \(verification), \(receiptPart), \(providerName) (\(locality)), \(timestamp)"
    }

    static func runHeaderValue(isExpanded: Bool) -> String {
        isExpanded ? "Expanded" : "Collapsed"
    }

    static func runHeaderHint(isExpanded: Bool) -> String {
        isExpanded ? "Collapse run receipts and details" : "Expand run receipts and details"
    }

    static func receiptSummaryLabel(
        command: String,
        badgeLabel: String,
        timestamp: String,
        isWithheld: Bool
    ) -> String {
        let withheldPart = isWithheld ? ", Withheld from cloud" : ""
        return "\(command), \(badgeLabel)\(withheldPart), \(timestamp)"
    }
}
