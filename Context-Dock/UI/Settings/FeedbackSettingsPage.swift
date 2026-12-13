// FeedbackSettingsPage.swift
// Context-Dock
//
// B6 (#39): Settings ▸ General ▸ Feedback — "Report a problem" with version + optional turn log.
// One click opens a prefilled GitHub issue; the user sees the exact payload before sending.

import AppKit
import SwiftUI

struct FeedbackSettingsPage: View {
    private let turnLogSink: DoraXTurnLog.Sink

    @ObservedObject private var settings = AppSettings.shared

    @State private var summary = ""
    @State private var details = ""
    @State private var includeTurnLog = false
    @State private var recordTurnLog = false
    @State private var excerpt: TurnLogExcerpt = .empty
    @State private var payload: ProblemReportPayload
    @State private var copiedToClipboard = false
    @State private var copyResetTask: Task<Void, Never>?

    @FocusState private var focusedField: Field?

    private enum Field: Hashable {
        case summary
        case details
    }

    init(turnLogSink: DoraXTurnLog.Sink = DoraXTurnLog.standard) {
        self.turnLogSink = turnLogSink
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
            VStack(alignment: .leading, spacing: 20) {
                problemDetailsCard
                turnLogCard
                FeedbackPreviewCard(
                    payload: payload,
                    copiedToClipboard: copiedToClipboard,
                    onOpenGitHubIssue: openGitHubIssue,
                    onCopyReport: copyReportToClipboard
                )
            }
            .padding(28)
            .frame(maxWidth: 760, alignment: .leading)
        }
        .task {
            recordTurnLog = turnLogSink.isEnabled
            await reloadTurnLog()
            for await _ in NotificationCenter.default.notifications(
                named: NSApplication.didBecomeActiveNotification
            ) {
                recordTurnLog = turnLogSink.isEnabled
                await reloadTurnLog()
            }
        }
        .onChange(of: summary) { _, _ in rebuildPayload() }
        .onChange(of: details) { _, _ in rebuildPayload() }
        .onChange(of: includeTurnLog) { _, _ in rebuildPayload() }
        .onChange(of: settings.selectedAIProvider) { _, _ in rebuildPayload() }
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
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Summary (optional)")
                        .font(.subheadline.weight(.medium))
                    TextField("Short summary — e.g. Safari menu command did not run", text: $summary)
                        .textFieldStyle(.roundedBorder)
                        .focused($focusedField, equals: .summary)
                        .accessibilityLabel("Problem summary")
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text("What happened & steps to reproduce (optional)")
                        .font(.subheadline.weight(.medium))
                    TextEditor(text: $details)
                        .font(.body)
                        .focused($focusedField, equals: .details)
                        .scrollContentBackground(.hidden)
                        .padding(8)
                        .frame(minHeight: 84, maxHeight: 150)
                        .background(
                            Color(NSColor.textBackgroundColor),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                        )
                        .accessibilityLabel("What happened and steps to reproduce")
                }

                Text("You can also open the prefilled GitHub issue right away with one click below and fill in details in your browser.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 8)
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
                        .accessibilityLabel("Include Recent Turn Log")
                        .accessibilityValue(
                            excerpt.isEmpty
                                ? "Unavailable, no turn log lines recorded"
                                : (includeTurnLog ? "On" : "Off")
                        )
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
            }
        }
    }

    private var recordTurnLogSwitch: some View {
        Toggle("Record Diagnostic Turn Log", isOn: $recordTurnLog)
            .labelsHidden()
            .toggleStyle(.switch)
            .accessibilityLabel("Record Diagnostic Turn Log")
    }

    @ViewBuilder
    private var turnLogUtilityButtons: some View {
        Button("Refresh Log") {
            Task { await reloadTurnLog() }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .accessibilityLabel("Refresh Log")

        if excerpt.fileExists, let url = turnLogSink.fileURL {
            Button("Reveal in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .accessibilityLabel("Reveal in Finder")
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

    private func reloadTurnLog() async {
        let loaded = await ProblemReportBuilder.loadExcerptAsync(from: turnLogSink.fileURL)
        excerpt = loaded
        if loaded.isEmpty && includeTurnLog {
            includeTurnLog = false
        }
        rebuildPayload()
    }

    private func rebuildPayload() {
        payload = ProblemReportBuilder.build(
            summary: summary,
            details: details,
            environment: currentEnvironment,
            includeTurnLog: includeTurnLog && !excerpt.isEmpty,
            excerpt: excerpt
        )
    }

    private func openGitHubIssue() {
        rebuildPayload()
        NSWorkspace.shared.open(payload.issueURL)
    }

    private func copyReportToClipboard() {
        rebuildPayload()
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
