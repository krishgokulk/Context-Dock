// CrashAndUsageStore.swift
// Context-Dock
//
// B8 (#41): Opt-in crash reporting and anonymous per-feature usage counts.
// Off by default: zero disk writes, zero diagnostic scans, and zero network calls while off.
// When opted in, tracks clean vs crashed sessions (via active-session sentinel, macOS .ips
// DiagnosticReports, and MetricKit MXCrashDiagnostic) and integer counts per DoraX surface —
// never prompts, queries, file paths, URLs, app names, or persistent user/device IDs.

import Foundation
import MetricKit

nonisolated enum DoraXFeature: String, CaseIterable, Codable, Sendable, Identifiable {
    case globalFind
    case generalChat
    case appPet
    case combinedChat
    case selectionScope
    case clipboardHistory
    case shortcutsAndPacks
    case mcpTools
    case mediaDock
    case receiptsHistory
    case problemReport

    var id: String { rawValue }

    var title: String {
        switch self {
        case .globalFind: return "Find (Global Context)"
        case .generalChat: return "General Chat"
        case .appPet: return "App Pet"
        case .combinedChat: return "Combined Chat"
        case .selectionScope: return "Act on this (Selection Scope)"
        case .clipboardHistory: return "Clipboard History"
        case .shortcutsAndPacks: return "Shortcuts & App Packs"
        case .mcpTools: return "MCP Tools"
        case .mediaDock: return "Media Dock"
        case .receiptsHistory: return "Receipts & History"
        case .problemReport: return "Feedback & Problem Report"
        }
    }

    var icon: String {
        switch self {
        case .globalFind: return "magnifyingglass"
        case .generalChat: return "bubble.left.and.bubble.right.fill"
        case .appPet: return "app.badge.checkmark.fill"
        case .combinedChat: return "square.stack.3d.up.fill"
        case .selectionScope: return "selection.pin.in.out"
        case .clipboardHistory: return "doc.on.clipboard.fill"
        case .shortcutsAndPacks: return "shippingbox.fill"
        case .mcpTools: return "server.rack"
        case .mediaDock: return "play.circle.fill"
        case .receiptsHistory: return "checklist.checked"
        case .problemReport: return "exclamationmark.bubble.fill"
        }
    }

    static func chatFeature(for scope: GeneralChatScope, extraAppNames: [String] = []) -> DoraXFeature {
        if scope.isWorkspace || !extraAppNames.isEmpty {
            return .combinedChat
        }
        if scope.petID != nil || scope.folderURL != nil {
            return .appPet
        }
        return .generalChat
    }
}

nonisolated struct VersionSessionStats: Codable, Equatable, Sendable {
    var totalSessions: Int
    var crashedSessions: Int

    init(totalSessions: Int = 0, crashedSessions: Int = 0) {
        let clampedTotal = max(0, totalSessions)
        self.totalSessions = clampedTotal
        self.crashedSessions = max(0, min(crashedSessions, clampedTotal))
    }

    var crashFreeSessions: Int {
        max(0, totalSessions - crashedSessions)
    }

    var crashFreePercentage: Double? {
        guard totalSessions > 0 else { return nil }
        let raw = (Double(crashFreeSessions) / Double(totalSessions)) * 100.0
        return max(0.0, min(100.0, raw))
    }
}

nonisolated struct ActiveSessionSentinel: Codable, Equatable, Sendable {
    let sessionID: String
    let appVersion: String
    let macOSVersion: String
    let architecture: String
    let startedAt: Date
}

nonisolated struct CrashDiagnosticRecord: Codable, Equatable, Sendable, Identifiable {
    enum Source: String, Codable, Sendable {
        case diagnosticReportIPS
        case metricKit
        case uncleanExit
    }

    let id: String
    var occurredAt: Date
    var appVersion: String
    var macOSVersion: String
    var architecture: String
    var signalOrException: String
    var terminationReason: String
    var topFrames: [String]
    var source: Source
}

nonisolated struct RankedFeatureUsage: Equatable, Sendable, Identifiable {
    let feature: DoraXFeature
    let count: Int
    let sharePercentage: Double

    var id: String { feature.id }
}

nonisolated struct CrashAndUsageSnapshot: Codable, Equatable, Sendable {
    static let betaCrashFreeTargetPercentage: Double = 99.5

    var schemaVersion: Int = 1
    var recordingEnabledSince: Date?
    var lastUpdatedAt: Date?
    var totalSessions: Int = 0
    var crashedSessions: Int = 0
    var versionStats: [String: VersionSessionStats] = [:]
    var activeSession: ActiveSessionSentinel?
    var featureCounts: [String: Int] = [:]
    var recentCrashes: [CrashDiagnosticRecord] = []
    var processedIncidentIDs: [String] = []

    mutating func normalize() {
        totalSessions = max(0, totalSessions)
        crashedSessions = max(0, min(crashedSessions, totalSessions))
        var cleanedVersions: [String: VersionSessionStats] = [:]
        for (version, stats) in versionStats {
            cleanedVersions[version] = VersionSessionStats(
                totalSessions: stats.totalSessions,
                crashedSessions: stats.crashedSessions
            )
        }
        versionStats = cleanedVersions
        var cleanedFeatures: [String: Int] = [:]
        for feature in DoraXFeature.allCases {
            if let value = featureCounts[feature.rawValue], value > 0 {
                cleanedFeatures[feature.rawValue] = value
            }
        }
        featureCounts = cleanedFeatures
        if recentCrashes.count > 20 {
            recentCrashes = Array(recentCrashes.sorted { $0.occurredAt > $1.occurredAt }.prefix(20))
        } else {
            recentCrashes.sort { $0.occurredAt > $1.occurredAt }
        }
        if processedIncidentIDs.count > 100 {
            processedIncidentIDs = Array(processedIncidentIDs.suffix(100))
        }
    }

    var crashFreeSessions: Int {
        max(0, totalSessions - crashedSessions)
    }

    var crashFreePercentage: Double? {
        guard totalSessions > 0 else { return nil }
        let raw = (Double(crashFreeSessions) / Double(totalSessions)) * 100.0
        return max(0.0, min(100.0, raw))
    }

    var formattedCrashFreePercentage: String {
        guard let pct = crashFreePercentage else { return "—" }
        return String(format: "%.1f%%", pct)
    }

    var meetsBetaTarget: Bool? {
        guard let pct = crashFreePercentage else { return nil }
        return pct >= Self.betaCrashFreeTargetPercentage
    }

    var totalFeatureUses: Int {
        DoraXFeature.allCases.reduce(0) { $0 + count(for: $1) }
    }

    func count(for feature: DoraXFeature) -> Int {
        max(0, featureCounts[feature.rawValue] ?? 0)
    }

    var rankedFeatures: [RankedFeatureUsage] {
        let total = totalFeatureUses
        return DoraXFeature.allCases
            .map { feature in
                let count = count(for: feature)
                let share = total > 0 ? (Double(count) / Double(total)) * 100.0 : 0.0
                return RankedFeatureUsage(feature: feature, count: count, sharePercentage: share)
            }
            .sorted { lhs, rhs in
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                return lhs.feature.title < rhs.feature.title
            }
    }

    var hasAnyRecordedData: Bool {
        totalSessions > 0 || totalFeatureUses > 0 || !recentCrashes.isEmpty
    }
}

// MARK: - macOS .ips Crash Report Parser

nonisolated enum IPSReportParser {
    struct ParsedIPS: Equatable, Sendable {
        let incidentID: String
        let occurredAt: Date?
        let signalOrException: String
        let terminationReason: String
        let topFrames: [String]
    }

    private static let ipsTimestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SS Z"
        return formatter
    }()

    /// Parses a macOS Monterey+ `.ips` crash report (line 1 JSON header + line 2..N JSON body).
    static func parse(
        data: Data,
        fallbackID: String,
        homePath: String = NSHomeDirectory()
    ) -> ParsedIPS? {
        guard let text = String(data: data, encoding: .utf8),
              let newlineIndex = text.firstIndex(of: "\n")
        else { return nil }

        let headerText = String(text[..<newlineIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
        let bodyText = String(text[text.index(after: newlineIndex)...]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let headerData = headerText.data(using: .utf8),
              let bodyData = bodyText.data(using: .utf8),
              let header = try? JSONSerialization.jsonObject(with: headerData) as? [String: Any],
              let body = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any]
        else { return nil }

        guard let appName = (header["app_name"] as? String) ?? (body["procName"] as? String),
              appName.localizedCaseInsensitiveContains("Context-Dock")
        else {
            return nil
        }

        let rawIncident = (header["incident_id"] as? String)
            ?? (body["incident"] as? String)
            ?? fallbackID
        let incidentID = ProblemReportBuilder.sanitizeLine(rawIncident, homePath: homePath)

        var occurredAt: Date?
        if let ts = (header["timestamp"] as? String) ?? (body["captureTime"] as? String) {
            occurredAt = ipsTimestampFormatter.date(from: ts) ?? ISO8601DateFormatter().date(from: ts)
        }

        let exceptionDict = body["exception"] as? [String: Any]
        let excType = (exceptionDict?["type"] as? String) ?? "EXC_CRASH"
        let excSignal = exceptionDict?["signal"] as? String
        let signalCombined = [excType, excSignal].compactMap { $0 }.joined(separator: " · ")

        let termDict = body["termination"] as? [String: Any]
        let termIndicator = (termDict?["indicator"] as? String)
            ?? (termDict?["namespace"] as? String)
            ?? "Unexpected termination"

        let usedImages = (body["usedImages"] as? [[String: Any]]) ?? []
        let imageNames: [String] = usedImages.map { ($0["name"] as? String) ?? "" }

        var extractedFrames: [String] = []
        if let threads = body["threads"] as? [[String: Any]] {
            let crashingThread = threads.first { ($0["triggered"] as? Bool) == true } ?? threads.first
            if let frames = crashingThread?["frames"] as? [[String: Any]] {
                for frame in frames {
                    let imgIdx = frame["imageIndex"] as? Int
                    let imgName = (imgIdx != nil && imgIdx! >= 0 && imgIdx! < imageNames.count)
                        ? imageNames[imgIdx!]
                        : ""
                    let symbol = frame["symbol"] as? String
                    let offset = frame["imageOffset"] as? Int
                    let isAppFrame = imgName.localizedCaseInsensitiveContains("Context-Dock")
                    guard isAppFrame || extractedFrames.count < 3 else { continue }
                    let label: String
                    if let symbol, !symbol.isEmpty {
                        label = imgName.isEmpty ? symbol : "\(imgName): \(symbol)"
                    } else if !imgName.isEmpty, let offset {
                        label = "\(imgName) + \(offset)"
                    } else {
                        continue
                    }
                    extractedFrames.append(ProblemReportBuilder.sanitizeLine(label, homePath: homePath))
                    if extractedFrames.count >= 8 { break }
                }
            }
        }

        return ParsedIPS(
            incidentID: incidentID,
            occurredAt: occurredAt,
            signalOrException: ProblemReportBuilder.sanitizeLine(signalCombined, homePath: homePath),
            terminationReason: ProblemReportBuilder.sanitizeLine(termIndicator, homePath: homePath),
            topFrames: extractedFrames
        )
    }
}

// MARK: - Crash & Anonymous Usage Store

nonisolated extension Notification.Name {
    static let crashAndUsageDidChange = Notification.Name("crashAndUsageDidChange")
}

nonisolated final class CrashAndUsageStore: @unchecked Sendable {
    nonisolated static let optInKey = "optInCrashAndUsageReporting"
    nonisolated static let defaultFileURL: URL = ContextDockStore.root
        .appendingPathComponent("crash-usage-telemetry.json")
    nonisolated static let defaultDiagnosticReportsDirectory: URL? = FileManager.default
        .homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/DiagnosticReports", isDirectory: true)

    @TaskLocal static var testStoreOverride: CrashAndUsageStore?
    nonisolated static let shared = CrashAndUsageStore()
    nonisolated static var current: CrashAndUsageStore { testStoreOverride ?? shared }

    let defaults: UserDefaults
    let fileURL: URL
    let diagnosticReportsDirectory: URL?
    let homePath: String

    private let queue: DispatchQueue
    private let isDefaultShared: Bool
    private var cachedSnapshot: CrashAndUsageSnapshot?
    private var pendingFlushWorkItem: DispatchWorkItem?
    private var pendingSelectionTurnUntil: Date?
    private let flushDelaySeconds: TimeInterval

    nonisolated init(
        defaults: UserDefaults = .standard,
        fileURL: URL = CrashAndUsageStore.defaultFileURL,
        diagnosticReportsDirectory: URL? = CrashAndUsageStore.defaultDiagnosticReportsDirectory,
        homePath: String = NSHomeDirectory(),
        flushDelaySeconds: TimeInterval = 1.0,
        isDefaultShared: Bool = true
    ) {
        self.defaults = defaults
        self.fileURL = fileURL
        self.diagnosticReportsDirectory = diagnosticReportsDirectory
        self.homePath = homePath
        self.flushDelaySeconds = flushDelaySeconds
        self.isDefaultShared = isDefaultShared
        self.queue = DispatchQueue(label: "com.krishgokul.ContextDock.crashAndUsageStore")
    }

    nonisolated var isEnabled: Bool {
        defaults.bool(forKey: Self.optInKey)
    }

    nonisolated func snapshot() -> CrashAndUsageSnapshot {
        queue.sync {
            loadSnapshotLocked()
        }
    }

    nonisolated func flush() {
        queue.sync {
            pendingFlushWorkItem?.cancel()
            pendingFlushWorkItem = nil
            if let snap = cachedSnapshot {
                saveSnapshotLocked(snap)
            }
        }
    }

    /// Toggles opt-in state safely: turning OFF immediately stops recording, clears any open
    /// active-session sentinel so a later re-enable never triggers a false crash, and unsubscribes
    /// MetricKit; turning ON starts tracking the running session right away when requested.
    nonisolated func setEnabled(
        _ enabled: Bool,
        startCurrentSessionIfEnabling: Bool = true,
        appVersion: String = AppVersionInfo.full,
        macOSVersion: String = ProcessInfo.processInfo.operatingSystemVersionString,
        architecture: String = ProblemReportEnvironment.currentArchitecture,
        now: Date = Date()
    ) {
        var latestSnapshot: CrashAndUsageSnapshot?
        queue.sync {
            defaults.set(enabled, forKey: Self.optInKey)
            if enabled {
                var snap = loadSnapshotLocked()
                if snap.recordingEnabledSince == nil {
                    snap.recordingEnabledSince = now
                }
                if startCurrentSessionIfEnabling, snap.activeSession == nil {
                    snap.totalSessions += 1
                    var vStats = snap.versionStats[appVersion] ?? VersionSessionStats()
                    vStats.totalSessions += 1
                    snap.versionStats[appVersion] = vStats
                    snap.activeSession = ActiveSessionSentinel(
                        sessionID: UUID().uuidString,
                        appVersion: appVersion,
                        macOSVersion: macOSVersion,
                        architecture: architecture,
                        startedAt: now
                    )
                }
                snap.lastUpdatedAt = now
                snap.normalize()
                cachedSnapshot = snap
                latestSnapshot = snap
                saveSnapshotLocked(snap)
            } else {
                pendingFlushWorkItem?.cancel()
                pendingFlushWorkItem = nil
                if FileManager.default.fileExists(atPath: fileURL.path) {
                    var snap = loadSnapshotLocked()
                    if snap.activeSession != nil {
                        snap.activeSession = nil
                        snap.lastUpdatedAt = now
                        cachedSnapshot = snap
                        saveSnapshotLocked(snap)
                    }
                    latestSnapshot = snap
                } else {
                    latestSnapshot = CrashAndUsageSnapshot()
                }
            }
        }
        if isDefaultShared {
            CrashMetricKitBridge.shared.updateSubscription(enabled: enabled)
        }
        notifyDidChange(snapshot: latestSnapshot)
    }

    /// Called once on production app launch. No-op when opt-in is off.
    nonisolated func recordSessionStart(
        appVersion: String = AppVersionInfo.full,
        macOSVersion: String = ProcessInfo.processInfo.operatingSystemVersionString,
        architecture: String = ProblemReportEnvironment.currentArchitecture,
        now: Date = Date()
    ) {
        guard isEnabled else { return }
        var latestSnapshot: CrashAndUsageSnapshot?
        queue.sync {
            var snap = loadSnapshotLocked()
            if snap.recordingEnabledSince == nil {
                snap.recordingEnabledSince = now
            }

            if let stale = snap.activeSession {
                snap.crashedSessions = min(snap.totalSessions, snap.crashedSessions + 1)
                var prevVersionStats = snap.versionStats[stale.appVersion] ?? VersionSessionStats(
                    totalSessions: 1,
                    crashedSessions: 0
                )
                prevVersionStats.crashedSessions = min(
                    prevVersionStats.totalSessions,
                    prevVersionStats.crashedSessions + 1
                )
                snap.versionStats[stale.appVersion] = prevVersionStats

                if let ipsCrash = scanDiagnosticReportsLocked(
                    since: stale.startedAt,
                    until: now,
                    fallbackSession: stale,
                    processedIDs: snap.processedIncidentIDs
                ) {
                    snap.processedIncidentIDs.append(ipsCrash.id)
                    snap.recentCrashes.insert(ipsCrash, at: 0)
                } else {
                    let fallbackID = "unclean-\(stale.sessionID)"
                    if !snap.processedIncidentIDs.contains(fallbackID) {
                        snap.processedIncidentIDs.append(fallbackID)
                        snap.recentCrashes.insert(
                            CrashDiagnosticRecord(
                                id: fallbackID,
                                occurredAt: now,
                                appVersion: stale.appVersion,
                                macOSVersion: stale.macOSVersion,
                                architecture: stale.architecture,
                                signalOrException: "Unclean termination",
                                terminationReason: "Previous session exited without clean shutdown",
                                topFrames: [],
                                source: .uncleanExit
                            ),
                            at: 0
                        )
                    }
                }
            }

            snap.totalSessions += 1
            var currentStats = snap.versionStats[appVersion] ?? VersionSessionStats()
            currentStats.totalSessions += 1
            snap.versionStats[appVersion] = currentStats
            snap.activeSession = ActiveSessionSentinel(
                sessionID: UUID().uuidString,
                appVersion: appVersion,
                macOSVersion: macOSVersion,
                architecture: architecture,
                startedAt: now
            )
            snap.lastUpdatedAt = now
            snap.normalize()
            cachedSnapshot = snap
            latestSnapshot = snap
            saveSnapshotLocked(snap)
        }
        if isDefaultShared {
            CrashMetricKitBridge.shared.updateSubscription(enabled: true)
        }
        notifyDidChange(snapshot: latestSnapshot)
    }

    /// Marks the active session cleanly terminated (`applicationWillTerminate`, `SIGTERM`, power-off).
    nonisolated func recordCleanShutdown(now: Date = Date()) {
        guard isEnabled else { return }
        queue.sync {
            pendingFlushWorkItem?.cancel()
            pendingFlushWorkItem = nil
            var snap = loadSnapshotLocked()
            guard snap.activeSession != nil || cachedSnapshot != nil else { return }
            snap.activeSession = nil
            snap.lastUpdatedAt = now
            snap.normalize()
            cachedSnapshot = snap
            saveSnapshotLocked(snap)
        }
    }

    /// Marks that `SelectionScopeModel.submit()` just recorded `.selectionScope`, suppressing the
    /// immediate downstream `AppScopedChatService.send(...)` `.appPet` count for that single turn.
    nonisolated func markSelectionTurnDispatched(now: Date = Date()) {
        guard isEnabled else { return }
        queue.async { [weak self] in
            self?.pendingSelectionTurnUntil = now.addingTimeInterval(5)
        }
    }

    /// Records a chat turn while suppressing duplicate counting for Selection Scope questions.
    nonisolated func recordChatTurn(
        scope: GeneralChatScope,
        extraAppNames: [String] = [],
        now: Date = Date()
    ) {
        guard isEnabled else { return }
        let feature = DoraXFeature.chatFeature(for: scope, extraAppNames: extraAppNames)
        queue.async { [weak self] in
            guard let self, self.isEnabled else { return }
            if let expiry = self.pendingSelectionTurnUntil {
                self.pendingSelectionTurnUntil = nil
                if now <= expiry {
                    return
                }
            }
            self.incrementFeatureLocked(feature, now: now)
        }
    }

    /// Increments an anonymous integer counter for a DoraX surface. Fast O(1) no-op when off.
    nonisolated func recordFeature(_ feature: DoraXFeature, now: Date = Date()) {
        guard isEnabled else { return }
        queue.async { [weak self] in
            guard let self, self.isEnabled else { return }
            self.incrementFeatureLocked(feature, now: now)
        }
    }

    private nonisolated func incrementFeatureLocked(_ feature: DoraXFeature, now: Date) {
        var snap = loadSnapshotLocked()
        if snap.recordingEnabledSince == nil {
            snap.recordingEnabledSince = now
        }
        snap.featureCounts[feature.rawValue, default: 0] += 1
        snap.lastUpdatedAt = now
        snap.normalize()
        cachedSnapshot = snap
        scheduleFlushLocked()
    }

    /// Ingests an asynchronous MetricKit crash diagnostic payload.
    /// Deduplicates against `.ips` and `.uncleanExit` records across MetricKit's 24-hour payload
    /// window so `crashedSessions` never double-counts.
    nonisolated func ingestMetricKitCrash(
        incidentID: String,
        occurredAt: Date,
        windowBegin: Date? = nil,
        appVersion: String,
        macOSVersion: String,
        architecture: String,
        signalOrException: String,
        terminationReason: String,
        topFrames: [String]
    ) {
        guard isEnabled else { return }
        let sanitizedID = ProblemReportBuilder.sanitizeLine(incidentID, homePath: homePath)
        let sanitizedSignal = ProblemReportBuilder.sanitizeLine(signalOrException, homePath: homePath)
        let sanitizedReason = ProblemReportBuilder.sanitizeLine(terminationReason, homePath: homePath)
        let sanitizedFrames = Array(
            topFrames.prefix(8).map { ProblemReportBuilder.sanitizeLine($0, homePath: homePath) }
        )
        let effectiveWindowStart = (windowBegin ?? occurredAt.addingTimeInterval(-86_400)).addingTimeInterval(-60)
        let effectiveWindowEnd = occurredAt.addingTimeInterval(60)

        var updatedSnapshot: CrashAndUsageSnapshot?
        queue.sync {
            var snap = loadSnapshotLocked()
            if let enabledSince = snap.recordingEnabledSince,
               occurredAt < enabledSince.addingTimeInterval(-5)
            {
                return
            }
            guard !snap.processedIncidentIDs.contains(sanitizedID) else { return }
            snap.processedIncidentIDs.append(sanitizedID)

            // Upgrade an existing `.uncleanExit` placeholder from the same version/window without
            // double-counting `crashedSessions`.
            if let placeholderIndex = snap.recentCrashes.firstIndex(where: { record in
                record.source == .uncleanExit
                    && record.appVersion == appVersion
                    && record.occurredAt >= effectiveWindowStart
                    && record.occurredAt <= effectiveWindowEnd
            }) {
                snap.recentCrashes[placeholderIndex].occurredAt = occurredAt
                snap.recentCrashes[placeholderIndex].signalOrException = sanitizedSignal
                snap.recentCrashes[placeholderIndex].terminationReason = sanitizedReason
                snap.recentCrashes[placeholderIndex].topFrames = sanitizedFrames
                snap.recentCrashes[placeholderIndex].source = .metricKit
            } else if snap.recentCrashes.contains(where: { record in
                record.source == .diagnosticReportIPS
                    && record.appVersion == appVersion
                    && record.occurredAt >= effectiveWindowStart
                    && record.occurredAt <= effectiveWindowEnd
            }) {
                // Already captured from `.ips` on session start within this MetricKit window; do not double-count.
                return
            } else {
                if snap.totalSessions == 0 {
                    snap.totalSessions = 1
                }
                if snap.crashedSessions < snap.totalSessions {
                    snap.crashedSessions += 1
                }
                var vStats = snap.versionStats[appVersion] ?? VersionSessionStats(totalSessions: 1, crashedSessions: 0)
                if vStats.totalSessions == 0 { vStats.totalSessions = 1 }
                if vStats.crashedSessions < vStats.totalSessions {
                    vStats.crashedSessions += 1
                }
                snap.versionStats[appVersion] = vStats
                snap.recentCrashes.insert(
                    CrashDiagnosticRecord(
                        id: sanitizedID,
                        occurredAt: occurredAt,
                        appVersion: appVersion,
                        macOSVersion: macOSVersion,
                        architecture: architecture,
                        signalOrException: sanitizedSignal,
                        terminationReason: sanitizedReason,
                        topFrames: sanitizedFrames,
                        source: .metricKit
                    ),
                    at: 0
                )
            }
            snap.lastUpdatedAt = Date()
            snap.normalize()
            cachedSnapshot = snap
            updatedSnapshot = snap
            saveSnapshotLocked(snap)
        }
        if let updatedSnapshot {
            notifyDidChange(snapshot: updatedSnapshot)
        }
    }

    nonisolated func clearAllData() {
        var latestSnapshot: CrashAndUsageSnapshot?
        queue.sync {
            pendingFlushWorkItem?.cancel()
            pendingFlushWorkItem = nil
            pendingSelectionTurnUntil = nil
            cachedSnapshot = nil
            try? FileManager.default.removeItem(at: fileURL)
            if isEnabled {
                var fresh = CrashAndUsageSnapshot(
                    recordingEnabledSince: Date(),
                    lastUpdatedAt: Date(),
                    totalSessions: 1,
                    crashedSessions: 0,
                    versionStats: [AppVersionInfo.full: VersionSessionStats(totalSessions: 1, crashedSessions: 0)],
                    activeSession: ActiveSessionSentinel(
                        sessionID: UUID().uuidString,
                        appVersion: AppVersionInfo.full,
                        macOSVersion: ProcessInfo.processInfo.operatingSystemVersionString,
                        architecture: ProblemReportEnvironment.currentArchitecture,
                        startedAt: Date()
                    )
                )
                fresh.normalize()
                cachedSnapshot = fresh
                latestSnapshot = fresh
                saveSnapshotLocked(fresh)
            } else {
                latestSnapshot = CrashAndUsageSnapshot()
            }
        }
        notifyDidChange(snapshot: latestSnapshot)
    }

    // MARK: - Private Helpers

    private nonisolated func loadSnapshotLocked() -> CrashAndUsageSnapshot {
        if let cachedSnapshot { return cachedSnapshot }
        guard let data = try? Data(contentsOf: fileURL), !data.isEmpty else {
            return CrashAndUsageSnapshot()
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard var decoded = try? decoder.decode(CrashAndUsageSnapshot.self, from: data) else {
            return CrashAndUsageSnapshot()
        }
        decoded.normalize()
        cachedSnapshot = decoded
        return decoded
    }

    private nonisolated func saveSnapshotLocked(_ snapshot: CrashAndUsageSnapshot) {
        let dir = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(snapshot) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    private nonisolated func scheduleFlushLocked() {
        if flushDelaySeconds <= 0 {
            if let snap = cachedSnapshot {
                saveSnapshotLocked(snap)
                notifyDidChange(snapshot: snap)
            }
            return
        }
        pendingFlushWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, let snap = self.cachedSnapshot else { return }
            self.saveSnapshotLocked(snap)
            self.pendingFlushWorkItem = nil
            self.notifyDidChange(snapshot: snap)
        }
        pendingFlushWorkItem = item
        queue.asyncAfter(deadline: .now() + flushDelaySeconds, execute: item)
    }

    private nonisolated func scanDiagnosticReportsLocked(
        since startedAt: Date,
        until endedAt: Date,
        fallbackSession: ActiveSessionSentinel,
        processedIDs: [String]
    ) -> CrashDiagnosticRecord? {
        guard let dir = diagnosticReportsDirectory,
              let entries = try? FileManager.default.contentsOfDirectory(
                  at: dir,
                  includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
                  options: [.skipsHiddenFiles]
              )
        else { return nil }

        let candidates = entries.filter { url in
            let name = url.lastPathComponent
            let ext = url.pathExtension.lowercased()
            guard (ext == "ips" || ext == "crash"),
                  name.localizedCaseInsensitiveContains("Context-Dock")
            else { return false }
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            if let size = values?.fileSize, size > 2_000_000 { return false }
            let modDate = values?.contentModificationDate ?? .distantPast
            return modDate >= startedAt.addingTimeInterval(-2) && modDate <= endedAt.addingTimeInterval(60)
        }
        .sorted { lhs, rhs in
            let lDate = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let rDate = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return lDate > rDate
        }

        for url in candidates {
            guard let data = try? Data(contentsOf: url),
                  let parsed = IPSReportParser.parse(
                      data: data,
                      fallbackID: url.deletingPathExtension().lastPathComponent,
                      homePath: homePath
                  ),
                  !processedIDs.contains(parsed.incidentID)
            else { continue }

            let modDate = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? endedAt
            let resolvedDate: Date
            if let parsedDate = parsed.occurredAt,
               parsedDate >= startedAt.addingTimeInterval(-60),
               parsedDate <= endedAt.addingTimeInterval(120)
            {
                resolvedDate = parsedDate
            } else {
                resolvedDate = modDate
            }
            return CrashDiagnosticRecord(
                id: parsed.incidentID,
                occurredAt: resolvedDate,
                appVersion: fallbackSession.appVersion,
                macOSVersion: fallbackSession.macOSVersion,
                architecture: fallbackSession.architecture,
                signalOrException: parsed.signalOrException,
                terminationReason: parsed.terminationReason,
                topFrames: parsed.topFrames,
                source: .diagnosticReportIPS
            )
        }
        return nil
    }

    private nonisolated func notifyDidChange(snapshot: CrashAndUsageSnapshot?) {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .crashAndUsageDidChange, object: snapshot)
        }
    }
}

// MARK: - Apple MetricKit Crash Diagnostic Bridge

nonisolated final class CrashMetricKitBridge: NSObject, MXMetricManagerSubscriber, @unchecked Sendable {
    nonisolated static let shared = CrashMetricKitBridge()
    private let lock = NSLock()
    private var isSubscribed = false

    private override nonisolated init() {
        super.init()
    }

    nonisolated func updateSubscription(enabled: Bool) {
        lock.lock()
        defer { lock.unlock() }
        if enabled && !isSubscribed {
            MXMetricManager.shared.add(self)
            isSubscribed = true
        } else if !enabled && isSubscribed {
            MXMetricManager.shared.remove(self)
            isSubscribed = false
        }
    }

    nonisolated func didReceive(_ payloads: [MXDiagnosticPayload]) {
        guard CrashAndUsageStore.shared.isEnabled else { return }
        for payload in payloads {
            guard let crashes = payload.crashDiagnostics else { continue }
            for (index, crash) in crashes.enumerated() {
                let version = crash.applicationVersion
                let signalText = [
                    crash.exceptionType.map { "Exception \($0)" },
                    crash.signal.map { "Signal \($0)" },
                ].compactMap { $0 }.joined(separator: " · ")
                let reason = crash.terminationReason ?? "MetricKit crash diagnostic"
                let frames = Self.extractFrames(from: crash.callStackTree.jsonRepresentation())
                let stamp = Int(payload.timeStampEnd.timeIntervalSince1970)
                let incidentID = "metrickit-\(version)-\(stamp)-\(index)"
                CrashAndUsageStore.shared.ingestMetricKitCrash(
                    incidentID: incidentID,
                    occurredAt: payload.timeStampEnd,
                    windowBegin: payload.timeStampBegin,
                    appVersion: version,
                    macOSVersion: crash.metaData.osVersion,
                    architecture: crash.metaData.platformArchitecture,
                    signalOrException: signalText.isEmpty ? "Crash diagnostic" : signalText,
                    terminationReason: reason,
                    topFrames: frames
                )
            }
        }
    }

    nonisolated static func extractFrames(from callStackJSON: Data) -> [String] {
        guard let root = try? JSONSerialization.jsonObject(with: callStackJSON) as? [String: Any],
              let callStacks = root["callStacks"] as? [[String: Any]]
        else { return [] }

        var results: [String] = []
        let targetStack = callStacks.first { ($0["threadAttributed"] as? Bool) == true } ?? callStacks.first
        if let rootFrames = targetStack?["callStackRootFrames"] as? [[String: Any]] {
            walkFrames(rootFrames, into: &results)
        }
        return results
    }

    private nonisolated static func walkFrames(_ nodes: [[String: Any]], into out: inout [String]) {
        for node in nodes where out.count < 8 {
            let binaryName = (node["binaryName"] as? String) ?? ""
            let offset = node["offsetIntoBinaryTextSegment"] as? Int
            if binaryName.localizedCaseInsensitiveContains("Context-Dock") || out.count < 3 {
                if !binaryName.isEmpty, let offset {
                    out.append("\(binaryName) + \(offset)")
                } else if !binaryName.isEmpty {
                    out.append(binaryName)
                }
            }
            if let subFrames = node["subFrames"] as? [[String: Any]] {
                walkFrames(subFrames, into: &out)
            }
        }
    }
}
