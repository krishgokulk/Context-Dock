// CrashUsagePreviewCard.swift
// Context-Dock
//
// B8 (#41): Verbatim "What will be sent" preview and pinned one-click action bar for opt-in
// crash reporting and anonymous per-feature usage counts.

import SwiftUI

struct CrashUsagePreviewCard: View {
    let payload: TelemetryReportPayload
    let snapshot: CrashAndUsageSnapshot

    var body: some View {
        CardSection(title: "What will be sent", systemImage: "eye.fill") {
            VStack(alignment: .leading, spacing: 10) {
                CrashUsageInclusionBadges(payload: payload, snapshot: snapshot)

                VStack(alignment: .leading, spacing: 4) {
                    LabeledContent("Report Title") {
                        Text(payload.title)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                    ScrollView {
                        Text(payload.body)
                            .font(.caption.monospaced())
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                    }
                    .focusable()
                    .frame(minHeight: 120, maxHeight: 220)
                    .background(
                        Color(NSColor.textBackgroundColor),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.1), lineWidth: 1)
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Crash and usage report payload preview")
                }
            }
            .padding(.vertical, 6)
        }
    }
}

struct CrashUsageActionFooterBar: View {
    let isOptedIn: Bool
    let hasRecordedData: Bool
    let copiedToClipboard: Bool
    let onOpenGitHubReport: () -> Void
    let onCopyReport: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    disclosureNotice
                    Spacer(minLength: 12)
                    buttonsRow
                }
                VStack(alignment: .leading, spacing: 8) {
                    disclosureNotice
                    HStack(spacing: 10) {
                        buttonsRow
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
            .background(.bar)
        }
    }

    private var disclosureNotice: some View {
        Text(
            isOptedIn
                ? "Nothing leaves your Mac automatically — opens prefilled on GitHub only when you click Share."
                : "Opt-in reporting is off — enable it above to record crash-free rate and anonymous feature counts."
        )
        .font(.footnote)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var buttonsRow: some View {
        Button(action: onCopyReport) {
            Label(
                copiedToClipboard ? "Copied Summary" : "Copy Health Summary",
                systemImage: copiedToClipboard ? "checkmark" : "doc.on.doc"
            )
        }
        .buttonStyle(.bordered)
        .disabled(!isOptedIn && !hasRecordedData)
        .accessibilityInputLabels(["Copy Health Summary", "Copy Summary"])
        .accessibilityHint("Copies the exact crash-free and anonymous usage report shown in What will be sent.")

        Button(action: onOpenGitHubReport) {
            Label("Share Health Report on GitHub", systemImage: "arrow.up.forward.square")
        }
        .buttonStyle(.borderedProminent)
        .disabled(!isOptedIn && !hasRecordedData)
        .accessibilityInputLabels(["Share Health Report on GitHub", "Share Health Report"])
        .accessibilityHint("Opens a prefilled GitHub telemetry issue in your browser with the exact text shown in What will be sent.")
    }
}

private struct CrashUsageInclusionBadges: View {
    let payload: TelemetryReportPayload
    let snapshot: CrashAndUsageSnapshot

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                badgeItems
            }
            VStack(alignment: .leading, spacing: 6) {
                badgeItems
            }
        }
    }

    @ViewBuilder
    private var badgeItems: some View {
        TelemetryPillBadge(
            icon: "waveform.path.ecg",
            text: "Crash-free \(snapshot.formattedCrashFreePercentage)",
            tint: .blue
        )
        TelemetryPillBadge(
            icon: "chart.bar.fill",
            text: "^[\(snapshot.totalFeatureUses) feature use](inflect: true)",
            tint: .indigo
        )
        if payload.includedCrashCount > 0 {
            TelemetryPillBadge(
                icon: "exclamationmark.triangle.fill",
                text: "^[\(payload.includedCrashCount) sanitized crash](inflect: true)",
                tint: .orange
            )
        }
        if payload.wasTrimmedToFitURL {
            TelemetryPillBadge(
                icon: "scissors",
                text: "Trimmed to fit GitHub URL",
                tint: .orange
            )
        }
        TelemetryPillBadge(
            icon: "shield.lefthalf.filled",
            text: "No prompts, paths, or app names",
            tint: .green
        )
    }
}

private struct TelemetryPillBadge: View {
    let icon: String
    let text: LocalizedStringKey
    let tint: Color

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(text)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(tint.opacity(0.14), in: Capsule())
        .overlay(Capsule().strokeBorder(tint.opacity(0.35), lineWidth: 1))
        .accessibilityElement(children: .combine)
    }
}
