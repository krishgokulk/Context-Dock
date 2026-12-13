// FeedbackPreviewCard.swift
// Context-Dock
//
// B6 (#39): Transparent live preview ("What will be sent") and primary one-click action bar
// for "Report a problem". Displays the exact title and markdown body encoded into `payload.issueURL`.

import SwiftUI

struct FeedbackPreviewCard: View {
    let payload: ProblemReportPayload
    let copiedToClipboard: Bool
    let onOpenGitHubIssue: () -> Void
    let onCopyReport: () -> Void

    var body: some View {
        CardSection(title: "What will be sent", systemImage: "eye.fill") {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Opens prefilled in your browser on github.com/krishgokulk/Context-Dock. DoraX sends nothing in the background — you review and submit on GitHub.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    FeedbackInclusionBadges(payload: payload)
                }

                VStack(alignment: .leading, spacing: 4) {
                    LabeledContent("Issue Title") {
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
                    .frame(minHeight: 112, maxHeight: 220)
                    .background(
                        Color(NSColor.textBackgroundColor),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.1), lineWidth: 1)
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Report payload preview")
                }

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        actionButtons
                        Spacer(minLength: 0)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        actionButtons
                    }
                }
            }
            .padding(.vertical, 6)
        }
    }

    @ViewBuilder
    private var actionButtons: some View {
        Button(action: onOpenGitHubIssue) {
            Label("Report Problem on GitHub", systemImage: "arrow.up.forward.square")
        }
        .buttonStyle(.borderedProminent)
        .accessibilityHint("Opens a prefilled GitHub issue in your browser with the exact text shown above.")

        Button(action: onCopyReport) {
            Label(
                copiedToClipboard ? "Copied Report" : "Copy Report",
                systemImage: copiedToClipboard ? "checkmark" : "doc.on.doc"
            )
        }
        .buttonStyle(.bordered)
        .accessibilityInputLabels(["Copy Report"])
        .accessibilityHint("Copies the exact report title and body shown above to the clipboard.")
    }
}

private struct FeedbackInclusionBadges: View {
    let payload: ProblemReportPayload

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                badgeItems
            }
            VStack(alignment: .leading, spacing: 6) {
                badgeItems
            }
        }
        .padding(.top, 4)
    }

    @ViewBuilder
    private var badgeItems: some View {
        FeedbackPillBadge(
            icon: "checkmark.circle.fill",
            text: "Version & macOS included",
            tint: .blue
        )
        if payload.includedTurnLogLineCount > 0 {
            FeedbackPillBadge(
                icon: "doc.text.magnifyingglass",
                text: "^[\(payload.includedTurnLogLineCount) turn-log line](inflect: true) attached",
                tint: .orange
            )
        } else {
            FeedbackPillBadge(
                icon: "lock.fill",
                text: "Turn log not attached",
                tint: .secondary
            )
        }
        if payload.wasTrimmedToFitURL {
            FeedbackPillBadge(
                icon: "scissors",
                text: "Trimmed to fit GitHub URL",
                tint: .orange
            )
        }
        FeedbackPillBadge(
            icon: "shield.lefthalf.filled",
            text: "Tokens & home paths redacted",
            tint: .green
        )
    }
}

private struct FeedbackPillBadge: View {
    let icon: String
    let text: LocalizedStringKey
    let tint: Color

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.caption2.weight(.semibold))
                .accessibilityHidden(true)
            Text(text)
                .font(.caption2.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(tint.opacity(0.12), in: Capsule())
        .accessibilityElement(children: .combine)
    }
}
