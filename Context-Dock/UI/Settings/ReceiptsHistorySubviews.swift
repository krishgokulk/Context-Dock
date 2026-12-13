// ReceiptsHistorySubviews.swift
// Context-Dock
//
// Dedicated SwiftUI subviews and adaptive flow layout for `ReceiptsHistorySettingsPage`
// (`swiftui-pro` & `swiftui-accessibility-auditor` compliance: localized view invalidation,
// Dynamic Type wrapping, Voice Control input labels, and accessible hit targets).

import AppKit
import SwiftUI

struct ReceiptsBadgeFlowLayout: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var lineHeight: CGFloat = 0
        var maxUsedWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > 0 && currentX + size.width > maxWidth {
                currentX = 0
                currentY += lineHeight + lineSpacing
                lineHeight = 0
            }
            maxUsedWidth = max(maxUsedWidth, currentX + size.width)
            lineHeight = max(lineHeight, size.height)
            currentX += size.width + spacing
        }
        return CGSize(width: maxUsedWidth, height: currentY + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var currentX = bounds.minX
        var currentY = bounds.minY
        var lineHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > bounds.minX && currentX + size.width > bounds.maxX {
                currentX = bounds.minX
                currentY += lineHeight + lineSpacing
                lineHeight = 0
            }
            subview.place(
                at: CGPoint(x: currentX, y: currentY),
                anchor: .topLeading,
                proposal: ProposedViewSize(size)
            )
            lineHeight = max(lineHeight, size.height)
            currentX += size.width + spacing
        }
    }
}

struct ReceiptBadgePill: View {
    let label: String
    let icon: String?
    let tint: Color

    var body: some View {
        HStack(spacing: 4) {
            if let icon {
                Image(systemName: icon)
                    .font(.caption)
                    .accessibilityHidden(true)
            }
            Text(label)
                .font(.caption.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(tint.opacity(0.14), in: Capsule())
    }
}

struct ReceiptsTodaySummaryCard: View {
    let summary: ReceiptsHistoryTodaySummary
    let onRefresh: () -> Void
    let onOpenFolder: () -> Void

    private let metricColumns = [
        GridItem(.adaptive(minimum: 150), spacing: 10)
    ]

    var body: some View {
        CardSection(title: "What DoraX Did Today", systemImage: "checklist.checked") {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        if summary.runCount == 0 {
                            Text("No actions recorded today yet")
                                .font(.body.weight(.semibold))
                                .fixedSize(horizontal: false, vertical: true)
                        } else {
                            Text("^[\(summary.runCount) run](inflect: true) recorded today")
                                .font(.body.weight(.semibold))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Text("Every action comes from local TaskRunStore receipts. Nothing leaves your Mac to build this view.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)

                    Spacer(minLength: 8)

                    Button(action: onRefresh) {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityLabel("Refresh receipts and history")
                    .accessibilityInputLabels(["Refresh", "Refresh receipts and history"])

                    Button(action: onOpenFolder) {
                        Label("Open Folder", systemImage: "folder")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityLabel("Open Folder, task runs in Finder")
                    .accessibilityInputLabels(["Open Folder", "Open task runs folder in Finder"])
                }

                LazyVGrid(columns: metricColumns, spacing: 10) {
                    ReceiptsMetricTile(
                        title: "Today's Runs",
                        value: summary.runCount,
                        icon: "bolt.circle.fill",
                        tint: .blue
                    )
                    ReceiptsMetricTile(
                        title: "Actions",
                        value: summary.actionReceiptCount,
                        icon: "terminal.fill",
                        tint: .teal
                    )
                    ReceiptsMetricTile(
                        title: "Verified",
                        value: summary.verifiedCount,
                        icon: "checkmark.seal.fill",
                        tint: .green
                    )
                    ReceiptsMetricTile(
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
}

private struct ReceiptsMetricTile: View {
    let title: String
    let value: Int
    let icon: String
    let tint: Color

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("\(value)")
                    .font(.system(.subheadline, design: .rounded).weight(.bold))
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title): \(value)")
    }
}

struct ReceiptsRunCardView: View {
    let run: TaskRunStore.Run
    let isExpanded: Bool
    let now: Date
    let onToggleExpanded: () -> Void

    private var runStatusColor: Color {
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

    private func verificationColor(_ verification: ReceiptsHistoryRunVerification) -> Color {
        switch verification {
        case .verified: return .green
        case .verificationFailed: return .red
        case .noIndependentReadBack, .noActions: return .secondary
        }
    }

    var body: some View {
        let title = ReceiptsHistoryPresentation.displayTitle(for: run)
        let statusText = ReceiptsHistoryPresentation.statusLabel(for: run)
        let statusIcon = ReceiptsHistoryPresentation.statusIcon(for: run)
        let statusTint = runStatusColor
        let verification = ReceiptsHistoryPresentation.runVerification(for: run)
        let providerInfo = ReceiptsHistoryPresentation.providerSummary(for: run.provider)
        let timestamp = ReceiptsHistoryPresentation.formatTimestamp(run.createdAt, now: now)
        let receiptCountLabel = run.receipts.count == 1 ? "1 receipt" : "\(run.receipts.count) receipts"

        VStack(alignment: .leading, spacing: 0) {
            Button(action: onToggleExpanded) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 14)
                        .padding(.top, 3)
                        .accessibilityHidden(true)

                    Image(systemName: statusIcon)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(statusTint)
                        .padding(.top, 1)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(title)
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)

                            Spacer(minLength: 8)

                            Text(timestamp)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }

                        ReceiptsBadgeFlowLayout(spacing: 6, lineSpacing: 5) {
                            ReceiptBadgePill(
                                label: statusText,
                                icon: nil,
                                tint: statusTint
                            )

                            if !run.receipts.isEmpty {
                                ReceiptBadgePill(
                                    label: verification.label,
                                    icon: verification.systemImage,
                                    tint: verificationColor(verification)
                                )
                            }

                            ReceiptBadgePill(
                                label: receiptCountLabel,
                                icon: nil,
                                tint: .secondary
                            )

                            ReceiptBadgePill(
                                label: "\(providerInfo.displayName) · \(providerInfo.isLocal ? "Local" : "Cloud")",
                                icon: providerInfo.isLocal ? "lock.laptopcomputer" : "cloud",
                                tint: providerInfo.isLocal ? .green : .blue
                            )
                        }
                    }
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
            .accessibilityInputLabels([title])
            .accessibilityValue(ReceiptsHistoryAccessibility.runHeaderValue(isExpanded: isExpanded))
            .accessibilityHint(ReceiptsHistoryAccessibility.runHeaderHint(isExpanded: isExpanded))
            .accessibilityAddTraits(.isHeader)

            if isExpanded {
                Divider()
                VStack(alignment: .leading, spacing: 0) {
                    if let failure = run.failure, !failure.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        ReceiptsFailureBanner(text: ReceiptsHistoryPresentation.scrubSecrets(failure))
                        if !run.receipts.isEmpty || !run.failures.isEmpty {
                            Divider()
                        }
                    }

                    if !run.failures.isEmpty {
                        ForEach(run.failures.indices, id: \.self) { index in
                            if index > 0 { Divider() }
                            ReceiptsClassifiedFailureRow(event: run.failures[index], now: now)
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
                        ForEach(run.receipts.enumerated(), id: \.element.id) { index, receipt in
                            if index > 0 { Divider() }
                            ReceiptRowView(receipt: receipt, now: now)
                        }
                    }
                }
            }
        }
        .background(.quaternary.opacity(0.38), in: RoundedRectangle(cornerRadius: 9))
    }
}

private struct ReceiptsFailureBanner: View {
    let text: String

    var body: some View {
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
}

private struct ReceiptsClassifiedFailureRow: View {
    let event: TaskRunStore.FailureEvent
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ReceiptsBadgeFlowLayout(spacing: 8, lineSpacing: 4) {
                Text(ReceiptsHistoryPresentation.scrubSecrets(event.node))
                    .font(.system(.caption, design: .monospaced).weight(.semibold))
                ReceiptBadgePill(
                    label: "\(event.kind.rawValue) → \(event.policy.rawValue)",
                    icon: "wrench.and.screwdriver",
                    tint: .orange
                )
                Text(ReceiptsHistoryPresentation.formatTimestamp(event.recordedAt, now: now))
                    .font(.system(.caption, design: .monospaced))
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
}

struct ReceiptRowView: View {
    let receipt: DoraXActionReceipt
    let now: Date

    @State private var isPrivateRevealed = false
    @State private var isObservationExpanded = false

    private func badgeColor(_ badge: ReceiptsHistoryReceiptBadge) -> Color {
        switch badge {
        case .verified: return .green
        case .verificationFailed, .actionFailed: return .red
        case .actionSucceeded: return .teal
        }
    }

    var body: some View {
        let badge = ReceiptsHistoryPresentation.badge(for: receipt)
        let badgeTint = badgeColor(badge)
        let isPrivate = ReceiptsHistoryPresentation.isPrivateReadReceipt(receipt)
        let isWithheld = ReceiptsHistoryPresentation.isWithheldFromCloud(receipt)
        let visibleText = ReceiptsHistoryPresentation.visibleObservation(
            for: receipt,
            isRevealed: isPrivateRevealed
        )
        let isLongText = visibleText.count > 280 || visibleText.count(where: \.isNewline) >= 4
        let commandText = ReceiptsHistoryPresentation.scrubSecrets(receipt.command)
        let timestamp = ReceiptsHistoryPresentation.formatTimestamp(receipt.recordedAt, now: now)

        VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: receipt.isVerification ? "magnifyingglass.circle.fill" : "terminal")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(badgeTint)
                        .padding(.top, 2)
                        .accessibilityHidden(true)

                    Text(commandText)
                        .font(.system(.caption, design: .monospaced).weight(.medium))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)

                    Spacer(minLength: 8)

                    Text(timestamp)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                }

                ReceiptsBadgeFlowLayout(spacing: 6, lineSpacing: 4) {
                    ReceiptBadgePill(
                        label: badge.label,
                        icon: badge.systemImage,
                        tint: badgeTint
                    )

                    if isWithheld {
                        ReceiptBadgePill(
                            label: "Withheld from cloud",
                            icon: "hand.raised.fill",
                            tint: .orange
                        )
                    } else if isPrivate {
                        ReceiptBadgePill(
                            label: "Private local read",
                            icon: "lock.fill",
                            tint: .purple
                        )
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(ReceiptsHistoryAccessibility.receiptSummaryLabel(
                command: commandText,
                badgeLabel: badge.label,
                timestamp: timestamp,
                isWithheld: isWithheld,
                isPrivate: isPrivate
            ))

            Text(visibleText)
                .font(.caption)
                .italic(isPrivate && !isPrivateRevealed)
                .foregroundStyle(.secondary)
                .lineLimit(isObservationExpanded ? nil : 4)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)

            if isPrivate || isLongText {
                HStack(spacing: 10) {
                    if isPrivate {
                        let revealTitle = isPrivateRevealed ? "Hide Output" : "Show Output"
                        Button(revealTitle) {
                            isPrivateRevealed.toggle()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .accessibilityLabel("\(revealTitle), private output for \(commandText)")
                        .accessibilityInputLabels([revealTitle, "\(revealTitle) for \(commandText)"])
                    }

                    if (!isPrivate || isPrivateRevealed) && isLongText {
                        let expandTitle = isObservationExpanded ? "Show Less" : "Show Full Output"
                        Button(expandTitle) {
                            isObservationExpanded.toggle()
                        }
                        .buttonStyle(.borderless)
                        .controlSize(.small)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Color.accentColor)
                        .padding(.vertical, 4)
                        .contentShape(.rect)
                        .accessibilityLabel("\(expandTitle) for \(commandText)")
                        .accessibilityInputLabels([expandTitle, "\(expandTitle) for \(commandText)"])
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}
