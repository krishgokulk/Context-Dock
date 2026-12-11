// ReceiptsHistorySettingsPage.swift
// Context-Dock
//
// B5 (#38): Settings ▸ Receipts & History — what DoraX did today (and earlier), backed
// directly by `TaskRunStore` and `DoraXActionReceipt`.

import AppKit
import SwiftUI

struct ReceiptsHistorySettingsPage: View {
    private static let initialPageSize = 20
    private static let autoExpandedTodayLimit = 3

    @State private var rawRuns: [TaskRunStore.Run] = []
    @State private var filterScope: ReceiptsHistoryFilterScope = .all
    @State private var searchQuery = ""
    @State private var expandedRunIDs: Set<UUID> = []
    @State private var collapsedRunIDs: Set<UUID> = []
    @State private var revealedPrivateReceiptKeys: Set<String> = []
    @State private var expandedObservationKeys: Set<String> = []
    @State private var visibleTodayLimit = Self.initialPageSize
    @State private var visibleEarlierLimit = Self.initialPageSize
    @State private var now = Date()

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var snapshot: ReceiptsHistorySnapshot {
        ReceiptsHistoryPresentation.buildSnapshot(
            from: rawRuns,
            filter: filterScope,
            query: searchQuery,
            now: now
        )
    }

    private var trimmedQuery: String {
        searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                todaySummaryCard
                controlsCard
                runsContent
            }
            .padding(28)
        }
        .onAppear {
            reload(fromDisk: true)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            reload(fromDisk: true)
        }
        .onChange(of: filterScope) { _, _ in
            visibleTodayLimit = Self.initialPageSize
            visibleEarlierLimit = Self.initialPageSize
        }
    }

    // MARK: - Today Summary Card

    private var todaySummaryCard: some View {
        let summary = snapshot.todaySummary
        return CardSection(title: "What DoraX Did Today", systemImage: "checklist.checked") {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(summary.runCount == 0
                             ? "No actions recorded today yet"
                             : "\(summary.runCount) run\(summary.runCount == 1 ? "" : "s") recorded today")
                            .font(.body.weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                        Text("Every action comes from local TaskRunStore receipts. Nothing leaves your Mac to build this view.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)

                    Spacer(minLength: 8)

                    Button {
                        reload(fromDisk: true)
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityLabel("Refresh receipts and history")

                    Button {
                        NSWorkspace.shared.open(TaskRunStore.shared.directory)
                    } label: {
                        Label("Open Folder", systemImage: "folder")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityLabel("Open task runs folder in Finder")
                }

                HStack(spacing: 10) {
                    metricPill(
                        title: "Today's Runs",
                        value: summary.runCount,
                        icon: "bolt.circle.fill",
                        tint: .blue
                    )
                    metricPill(
                        title: "Actions",
                        value: summary.actionReceiptCount,
                        icon: "terminal.fill",
                        tint: .teal
                    )
                    metricPill(
                        title: "Verified",
                        value: summary.verifiedCount,
                        icon: "checkmark.seal.fill",
                        tint: .green
                    )
                    metricPill(
                        title: "Failed",
                        value: summary.failedCount,
                        icon: "exclamationmark.octagon.fill",
                        tint: summary.failedCount > 0 ? .red : .secondary
                    )
                }
            }
            .padding(.vertical, 12)
        }
    }

    private func metricPill(title: String, value: Int, icon: String, tint: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("\(value)")
                    .font(.system(.subheadline, design: .rounded).weight(.bold))
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title): \(value)")
    }

    // MARK: - Filter & Search Controls

    private var controlsCard: some View {
        CardSection(title: "Filter & Search", systemImage: "line.3.horizontal.decrease.circle") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Picker("Filter runs", selection: $filterScope) {
                        ForEach(ReceiptsHistoryFilterScope.allCases) { scope in
                            Text(scope.title).tag(scope)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .accessibilityLabel("Filter runs by status or date")
                    .frame(maxWidth: 320)

                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)

                        TextField("Filter receipts, commands, providers, or status…", text: $searchQuery)
                            .textFieldStyle(.plain)
                            .font(.footnote)
                            .accessibilityLabel("Filter receipts and runs")

                        if !searchQuery.isEmpty {
                            Button("Clear receipt filter", systemImage: "xmark.circle.fill") {
                                searchQuery = ""
                            }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                            .help("Clear receipt filter")
                        }
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
            }
            .padding(.vertical, 10)
        }
    }

    // MARK: - Runs Sections (Today vs Earlier)

    @ViewBuilder
    private var runsContent: some View {
        let current = snapshot
        if current.totalVisibleCount == 0 {
            CardSection(title: "History", systemImage: "clock.arrow.circlepath") {
                Text("No recorded DoraX task runs yet. Run a command or capability in Corner or General Chat to see its receipt here.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 12)
            }
        } else if current.isEmpty {
            CardSection(title: "History", systemImage: "clock.arrow.circlepath") {
                VStack(alignment: .leading, spacing: 8) {
                    Text(emptyFilterMessage)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if filterScope != .all || !trimmedQuery.isEmpty {
                        Button("Reset Filters") {
                            filterScope = .all
                            searchQuery = ""
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
                .padding(.vertical, 12)
            }
        } else {
            if !current.todayRuns.isEmpty {
                runGroupSection(
                    title: "Today (\(current.todayRuns.count))",
                    systemImage: "sun.max.fill",
                    runs: current.todayRuns,
                    limit: visibleTodayLimit,
                    autoExpandFirstIds: Set(
                        current.todayRuns
                            .filter { !$0.receipts.isEmpty || ReceiptsHistoryPresentation.runHasFailure($0) }
                            .prefix(Self.autoExpandedTodayLimit)
                            .map(\.id)
                    ),
                    onShowMore: { visibleTodayLimit += Self.initialPageSize }
                )
            }

            if !current.earlierRuns.isEmpty {
                runGroupSection(
                    title: "Earlier (\(current.earlierRuns.count))",
                    systemImage: "clock.arrow.circlepath",
                    runs: current.earlierRuns,
                    limit: visibleEarlierLimit,
                    autoExpandFirstIds: [],
                    onShowMore: { visibleEarlierLimit += Self.initialPageSize }
                )
            }
        }
    }

    private var emptyFilterMessage: String {
        if !trimmedQuery.isEmpty {
            return "No runs or receipts match “\(trimmedQuery)” under \(filterScope.title)."
        }
        switch filterScope {
        case .today:
            return "No DoraX runs recorded today yet. Switch to All to inspect earlier runs."
        case .withReceipts:
            return "No runs with action receipts match the current filter."
        case .failed:
            return "No failed or interrupted runs found."
        case .all:
            return "No recorded runs found."
        }
    }

    private func runGroupSection(
        title: String,
        systemImage: String,
        runs: [TaskRunStore.Run],
        limit: Int,
        autoExpandFirstIds: Set<UUID>,
        onShowMore: @escaping () -> Void
    ) -> some View {
        let effectiveLimit = trimmedQuery.isEmpty ? limit : max(limit, 50)
        let visibleRuns = Array(runs.prefix(effectiveLimit))
        let remaining = max(0, runs.count - visibleRuns.count)

        return CardSection(title: title, systemImage: systemImage) {
            VStack(spacing: 8) {
                ForEach(visibleRuns) { run in
                    runCard(
                        run,
                        defaultExpanded: autoExpandFirstIds.contains(run.id)
                    )
                }

                if remaining > 0 {
                    Button {
                        onShowMore()
                    } label: {
                        Text("Show more (\(remaining) remaining)…")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Color.accentColor)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 10)
        }
    }

    // MARK: - Individual Run Card & Receipts

    private func isRunExpanded(_ id: UUID, defaultExpanded: Bool) -> Bool {
        if !trimmedQuery.isEmpty { return true }
        if collapsedRunIDs.contains(id) { return false }
        if expandedRunIDs.contains(id) { return true }
        return defaultExpanded
    }

    private func toggleRun(_ id: UUID, currentlyExpanded: Bool) {
        if currentlyExpanded {
            expandedRunIDs.remove(id)
            collapsedRunIDs.insert(id)
        } else {
            collapsedRunIDs.remove(id)
            expandedRunIDs.insert(id)
        }
    }

    private func runCard(_ run: TaskRunStore.Run, defaultExpanded: Bool) -> some View {
        let expanded = isRunExpanded(run.id, defaultExpanded: defaultExpanded)
        let title = ReceiptsHistoryPresentation.displayTitle(for: run)
        let statusText = ReceiptsHistoryPresentation.statusLabel(for: run)
        let statusIcon = ReceiptsHistoryPresentation.statusIcon(for: run)
        let statusColor = runStatusColor(for: run)
        let verification = ReceiptsHistoryPresentation.runVerification(for: run)
        let providerInfo = ReceiptsHistoryPresentation.providerSummary(for: run.provider)
        let timestamp = ReceiptsHistoryPresentation.formatTimestamp(run.createdAt, now: now)

        return VStack(alignment: .leading, spacing: 0) {
            Button {
                if reduceMotion {
                    toggleRun(run.id, currentlyExpanded: expanded)
                } else {
                    withAnimation(.snappy(duration: 0.18)) {
                        toggleRun(run.id, currentlyExpanded: expanded)
                    }
                }
            } label: {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 12)
                        .padding(.top, 3)
                        .accessibilityHidden(true)

                    Image(systemName: statusIcon)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(statusColor)
                        .padding(.top, 1)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 5) {
                        Text(title)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)

                        HStack(spacing: 6) {
                            badgePill(
                                label: statusText,
                                icon: nil,
                                tint: statusColor
                            )

                            if !run.receipts.isEmpty {
                                badgePill(
                                    label: verification.label,
                                    icon: verification.systemImage,
                                    tint: runVerificationColor(verification)
                                )
                            }

                            badgePill(
                                label: "\(run.receipts.count) receipt\(run.receipts.count == 1 ? "" : "s")",
                                icon: nil,
                                tint: .secondary
                            )

                            badgePill(
                                label: "\(providerInfo.displayName) · \(providerInfo.isLocal ? "Local" : "Cloud")",
                                icon: providerInfo.isLocal ? "lock.laptopcomputer" : "cloud",
                                tint: providerInfo.isLocal ? .green : .blue
                            )
                        }
                    }

                    Spacer(minLength: 8)

                    Text(timestamp)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.top, 2)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(ReceiptsHistoryAccessibility.runHeaderLabel(
                title: title,
                status: statusText,
                verification: verification.label,
                receiptCount: run.receipts.count,
                timestamp: timestamp,
                providerName: providerInfo.displayName,
                isLocal: providerInfo.isLocal
            ))
            .accessibilityValue(ReceiptsHistoryAccessibility.runHeaderValue(isExpanded: expanded))
            .accessibilityHint(ReceiptsHistoryAccessibility.runHeaderHint(isExpanded: expanded))
            .accessibilityAddTraits([.isButton, .isHeader])

            if expanded {
                Divider()
                VStack(alignment: .leading, spacing: 0) {
                    if let failure = run.failure, !failure.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        failureBanner(text: ReceiptsHistoryPresentation.scrubSecrets(failure))
                        if !run.receipts.isEmpty || !run.failures.isEmpty {
                            Divider()
                        }
                    }

                    if !run.failures.isEmpty {
                        ForEach(Array(run.failures.enumerated()), id: \.offset) { index, event in
                            if index > 0 { Divider() }
                            classifiedFailureRow(event)
                        }
                        if !run.receipts.isEmpty {
                            Divider()
                        }
                    }

                    if run.receipts.isEmpty {
                        Text("No tool or route receipts were recorded during this turn.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                    } else {
                        ForEach(Array(run.receipts.enumerated()), id: \.offset) { index, receipt in
                            if index > 0 { Divider() }
                            receiptRow(
                                receipt,
                                receiptKey: "\(run.id.uuidString):\(index)"
                            )
                        }
                    }
                }
            }
        }
        .background(.quaternary.opacity(0.38), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private func failureBanner(text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.red)
                .padding(.top, 2)
                .accessibilityHidden(true)
            Text(text)
                .font(.caption)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.red.opacity(0.08))
    }

    private func classifiedFailureRow(_ event: TaskRunStore.FailureEvent) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(ReceiptsHistoryPresentation.scrubSecrets(event.node))
                    .font(.system(.caption, design: .monospaced).weight(.semibold))
                badgePill(
                    label: "\(event.kind.rawValue) → \(event.policy.rawValue)",
                    icon: "wrench.and.screwdriver",
                    tint: .orange
                )
                Spacer()
                Text(ReceiptsHistoryPresentation.formatTimestamp(event.recordedAt, now: now))
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            Text(ReceiptsHistoryPresentation.scrubSecrets(event.observation))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(4)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private func receiptRow(_ receipt: DoraXActionReceipt, receiptKey: String) -> some View {
        let badge = ReceiptsHistoryPresentation.badge(for: receipt)
        let badgeTint = receiptBadgeColor(badge)
        let isPrivate = ReceiptsHistoryPresentation.isPrivateReadReceipt(receipt)
        let isWithheld = ReceiptsHistoryPresentation.isWithheldFromCloud(receipt)
        let isRevealed = revealedPrivateReceiptKeys.contains(receiptKey)
        let visibleText = ReceiptsHistoryPresentation.visibleObservation(
            for: receipt,
            isRevealed: isRevealed
        )
        let isLongText = visibleText.count > 280 || visibleText.filter(\.isNewline).count >= 4
        let isExpandedText = expandedObservationKeys.contains(receiptKey)
        let commandText = ReceiptsHistoryPresentation.scrubSecrets(receipt.command)
        let timestamp = ReceiptsHistoryPresentation.formatTimestamp(receipt.recordedAt, now: now)

        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: receipt.isVerification ? "magnifyingglass.circle.fill" : "terminal")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(badgeTint)
                    .accessibilityHidden(true)

                Text(commandText)
                    .font(.system(.caption, design: .monospaced).weight(.medium))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)

                Spacer(minLength: 8)

                if isWithheld {
                    badgePill(
                        label: "Withheld from cloud",
                        icon: "hand.raised.fill",
                        tint: .orange
                    )
                } else if isPrivate {
                    badgePill(
                        label: "Private local read",
                        icon: "lock.fill",
                        tint: .purple
                    )
                }

                badgePill(
                    label: badge.label,
                    icon: badge.systemImage,
                    tint: badgeTint
                )

                Text(timestamp)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(ReceiptsHistoryAccessibility.receiptSummaryLabel(
                command: commandText,
                badgeLabel: badge.label,
                timestamp: timestamp,
                isWithheld: isWithheld
            ))

            Text(visibleText)
                .font(.caption)
                .foregroundStyle(isPrivate && !isRevealed ? .tertiary : .secondary)
                .lineLimit(isExpandedText ? nil : 4)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)

            if isPrivate || isLongText {
                HStack(spacing: 10) {
                    if isPrivate {
                        Button(isRevealed ? "Hide Output" : "Show Output") {
                            if isRevealed {
                                revealedPrivateReceiptKeys.remove(receiptKey)
                            } else {
                                revealedPrivateReceiptKeys.insert(receiptKey)
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .accessibilityLabel(
                            "\(isRevealed ? "Hide" : "Show") private output for \(commandText)"
                        )
                    }

                    if (!isPrivate || isRevealed) && isLongText {
                        Button(isExpandedText ? "Show Less" : "Show Full Output") {
                            if isExpandedText {
                                expandedObservationKeys.remove(receiptKey)
                            } else {
                                expandedObservationKeys.insert(receiptKey)
                            }
                        }
                        .buttonStyle(.borderless)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(Color.accentColor)
                        .accessibilityLabel(
                            "\(isExpandedText ? "Collapse" : "Expand") full output for \(commandText)"
                        )
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    private func badgePill(label: String, icon: String?, tint: Color) -> some View {
        HStack(spacing: 4) {
            if let icon {
                Image(systemName: icon)
                    .font(.caption2)
                    .accessibilityHidden(true)
            }
            Text(label)
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(tint.opacity(0.14), in: Capsule())
    }

    // MARK: - Colors & Reload

    private func runStatusColor(for run: TaskRunStore.Run) -> Color {
        switch run.status {
        case .completed:
            return run.receipts.contains(where: { !$0.success }) ? .orange : .green
        case .failed:
            return .red
        case .interrupted:
            return .orange
        case .running:
            return .blue
        }
    }

    private func runVerificationColor(_ verification: ReceiptsHistoryRunVerification) -> Color {
        switch verification {
        case .verified: return .green
        case .verificationFailed: return .red
        case .noIndependentReadBack, .noActions: return .secondary
        }
    }

    private func receiptBadgeColor(_ badge: ReceiptsHistoryReceiptBadge) -> Color {
        switch badge {
        case .verified: return .green
        case .verificationFailed, .actionFailed: return .red
        case .actionSucceeded: return .teal
        }
    }

    private func reload(fromDisk: Bool) {
        now = Date()
        rawRuns = TaskRunStore.shared.allRuns(reloadingFromDisk: fromDisk)
    }
}
