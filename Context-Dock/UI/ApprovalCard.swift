// ApprovalCard.swift
// Context-Dock
//
// One card for every kind of approval.
//
// Three inboxes meant three cards, drawn separately in each surface that remembered to
// draw them: a command card in the dock and again in the chat window, an adapter card
// beside it, a capability card somewhere else. They asked the same question — is this
// alright? — in three visual languages, and a surface that added one usually forgot the
// others.

import SwiftUI

enum ApprovalCardAccessibility {
    static func containerLabel(for request: ApprovalRequest) -> String {
        if request.wasRestored {
            return "Restored approval request, \(request.risk.label) risk"
        }
        return "Approval request, \(request.risk.label) risk"
    }

    static func summaryLabel(for request: ApprovalRequest) -> String {
        var parts: [String] = ["\(request.risk.label) risk approval: \(request.title)"]
        if let subtitle = request.subtitle?.trimmingCharacters(in: .whitespacesAndNewlines),
           !subtitle.isEmpty
        {
            parts.append("Target: \(subtitle)")
        }
        if let claim = request.requesterClaim?.trimmingCharacters(in: .whitespacesAndNewlines),
           !claim.isEmpty
        {
            parts.append("\(ApprovalRequest.claimAttribution(for: request.kind)) “\(claim)”")
        }
        if request.wasRestored {
            parts.append("Restored from a previous session")
        }
        if request.risk == .high {
            parts.append("Warning: high-risk action")
        }
        return parts.joined(separator: ". ")
    }

    static func targetDetailsLabel(for request: ApprovalRequest) -> String? {
        guard let body = request.body?.trimmingCharacters(in: .whitespacesAndNewlines),
              !body.isEmpty
        else { return nil }
        return "Action details: \(body)"
    }

    static func approveButtonLabel(for request: ApprovalRequest) -> String {
        "\(request.approveTitle): \(request.title)"
    }

    static func approveButtonHint(for request: ApprovalRequest) -> String {
        switch request.kind {
        case .restored(let command):
            return command != nil
                ? "Re-runs this command from a previous session"
                : "Dismisses this expired approval record"
        case .command:
            return request.risk == .high
                ? "High risk. Runs this terminal command immediately"
                : "Runs this terminal command"
        case .capability, .generalAction, .adapter:
            return request.risk == .high
                ? "High risk. Executes this action immediately"
                : "Executes this requested action"
        }
    }

    static func denyButtonLabel(for request: ApprovalRequest) -> String {
        "Deny: \(request.title)"
    }

    /// Spoken when a card appears: the card arrives without moving focus, so VoiceOver
    /// users would otherwise not know a turn is blocked on them.
    static func announcement(for request: ApprovalRequest) -> String {
        "Approval required: \(request.title). \(request.risk.label) risk."
    }

    static func alwaysAllowButtonLabel(for request: ApprovalRequest) -> String {
        "Always Allow: \(request.title)"
    }

    static func messagesSummaryLabel(
        recipientName: String,
        handle: String,
        fileName: String?,
        messageBody: String,
        explanation: String
    ) -> String {
        let actionTitle: String
        if let fileName, !fileName.isEmpty {
            actionTitle = "Send File \(fileName) to \(recipientName)"
        } else {
            actionTitle = "Send Message to \(recipientName)"
        }
        var parts: [String] = ["High risk approval: \(actionTitle)"]
        let cleanHandle = handle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanHandle.isEmpty, cleanHandle != recipientName {
            parts.append("Recipient handle: \(cleanHandle)")
        }
        let cleanBody = messageBody.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanBody.isEmpty {
            parts.append("Message: \(cleanBody)")
        }
        let cleanExplanation = explanation.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanExplanation.isEmpty {
            parts.append("The assistant's reason: “\(cleanExplanation)”")
        }
        parts.append("Warning: Sends immediately upon approval. Cannot be undone. Expires after 60 seconds")
        return parts.joined(separator: ". ")
    }

    @MainActor
    static func messagesSummaryLabel(pending: AICapabilityApprovalCenter.PendingApproval) -> String {
        let rawRecipient = pending.plan.input["recipient"] ?? ""
        let resolvedName: String
        let resolvedHandle: String
        switch MessagesAutomation.resolveRecipient(rawRecipient) {
        case .resolved(let contact):
            resolvedName = contact.name
            resolvedHandle = contact.handle != contact.name ? contact.handle : ""
        case .ambiguous, .notFound:
            resolvedName = rawRecipient
            resolvedHandle = ""
        }
        let rawFilePath = pending.plan.input["filePath"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let fileName = rawFilePath.isEmpty ? nil : ApprovalCardEnrichment.fileName(at: rawFilePath)
        let bodyText = pending.plan.input["body"] ?? ""
        return messagesSummaryLabel(
            recipientName: resolvedName.isEmpty ? "Unknown recipient" : resolvedName,
            handle: resolvedHandle,
            fileName: fileName,
            messageBody: bodyText,
            explanation: pending.plan.explanation
        )
    }
}

struct ApprovalCard: View {
    private enum FocusedAction: Hashable {
        case deny
        case approve
        case alwaysAllow
    }

    /// What a surface reserves for one, when it has no request to measure.
    ///
    /// Kept as the floor rather than the answer: 96pt holds a title and two buttons, and the
    /// card that asked to create a note showed `notes.create…` — the input clipped to one
    /// line, so the one thing the user was being asked to judge was the one thing they could
    /// not read. Surfaces that reserve space should ask `height(for:)`.
    static let height: CGFloat = 96

    /// How tall this particular request needs to be, capped so a long input scrolls instead
    /// of pushing the buttons off the surface.
    static func height(for request: ApprovalRequest) -> CGFloat {
        var total: CGFloat = 64  // header + buttons + padding
        if request.subtitle?.isEmpty == false { total += 18 }
        if let claim = request.requesterClaim, !claim.isEmpty {
            total += 26 + estimatedTextHeight(claim, width: 320, lineHeight: 14, maxLines: 3)
        }
        if let body = request.body, !body.isEmpty {
            total += 16 + min(bodyMaxHeight,
                estimatedTextHeight(body, width: 300, lineHeight: 14, maxLines: 8))
        }
        return max(height, min(total, 280))
    }

    /// What a surface should reserve for whatever is actually pending on it.
    @MainActor
    static func reservedHeight(for surface: ApprovalSurface) -> CGFloat {
        guard let request = ApprovalCenter.shared.pending(for: surface) else { return height }
        return height(for: request)
    }

    /// The tallest the input preview grows before it scrolls.
    static let bodyMaxHeight: CGFloat = 132

    private static func estimatedTextHeight(
        _ text: String, width: CGFloat, lineHeight: CGFloat, maxLines: Int
    ) -> CGFloat {
        let charsPerLine = max(20, Int(width / 6.2))
        let wrapped = text.components(separatedBy: .newlines).reduce(0) { total, line in
            total + max(1, Int(ceil(Double(line.count) / Double(charsPerLine))))
        }
        return CGFloat(min(maxLines, max(1, wrapped))) * lineHeight
    }

    let request: ApprovalRequest

    @ObservedObject private var center = ApprovalCenter.shared
    @FocusState private var focusedAction: FocusedAction?

    private var messagesPending: AICapabilityApprovalCenter.PendingApproval? {
        guard case .capability(let pending) = request.kind,
              pending.capability.id == "messages.send"
        else { return nil }
        return pending
    }

    var body: some View {
        Group {
            cardBody
        }
        .onAppear { announce() }
        .onChange(of: request.id) { _, _ in announce() }
    }

    private func announce() {
        AccessibilityNotification.Announcement(
            ApprovalCardAccessibility.announcement(for: request)
        ).post()
    }

    @ViewBuilder
    private var cardBody: some View {
        if let pending = messagesPending {
            MessagesSendApprovalCard(pending: pending)
                .accessibilityElement(children: .contain)
                .accessibilityLabel(ApprovalCardAccessibility.messagesSummaryLabel(pending: pending))
                .accessibilityAction(named: "Send message") {
                    AICapabilityApprovalCenter.shared.approve()
                }
                .accessibilityAction(named: "Cancel message") {
                    AICapabilityApprovalCenter.shared.deny()
                }
                .onExitCommand {
                    AICapabilityApprovalCenter.shared.deny()
                }
        } else {
            genericCard
        }
    }

    private var genericCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: symbol)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(request.risk.tint)
                        .accessibilityHidden(true)
                    // Text styles rather than point sizes so the card follows the system
                    // text size; on macOS these resolve to the sizes the card always used.
                    Text(request.title)
                        .font(.callout.weight(.semibold))
                        .lineLimit(2)
                    Spacer(minLength: 6)
                    HStack(spacing: 3) {
                        if request.risk != .low {
                            Image(systemName: request.risk == .high
                                ? "exclamationmark.triangle.fill" : "exclamationmark.circle")
                                .font(.caption2.weight(.semibold))
                                .accessibilityHidden(true)
                        }
                        Text("\(request.risk.label) risk")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(request.risk.tint)
                }

                if let subtitle = request.subtitle {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                // Attributed, indented and quoted, because this sentence was written by whatever
                // asked — on the AI paths, the model.
                if let claim = request.requesterClaim {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(ApprovalRequest.claimAttribution(for: request.kind))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                        Text("\u{201C}\(claim)\u{201D}")
                            .font(.subheadline.italic())
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.leading, 8)
                    .overlay(alignment: .leading) {
                        Rectangle()
                            .fill(Color.primary.opacity(0.15))
                            .frame(width: 2)
                            .accessibilityHidden(true)
                    }
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(ApprovalCardAccessibility.summaryLabel(for: request))

            if let body = request.body, !body.isEmpty {
                // Scrolls rather than clips. What is being approved — the command, the note
                // body, the message text — is the whole question the card is asking.
                ScrollView(.vertical) {
                    Text(body)
                        .font(.subheadline.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel(
                            ApprovalCardAccessibility.targetDetailsLabel(for: request) ?? body
                        )
                }
                .frame(maxHeight: Self.bodyMaxHeight)
                .padding(8)
                .background(
                    Color.primary.opacity(0.06),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            HStack(spacing: 8) {
                Button("Deny") { center.deny(request) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .focused($focusedAction, equals: .deny)
                    .onKeyPress(.return) {
                        center.deny(request)
                        return .handled
                    }
                    .accessibilityLabel(ApprovalCardAccessibility.denyButtonLabel(for: request))
                    .accessibilityHint("Rejects this request without running it")
                    .accessibilityInputLabels([
                        "Deny",
                        "Cancel",
                        ApprovalCardAccessibility.denyButtonLabel(for: request),
                    ])

                Button(request.approveTitle) { center.approve(request) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .focused($focusedAction, equals: .approve)
                    .onKeyPress(.return) {
                        center.approve(request)
                        return .handled
                    }
                    .accessibilityLabel(ApprovalCardAccessibility.approveButtonLabel(for: request))
                    .accessibilityHint(ApprovalCardAccessibility.approveButtonHint(for: request))
                    .accessibilityInputLabels([
                        request.approveTitle,
                        "Approve",
                        ApprovalCardAccessibility.approveButtonLabel(for: request),
                    ])

                // Standing grants are the requester's decision to offer, not the card's.
                if let always = center.approveAlways(request) {
                    Button("Always Allow", action: always)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .focused($focusedAction, equals: .alwaysAllow)
                        .onKeyPress(.return) {
                            always()
                            return .handled
                        }
                        .accessibilityLabel(
                            ApprovalCardAccessibility.alwaysAllowButtonLabel(for: request)
                        )
                        .accessibilityHint(
                            "Approves now and remembers this permission for future turns"
                        )
                        .accessibilityInputLabels([
                            "Always Allow",
                            ApprovalCardAccessibility.alwaysAllowButtonLabel(for: request),
                        ])
                }
                Spacer(minLength: 0)
            }
            .layoutPriority(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(request.risk.tint.opacity(0.08))
        .overlay(alignment: .top) { Divider().opacity(0.4).accessibilityHidden(true) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(ApprovalCardAccessibility.containerLabel(for: request))
        .accessibilityAction(named: ApprovalCardAccessibility.approveButtonLabel(for: request)) {
            center.approve(request)
        }
        .accessibilityAction(named: ApprovalCardAccessibility.denyButtonLabel(for: request)) {
            center.deny(request)
        }
        .onExitCommand {
            center.deny(request)
        }
    }

    private var symbol: String {
        switch request.kind {
        case .command: return "terminal.fill"
        case .capability: return "checkmark.shield"
        case .generalAction: return "play.rectangle.on.rectangle"
        case .adapter: return "app.connected.to.app.below.fill"
        case .restored: return "clock.arrow.circlepath"
        }
    }
}
