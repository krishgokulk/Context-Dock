// FeedbackSettingsPage.swift
// Context-Dock
//
// B6 (#39): Settings ▸ General ▸ Feedback — "Report a problem" with version + optional turn log.
// One click opens a prefilled GitHub issue; the user sees the exact payload before sending.

import AppKit
import SwiftUI

struct FeedbackSettingsPage: View {
    private let turnLogSink: DoraXTurnLog.Sink
    private let telemetryStore: CrashAndUsageStore

    @ObservedObject private var settings = AppSettings.shared

    @State private var summary = ""
    @State private var details = ""
    @State private var includeTurnLog = false
    @State private var recordTurnLog = false
    @State private var includeTelemetrySummary = false
    @State private var telemetrySnapshot = CrashAndUsageSnapshot()
    @State private var excerpt: TurnLogExcerpt = .empty
    @State private var payload: ProblemReportPayload
    @State private var reloadToken = 0
    @State private var announceNextReload = false
    @State private var copiedToClipboard = false
    @State private var copyResetTask: Task<Void, Never>?

    init(
        turnLogSink: DoraXTurnLog.Sink = DoraXTurnLog.standard,
        telemetryStore: CrashAndUsageStore = .shared
    ) {
        self.turnLogSink = turnLogSink
        self.telemetryStore = telemetryStore
        let initialEnvironment = ProblemReportEnvironment.current()
        _recordTurnLog = State(initialValue: turnLogSink.isEnabled)
        _payload = State(
            initialValue: ProblemReportBuilder.build(
                environment: initialEnvironment
            )
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                problemDetailsCard
                turnLogCard
                FeedbackPreviewCard(payload: payload)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            FeedbackActionFooterBar(
                copiedToClipboard: copiedToClipboard,
                onOpenGitHubIssue: openGitHubIssue,
                onCopyReport: copyReportToClipboard
            )
        }
        .task(id: reloadToken) {
            recordTurnLog = turnLogSink.isEnabled
            let shouldAnnounce = announceNextReload
            announceNextReload = false
            await reloadTurnLog(announceResult: shouldAnnounce)
        }
        .task {
            for await _ in NotificationCenter.default.notifications(
                named: NSApplication.didBecomeActiveNotification
            ) {
                reloadToken &+= 1
            }
        }
        .onChange(of: summary) { _, _ in rebuildPayload() }
        .onChange(of: details) { _, _ in rebuildPayload() }
        .onChange(of: includeTurnLog) { _, _ in rebuildPayload() }
        .onChange(of: includeTelemetrySummary) { _, _ in rebuildPayload() }
        .onChange(of: currentEnvironment) { _, _ in rebuildPayload() }
        .onReceive(NotificationCenter.default.publisher(for: .crashAndUsageDidChange)) { note in
            telemetrySnapshot = (note.object as? CrashAndUsageSnapshot) ?? telemetryStore.snapshot()
            if !telemetrySnapshot.hasAnyRecordedData && includeTelemetrySummary {
                includeTelemetrySummary = false
            }
            rebuildPayload()
        }
        .onChange(of: recordTurnLog) { _, enabled in
            if turnLogSink.defaults.bool(forKey: DoraXTurnLog.enabledKey) != enabled {
                turnLogSink.defaults.set(enabled, forKey: DoraXTurnLog.enabledKey)
            }
        }
        .onDisappear {
            copyResetTask?.cancel()
        }
    }

    // MARK: - Sections

    private var problemDetailsCard: some View {
        CardSection(title: "Report a Problem", systemImage: "exclamationmark.bubble.fill") {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Summary (optional)")
                        .font(.subheadline.weight(.medium))
                        .accessibilityHidden(true)
                    TextField("Short summary — e.g. Safari menu command did not run", text: $summary)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel("Summary (optional)")
                        .accessibilityInputLabels(["Summary", "Problem summary"])
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("What happened & steps to reproduce (optional)")
                        .font(.subheadline.weight(.medium))
                        .accessibilityHidden(true)
                    TextField(
                        "Steps to reproduce, what happened, and what you expected…",
                        text: $details,
                        axis: .vertical
                    )
                    .lineLimit(2...6)
                    .textFieldStyle(.plain)
                    .font(.body)
                    .padding(8)
                    .background(
                        Color(NSColor.textBackgroundColor),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                    }
                    .accessibilityLabel("What happened and steps to reproduce (optional)")
                    .accessibilityInputLabels(["What happened", "Steps to reproduce"])
                }
            }
            .padding(.vertical, 6)
        }
    }

    private var turnLogCard: some View {
        CardSection(title: "Version & Optional Turn Log", systemImage: "doc.text.magnifyingglass") {
            VStack(spacing: 0) {
                SettingsPageRow(
                    icon: "app.badge.checkmark.fill",
                    iconColor: .blue,
                    title: "Version & Environment",
                    subtitle: environmentSummary
                ) {
                    Text("Always included")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }

                Divider()

                SettingsPageRow(
                    icon: "text.append",
                    iconColor: .orange,
                    title: "Include Recent Turn Log",
                    subtitle: includeTurnLogSubtitle
                ) {
                    Toggle("Include Recent Turn Log", isOn: $includeTurnLog)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .disabled(excerpt.isEmpty)
                        .accessibilityHint(excerpt.isEmpty ? "No turn log lines recorded yet." : "")
                }

                Divider()

                SettingsPageRow(
                    icon: "record.circle",
                    iconColor: recordTurnLog ? .red : .secondary,
                    title: "Record Diagnostic Turn Log",
                    subtitle: "Off by default. Writes provider, model, and tool trace lines to turns.log on this Mac so you can reproduce an issue and attach it."
                ) {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            turnLogUtilityButtons
                            recordTurnLogSwitch
                        }
                        VStack(alignment: .trailing, spacing: 6) {
                            recordTurnLogSwitch
                            turnLogUtilityButtons
                        }
                    }
                }

                Divider()

                SettingsPageRow(
                    icon: "waveform.path.ecg.rectangle",
                    iconColor: .green,
                    title: "Include Crash & Usage Summary",
                    subtitle: telemetrySnapshot.hasAnyRecordedData
                        ? "Off by default. Attaches opt-in crash-free rate (\(telemetrySnapshot.formattedCrashFreePercentage)) and anonymous feature counts."
                        : "No opt-in crash or usage data recorded yet (configure under Privacy & Permissions ▸ Crash & Usage)."
                ) {
                    Toggle("Include Crash & Usage Summary", isOn: $includeTelemetrySummary)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .disabled(!telemetrySnapshot.hasAnyRecordedData)
                        .accessibilityInputLabels([
                            "Include Crash & Usage Summary",
                            "Include Crash and Usage Summary",
                            "Crash and Usage Summary",
                        ])
                        .accessibilityHint(
                            telemetrySnapshot.hasAnyRecordedData
                                ? "Attaches your crash-free percentage and anonymous feature counts to this report."
                                : "Enable Crash and Usage under Privacy and Permissions first to record data."
                        )
                }
            }
        }
    }

    private var recordTurnLogSwitch: some View {
        Toggle("Record Diagnostic Turn Log", isOn: $recordTurnLog)
            .labelsHidden()
            .toggleStyle(.switch)
    }

    @ViewBuilder
    private var turnLogUtilityButtons: some View {
        Button("Refresh Log") {
            announceNextReload = true
            reloadToken &+= 1
        }
        .buttonStyle(.bordered)
        .controlSize(.small)

        if excerpt.fileExists, let url = turnLogSink.fileURL {
            Button("Reveal in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    // MARK: - Helpers & Actions

    private var currentEnvironment: ProblemReportEnvironment {
        ProblemReportEnvironment.current(settings: settings)
    }

    private var environmentSummary: String {
        let env = currentEnvironment
        return "Context-Dock \(env.appVersion) · macOS \(env.macOSVersion) (\(env.architecture)) · \(env.providerName) (\(env.localityLabel))"
    }

    private var includeTurnLogSubtitle: String {
        if excerpt.isEmpty {
            return recordTurnLog
                ? "Turn logging is active — run a turn in DoraX, then select Refresh Log to attach an excerpt."
                : "No turn log recorded yet. Turn logging is off by default for privacy."
        }
        let noun = excerpt.lines.count == 1 ? "line" : "lines"
        return "Off by default. Attaches up to \(excerpt.lines.count) recent sanitized \(noun) from turns.log (API tokens and home paths redacted)."
    }

    private func reloadTurnLog(announceResult: Bool) async {
        let loaded = await ProblemReportBuilder.loadExcerptAsync(from: turnLogSink.fileURL)
        guard !Task.isCancelled else { return }
        excerpt = loaded
        if loaded.isEmpty && includeTurnLog {
            includeTurnLog = false
        }
        telemetrySnapshot = telemetryStore.snapshot()
        if !telemetrySnapshot.hasAnyRecordedData && includeTelemetrySummary {
            includeTelemetrySummary = false
        }
        rebuildPayload()
        if announceResult {
            let message: String
            if loaded.isEmpty {
                message = "No turn log lines recorded yet"
            } else {
                let noun = loaded.lines.count == 1 ? "line" : "lines"
                message = "Loaded \(loaded.lines.count) recent turn log \(noun)"
            }
            AccessibilityNotification.Announcement(message).post()
        }
    }

    private func rebuildPayload() {
        payload = ProblemReportBuilder.build(
            summary: summary,
            details: details,
            environment: currentEnvironment,
            includeTurnLog: includeTurnLog && !excerpt.isEmpty,
            excerpt: excerpt,
            includeTelemetrySummary: includeTelemetrySummary && telemetrySnapshot.hasAnyRecordedData,
            telemetrySnapshot: telemetrySnapshot
        )
    }

    private func openGitHubIssue() {
        telemetryStore.recordFeature(.problemReport)
        NSWorkspace.shared.open(payload.issueURL)
    }

    private func copyReportToClipboard() {
        telemetryStore.recordFeature(.problemReport)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(payload.clipboardMarkdown, forType: .string)

        copiedToClipboard = true
        AccessibilityNotification.Announcement("Copied problem report to clipboard").post()

        copyResetTask?.cancel()
        copyResetTask = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            copiedToClipboard = false
        }
    }
}
