// CrashUsageSettingsPage.swift
// Context-Dock
//
// B8 (#41): Settings ▸ Privacy & Permissions ▸ Crash & Usage — opt-in crash reporting,
// crash-free %, anonymous per-feature usage counts, sanitized crash diagnostics, and
// one-click previewed health sharing.

import AppKit
import SwiftUI

struct CrashUsageSettingsPage: View {
    private let store: CrashAndUsageStore

    @ObservedObject private var settings = AppSettings.shared

    @State private var isOptedIn: Bool
    @State private var snapshot = CrashAndUsageSnapshot()
    @State private var hasTelemetryFile = false
    @State private var payload: TelemetryReportPayload
    @State private var showingClearConfirmation = false
    @State private var copiedToClipboard = false
    @State private var copyResetTask: Task<Void, Never>?
    @ScaledMetric(relativeTo: .largeTitle) private var heroMetricSize: CGFloat = 28
    @ScaledMetric(relativeTo: .caption) private var barHeight: CGFloat = 6

    init(store: CrashAndUsageStore = .shared) {
        self.store = store
        let initialEnabled = store.isEnabled
        let initialEnvironment = ProblemReportEnvironment.current()
        _isOptedIn = State(initialValue: initialEnabled)
        _payload = State(
            initialValue: TelemetryReportBuilder.build(
                snapshot: CrashAndUsageSnapshot(),
                environment: initialEnvironment
            )
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                optInControlCard
                sessionHealthCard
                featureUsageCard
                recentCrashesCard
                CrashUsagePreviewCard(payload: payload, snapshot: snapshot)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            CrashUsageActionFooterBar(
                isOptedIn: isOptedIn,
                hasRecordedData: snapshot.hasAnyRecordedData,
                copiedToClipboard: copiedToClipboard,
                onOpenGitHubReport: openGitHubReport,
                onCopyReport: copyReportToClipboard
            )
        }
        .confirmationDialog(
            "Clear recorded crash & usage data?",
            isPresented: $showingClearConfirmation,
            titleVisibility: .visible
        ) {
            Button("Clear Recorded Data", role: .destructive) {
                store.clearAllData()
                reloadState(using: nil)
                AccessibilityNotification.Announcement("Cleared recorded crash and usage data").post()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Deletes crash-usage-telemetry.json from this Mac, resetting session counts, anonymous feature counts, and saved crash summaries.")
        }
        .onAppear {
            reloadState(using: nil)
        }
        .onReceive(NotificationCenter.default.publisher(for: .crashAndUsageDidChange)) { note in
            reloadState(using: note.object as? CrashAndUsageSnapshot)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            store.flush()
            reloadState(using: nil)
        }
        .onChange(of: isOptedIn) { _, newValue in
            guard store.isEnabled != newValue else { return }
            if store === CrashAndUsageStore.shared {
                settings.optInCrashAndUsageReporting = newValue
            }
            store.setEnabled(newValue)
            reloadState(using: nil)
        }
        .onChange(of: settings.selectedAIProvider) { _, _ in
            rebuildPayload()
        }
        .onDisappear {
            copyResetTask?.cancel()
        }
    }

    // MARK: - 1. Opt-in Control Card

    private var optInControlCard: some View {
        CardSection(title: "Crash Reporting & Anonymous Usage (Opt-in)", systemImage: "hand.raised.square.fill") {
            VStack(alignment: .leading, spacing: 12) {
                SettingsPageRow(
                    icon: isOptedIn ? "checkmark.shield.fill" : "shield.slash.fill",
                    iconColor: isOptedIn ? .green : .secondary,
                    title: "Record crash reports & anonymous usage counts",
                    subtitle: isOptedIn
                        ? "Active on this Mac. Records clean vs crashed sessions, sanitized Context-Dock crash frames, and anonymous per-feature integer counts."
                        : "Off by default. DoraX writes zero usage counters or crash summaries while this switch is off."
                ) {
                    Toggle("Record crash reports & anonymous usage counts", isOn: $isOptedIn)
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .accessibilityInputLabels([
                            "Record crash reports & anonymous usage counts",
                            "Record crash reports and anonymous usage counts",
                            "Crash reporting",
                            "Anonymous usage counts",
                        ])
                }

                Divider()

                VStack(alignment: .leading, spacing: 6) {
                    Label(
                        "Recorded when on: session count, crash-free %, sanitized Context-Dock crash frames, and integer counts per DoraX surface.",
                        systemImage: "circle.fill"
                    )
                    .labelStyle(BulletLabelStyle())

                    Label(
                        "Never recorded: prompts, search queries, file paths, URLs, app names, clipboard text, or device/account identifiers.",
                        systemImage: "circle.fill"
                    )
                    .labelStyle(BulletLabelStyle())
                }

                if snapshot.hasAnyRecordedData || hasTelemetryFile {
                    Divider()
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            storageFootnote
                            Spacer()
                            storageButtons
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            storageFootnote
                            HStack(spacing: 8) {
                                storageButtons
                            }
                        }
                    }
                }
            }
            .padding(.vertical, 6)
        }
    }

    private var storageFootnote: some View {
        Text("Stored locally in Application Support until you clear or share it.")
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var storageButtons: some View {
        if hasTelemetryFile {
            Button("Reveal in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([store.fileURL])
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }

        Button("Clear Recorded Data…", role: .destructive) {
            showingClearConfirmation = true
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .accessibilityInputLabels(["Clear Recorded Data", "Clear Data"])
    }

    // MARK: - 2. Crash-Free Rate & Session Health Card

    private var sessionHealthCard: some View {
        CardSection(title: "Session Health & Crash-Free Rate", systemImage: "waveform.path.ecg.rectangle.fill") {
            VStack(alignment: .leading, spacing: 12) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: 16) {
                        crashFreeMetricTile
                        sessionBreakdownGrid
                        Spacer(minLength: 0)
                        betaTargetPill
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 12) {
                            crashFreeMetricTile
                            betaTargetPill
                        }
                        sessionBreakdownGrid
                    }
                }

                if let currentBuild = snapshot.versionStats[AppVersionInfo.full], currentBuild.totalSessions > 0 {
                    Divider()
                    let pctText = currentBuild.crashFreePercentage.map { String(format: "%.1f%%", $0) } ?? "—"
                    Text("Current build (\(AppVersionInfo.full)): \(pctText) crash-free (\(currentBuild.crashFreeSessions) of \(currentBuild.totalSessions) sessions)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, 8)
        }
    }

    private var crashFreeMetricTile: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(snapshot.formattedCrashFreePercentage)
                .font(.system(size: heroMetricSize, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(crashFreeColor)
            Text("Crash-free sessions")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Crash-free sessions")
        .accessibilityValue(
            snapshot.totalSessions > 0
                ? "\(snapshot.formattedCrashFreePercentage), \(snapshot.crashFreeSessions) of \(snapshot.totalSessions) sessions"
                : "No sessions recorded yet"
        )
    }

    private var sessionBreakdownGrid: some View {
        HStack(spacing: 18) {
            statColumn(title: "Total Sessions", value: "\(snapshot.totalSessions)")
            statColumn(title: "Crash-Free", value: "\(snapshot.crashFreeSessions)")
            statColumn(title: "Unclean / Crashed", value: "\(snapshot.crashedSessions)")
        }
    }

    private func statColumn(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.title3.weight(.semibold))
                .monospacedDigit()
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }

    @ViewBuilder
    private var betaTargetPill: some View {
        if let meets = snapshot.meetsBetaTarget {
            let tint: Color = meets ? .green : .orange
            HStack(spacing: 5) {
                Image(systemName: meets ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)
                Text(meets ? "≥ 99.5% target met" : "Below 99.5% target")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(tint.opacity(0.14), in: Capsule())
            .overlay(Capsule().strokeBorder(tint.opacity(0.35), lineWidth: 1))
            .accessibilityElement(children: .combine)
        } else {
            Text("Target ≥ 99.5%")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.secondary.opacity(0.1), in: Capsule())
        }
    }

    private var crashFreeColor: Color {
        guard let meets = snapshot.meetsBetaTarget else { return .secondary }
        return meets ? .green : .orange
    }

    // MARK: - 3. Per-Feature Usage Card

    private var featureUsageCard: some View {
        CardSection(title: "Anonymous Per-Feature Usage", systemImage: "chart.bar.xaxis") {
            VStack(alignment: .leading, spacing: 0) {
                let rows = snapshot.rankedFeatures
                let maxCount = max(rows.first?.count ?? 0, 1)
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    if index > 0 { Divider() }
                    featureRow(row, maxCount: maxCount)
                }
            }
        }
    }

    private func featureRow(_ row: RankedFeatureUsage, maxCount: Int) -> some View {
        let shareText = snapshot.totalFeatureUses > 0
            ? String(format: "%.1f%%", row.sharePercentage)
            : "0.0%"
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: row.feature.icon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(row.count > 0 ? Color.accentColor : .secondary)
                    .frame(width: 20)
                    .accessibilityHidden(true)

                Text(row.feature.title)
                    .font(.body.weight(row.count > 0 ? .medium : .regular))
                    .foregroundStyle(row.count > 0 ? .primary : .secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer()

                Text("\(row.count)")
                    .font(.body.monospacedDigit().weight(.semibold))
                    .foregroundStyle(row.count > 0 ? .primary : .secondary)

                Text(shareText)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 44, alignment: .trailing)
            }

            if row.count > 0 {
                GeometryReader { proxy in
                    let fraction = min(1.0, max(0.04, CGFloat(row.count) / CGFloat(maxCount)))
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.primary.opacity(0.07))
                        Capsule()
                            .fill(Color.accentColor.opacity(0.75))
                            .frame(width: proxy.size.width * fraction)
                    }
                }
                .frame(height: barHeight)
                .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 9)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.feature.title)
        .accessibilityValue("\(row.count) uses, \(shareText) of total")
    }

    // MARK: - 4. Recent Crash Diagnostics Card

    private var recentCrashesCard: some View {
        CardSection(title: "Recent Sanitized Crash Diagnostics", systemImage: "ladybug.fill") {
            if snapshot.recentCrashes.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundStyle(.green)
                        .accessibilityHidden(true)
                    Text(
                        isOptedIn
                            ? "No crashes recorded on this Mac while opt-in reporting was enabled."
                            : "No crashes recorded. Turn on opt-in reporting above to inspect unclean exits and sanitized crash traces."
                    )
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 8)
                .accessibilityElement(children: .combine)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(snapshot.recentCrashes.prefix(5).enumerated()), id: \.element.id) { index, crash in
                        if index > 0 { Divider() }
                        VStack(alignment: .leading, spacing: 4) {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(crash.signalOrException)
                                        .font(.subheadline.weight(.semibold))
                                    Spacer()
                                    Text(crash.occurredAt.formatted(date: .abbreviated, time: .shortened))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Text("\(crash.appVersion) · \(crash.terminationReason)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .accessibilityElement(children: .combine)

                            if !crash.topFrames.isEmpty {
                                Text(crash.topFrames.prefix(4).joined(separator: "\n"))
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                                    .padding(6)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(
                                        Color(NSColor.textBackgroundColor),
                                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    )
                                    .accessibilityLabel("Sanitized stack frames for \(crash.signalOrException)")
                            }
                        }
                        .padding(.vertical, 8)
                    }
                }
            }
        }
    }

    // MARK: - State & Actions

    private var currentEnvironment: ProblemReportEnvironment {
        ProblemReportEnvironment.current(settings: settings)
    }

    private func reloadState(using providedSnapshot: CrashAndUsageSnapshot?) {
        let latestEnabled = store.isEnabled
        if isOptedIn != latestEnabled {
            isOptedIn = latestEnabled
        }
        snapshot = providedSnapshot ?? store.snapshot()
        hasTelemetryFile = FileManager.default.fileExists(atPath: store.fileURL.path)
        rebuildPayload()
    }

    private func rebuildPayload() {
        payload = TelemetryReportBuilder.build(
            snapshot: snapshot,
            environment: currentEnvironment
        )
    }

    private func openGitHubReport() {
        store.recordFeature(.problemReport)
        NSWorkspace.shared.open(payload.issueURL)
    }

    private func copyReportToClipboard() {
        store.recordFeature(.problemReport)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(payload.clipboardMarkdown, forType: .string)

        copiedToClipboard = true
        AccessibilityNotification.Announcement("Copied health summary to clipboard").post()

        copyResetTask?.cancel()
        copyResetTask = Task {
            do {
                try await Task.sleep(for: .seconds(2))
                copiedToClipboard = false
            } catch {}
        }
    }
}
