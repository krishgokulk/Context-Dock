import SwiftUI

@MainActor
struct CornerGeneralChatSnapshot {
    let draft: String
    let attachmentNames: [String]
    let slashApps: [ChatAppEntry]

    init(model: GeneralChatWindowModel) {
        draft = model.input
        attachmentNames = model.attachments.map(\.lastPathComponent)
        slashApps = ChatSlashAppPicker.matches(for: model.input)
    }

    @discardableResult
    static func pickLeadingSlashApp(in model: GeneralChatWindowModel) -> Bool {
        ChatSlashAppPicker.pickLeadingMatch(text: &model.input) { match in
            model.attachApp(match.name)
        }
    }
}

enum CornerGeneralChatMetrics {
    /// The composer row, matched to the Context Dock field deliberately. The two modes are
    /// one surface: a General composer that stands at another height makes the switch
    /// between them look like the window changed rather than the scope. That field moved to
    /// Global's bar height on 2026-09-25 and this row kept the old one (owner 2026-09-26:
    /// "general chat looks different").
    static var composerRowHeight: CGFloat { AppChatPromptMetrics.fieldHeight(global: true) }
    static var attachmentRowHeight: CGFloat { AppChatPromptMetrics.attachmentTileRowHeight }
    static let dividerHeight: CGFloat = 1
    /// Nothing typed, nothing said: the row on its own, exactly as App mode rests.
    static var compactHeight: CGFloat { composerRowHeight }
    /// The composer row with its text wrapped over `lines` lines — Global's and an app's
    /// field follow the same rule from the same height (`DockFieldLines`).
    static func rowHeight(lines: Int) -> CGFloat {
        DockFieldLines.fieldHeight(base: composerRowHeight, lines: lines)
    }
    static let maximumHeight: CGFloat = 620
    /// What one exchange is worth. Named because App mode reads it too: the two modes are
    /// one surface and have to grow at the same rate, or the same conversation gets more
    /// room in one scope than the other.
    static let perMessageHeight: CGFloat = 90
    /// The transcript's own room before any messages are counted.
    static let transcriptBaseHeight: CGFloat = 220
    /// One live step: the row plus the spacing under it. Counted while a turn runs so the
    /// steps have somewhere to appear — a card sized for a single status line shows the
    /// work as a scrollbar instead of as progress.
    static let liveStepHeight: CGFloat = 22
    /// Past this the turn is long enough that the steps scroll rather than grow the card
    /// over the user's work.
    static let maximumCountedLiveSteps = 4

    /// The composer card: the row, attachments, and the `/` picker when one is open.
    static func composerHeight(
        hasAttachments: Bool, slashMatchCount: Int = 0, hasApproval: Bool = false,
        lines: Int = 1, isExpanded: Bool = false
    ) -> CGFloat {
        // A long prompt grows the row upward, to three lines (#189).
        var result = rowHeight(lines: lines)
        if hasApproval {
            result += ApprovalCard.reservedHeight(for: .corner) + dividerHeight
        }
        if slashMatchCount > 0 {
            result += ChatSlashAppList.height(for: slashMatchCount) + dividerHeight
        }
        if hasAttachments { result += attachmentRowHeight }
        if isExpanded { result += 22 }
        return result
    }

    /// The card above the field: the conversation, the start screen, or the `/` picker.
    /// Zero when there is nothing to put there, and then no gap is spent either.
    static func boardHeight(
        messageCount: Int,
        isSending: Bool,
        showsStarter: Bool = false,
        starterCount: Int = 0,
        starterHasConnections: Bool = false,
        liveStepCount: Int = 0,
        clarificationOptionCount: Int = 0
    ) -> CGFloat {
        if messageCount > 0 || isSending {
            let steps = isSending
                ? CGFloat(min(liveStepCount, maximumCountedLiveSteps)) * liveStepHeight
                : 0
            let clarification = clarificationOptionCount > 0
                ? ChatClarificationCard.height(for: clarificationOptionCount)
                : 0
            return min(
                maximumHeight - compactHeight - CornerDockLayout.gap,
                transcriptBaseHeight - composerRowHeight
                    + CGFloat(min(messageCount, 5)) * perMessageHeight
                    + steps + clarification)
        }
        if showsStarter {
            return GeneralChatStartView.Metrics.compactHeight(
                starters: starterCount, hasConnections: starterHasConnections)
        }
        return 0
    }

    static func height(
        messageCount: Int,
        isSending: Bool,
        hasAttachments: Bool,
        slashMatchCount: Int,
        hasApproval: Bool = false,
        showsStarter: Bool = false,
        starterCount: Int = 0,
        starterHasConnections: Bool = false,
        liveStepCount: Int = 0,
        clarificationOptionCount: Int = 0,
        composerLines: Int = 1
    ) -> CGFloat {
        // Two cards with the corner's gap between them, so what is drawn and what the
        // shell hit-tests are the same number.
        let board = boardHeight(
            messageCount: messageCount,
            isSending: isSending,
            showsStarter: showsStarter,
            starterCount: starterCount,
            starterHasConnections: starterHasConnections,
            liveStepCount: liveStepCount,
            clarificationOptionCount: clarificationOptionCount)
        let composer = composerHeight(
            hasAttachments: hasAttachments, slashMatchCount: slashMatchCount,
            hasApproval: hasApproval, lines: composerLines)
        return board > 0 ? board + CornerDockLayout.gap + composer : composer
    }

    /// The options the newest answer is offering, if it is offering any and the user has
    /// not started typing over them.
    @MainActor
    static func clarificationOptionCount(for model: GeneralChatWindowModel) -> Int {
        guard !model.isSending, model.input.isEmpty,
            let last = model.messages.last,
            let clarification = ChatClarification.offered(by: last)
        else { return 0 }
        return clarification.options.count
    }

    @MainActor
    /// The board's height for this model — read from the same places `size(for:)` reads,
    /// so the card drawn above the field and the room reserved for it stay one number.
    /// No start card in the corner (owner 2026-10-05): General opens as its field alone,
    /// the way Global and an app's Context Dock do, and the board appears with the first
    /// question. The Chat Window keeps its start screen.
    static func boardHeight(for model: GeneralChatWindowModel) -> CGFloat {
        guard (!model.messages.isEmpty || model.isSending) && !model.isConversationMinimized else {
            return 0
        }
        return boardHeight(
            messageCount: model.messages.count,
            isSending: model.isSending,
            liveStepCount: model.activeProgress.count,
            clarificationOptionCount: clarificationOptionCount(for: model))
    }

    @MainActor
    static func size(for model: GeneralChatWindowModel, showsLivePanel: Bool? = nil) -> CGSize {
        let modMatches = ChatSlashModPicker.matches(for: model.input, participant: model.participantSet.first)
        let slashMatches = modMatches.isEmpty ? ChatSlashAppPicker.matches(for: model.input) : []
        let matchCount = !modMatches.isEmpty ? modMatches.count : slashMatches.count
        let hasActiveChat = (!model.messages.isEmpty || model.isSending) && !model.isConversationMinimized
        let isExpanded = hasActiveChat || !model.attachments.isEmpty || model.cornerComposerLines > 1

        let full = DockShellWidth.results
        let compactChatWidth = max(AppChatPromptMetrics.width, full - CornerLivePanelLayout.panelWidth(card: full))
        let targetWidth: CGFloat
        if hasActiveChat {
            let isPanelOpen = showsLivePanel ?? (CornerChatPresentation.shared.appChat.livePanelOpen)
            targetWidth = isPanelOpen ? full : compactChatWidth
        } else {
            targetWidth = DockShellWidth.current
        }

        let boardH = hasActiveChat
            ? boardHeight(
                messageCount: model.messages.count,
                isSending: model.isSending,
                liveStepCount: model.activeProgress.count,
                clarificationOptionCount: clarificationOptionCount(for: model))
            : 0

        let composerH = composerHeight(
            hasAttachments: !model.attachments.isEmpty,
            slashMatchCount: matchCount,
            hasApproval: ApprovalCenter.shared.pending(for: .corner) != nil,
            lines: model.cornerComposerLines,
            isExpanded: isExpanded)

        let targetHeight = boardH > 0 ? boardH + CornerDockLayout.gap + composerH : composerH

        return CGSize(width: targetWidth, height: targetHeight)
    }
}

struct CornerGeneralChatView: View {
    @ObservedObject var model: GeneralChatWindowModel
    @ObservedObject private var approvals = ApprovalCenter.shared
    @ObservedObject private var keyboardState = CornerDockController.shared.keyboardState
    @ObservedObject private var promptModel = CornerChatPresentation.shared.appChat
    @FocusState private var composerFocused: Bool
    /// Which `/` match ↑/↓ has landed on. Reset whenever the filter changes, because the
    /// third row of one list is not the third row of the next.
    @State private var slashSelection = 0
    /// Which option ↑/↓ has landed on in a clarifying question. Separate from the slash
    /// selection: the two lists never show at once, but sharing one index would make the
    /// highlight jump when the user typed after being asked something.
    @State private var clarificationSelection = 0

    private var showsLivePanel: Bool {
        promptModel.livePanelOpen && showsTranscript
    }
    private var showsTranscript: Bool {
        (!model.messages.isEmpty || model.isSending) && !model.isConversationMinimized
    }
    private var hasChatToShow: Bool {
        !model.messages.isEmpty || model.isSending
    }
    private var size: CGSize {
        CornerGeneralChatMetrics.size(for: model, showsLivePanel: showsLivePanel)
    }

    /// The conversation, the start screen, or the `/` picker: a card of its own above the
    /// field, exactly as App mode puts the app's commands above its field. The two modes
    /// are one surface, so switching scope changes what the board holds — not how many
    /// containers there are, which is what made the switch flicker.
    private var boardHeight: CGFloat { CornerGeneralChatMetrics.boardHeight(for: model) }
    private var isComposerExpanded: Bool {
        showsTranscript || !model.attachments.isEmpty || model.cornerComposerLines > 1
    }
    private var hasSheetAbove: Bool {
        !slashModMatches.isEmpty || !slashMatches.isEmpty || (clarification != nil && model.input.isEmpty) || approvals.pending(for: .corner) != nil
    }
    private var composerBarHeight: CGFloat {
        CornerGeneralChatMetrics.rowHeight(lines: model.cornerComposerLines) + (isComposerExpanded ? 22 : 0)
    }
    private var composerHeight: CGFloat {
        CornerGeneralChatMetrics.composerHeight(
            hasAttachments: !model.attachments.isEmpty,
            slashMatchCount: slashMatches.count,
            hasApproval: approvals.pending(for: .corner) != nil,
            lines: model.cornerComposerLines,
            isExpanded: isComposerExpanded)
    }

    var body: some View {
        Group {
            if boardHeight > 0 {
                VStack(spacing: 0) {
                    board
                        .frame(width: size.width, height: boardHeight)
                    Spacer(minLength: 0)
                    composer
                        .frame(width: size.width, height: composerHeight)
                }
                .frame(width: size.width, height: size.height)
                .background(GlassBackground(cornerRadius: 26, isDark: nil))
                .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 26, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [.white.opacity(0.24), .white.opacity(0.06)],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 1
                        )
                )
                .shadow(color: .black.opacity(0.35), radius: 24, y: 12)
                .transition(.opacity)
            } else {
                let radius = composerHeight <= CornerGeneralChatMetrics.composerRowHeight
                    ? composerHeight / 2 : 22
                composer
                    .frame(width: size.width, height: composerHeight)
                    .background(GlassBackground(cornerRadius: radius, isDark: nil))
                    .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [.white.opacity(0.24), .white.opacity(0.06)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 1
                            )
                    )
                    .shadow(color: .black.opacity(0.35), radius: 20, y: 10)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .bottom)
        .onChange(of: keyboardState.focusRequestToken) { _, _ in composerFocused = true }
        .onChange(of: model.input) { _, _ in
            CornerDockController.shared.chatPresentation.composerInteracted()
            // The filter narrows as you type, so the row under the highlight is a
            // different app from one keystroke to the next. Start from the top again.
            slashSelection = 0
        }
        // One animation for the whole card. Two — a spring on the height and an ease on the
        // starter — ran against each other every time the starter appeared, which is the
        // stutter the resize looked like it had.
        .animation(.spring(response: 0.34, dampingFraction: 0.86), value: size.width)
        .animation(.spring(response: 0.34, dampingFraction: 0.86), value: size.height)
    }

    @ViewBuilder
    private var board: some View {
        VStack(spacing: 0) {
            if let sideThread = model.activeSideThread {
                SideThreadChildView(
                    sideThread: sideThread,
                    scopeTitle: model.activeTitle,
                    onSend: { query in model.sendSideThread(query: query) },
                    onFoldBack: { model.foldBackSideThread() },
                    onDiscard: { model.discardSideThread() },
                    onBack: { model.discardSideThread() }
                )
            } else if showsTranscript {
                header
                Divider().opacity(0.18)
                HStack(spacing: 0) {
                    transcript
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    if showsLivePanel {
                        CornerLivePanel(
                            subject: panelSubject,
                            messages: model.messages,
                            isAnswering: model.isSending,
                            liveSteps: model.isSending
                                ? (model.activeProgress.isEmpty ? [model.activeStatus ?? "Working…"] : model.activeProgress)
                                : [],
                            liveActivity: model.activeActivity,
                            activityByMessageID: [:],
                            density: .compact)
                            .frame(width: CornerLivePanelLayout.panelWidth(card: size.width))
                            .padding(.vertical, 8)
                            .transition(.opacity.combined(with: .move(edge: .trailing)))
                    }
                }
                .animation(.smooth(duration: 0.22), value: showsLivePanel)
            }
        }
    }

    /// Who the chat is with, and what to do with the chat itself.
    ///
    /// Scope leads: once the thread is about Messages, the Messages icon is the truer
    /// answer to "what am I looking at" than the provider mark, and it was being stated
    /// twice — as a chip down in the composer and nowhere the eye starts.
    private var header: some View {
        HStack(spacing: 8) {
            let identity = model.headerIdentity(
                providerShortName: AppSettings.shared.selectedAIProvider.shortName)
            let members = identity.participantNames
            if !members.isEmpty {
                // Every member gets its icon: a combined chat is one conversation with two
                // apps in it, and which two is the first thing worth knowing about it.
                HStack(spacing: -5) {
                    ForEach(members.prefix(3), id: \.self) { name in
                        if let icon = AppContextPicker.icon(forAppNamed: name) {
                            Image(nsImage: icon)
                                .resizable()
                                .frame(width: 18, height: 18)
                                .clipShape(RoundedRectangle(cornerRadius: 5))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 5)
                                        .stroke(Color(NSColor.windowBackgroundColor), lineWidth: 1))
                        }
                    }
                }
                .help(
                    members.count == 1
                        ? "This chat is scoped to \(members[0])"
                        : "This chat is with \(members.joined(separator: " + "))")

                Text(identity.primaryTitle)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
            } else {
                Image(systemName: "sparkles")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text("General AI")
                    .font(.system(size: 14, weight: .semibold))
            }

            if !members.isEmpty, let subtitle = identity.subtitle {
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()
            }

            if let activeMode = model.activePetMode {
                Menu {
                    ForEach(model.supportedPetModes) { mode in
                        Button {
                            model.switchPetMode(to: mode.id)
                        } label: {
                            if mode.id == activeMode.id {
                                Label(mode.name, systemImage: "checkmark")
                            } else {
                                Label(mode.name, systemImage: mode.icon ?? "sparkles")
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        if let icon = activeMode.icon {
                            Image(systemName: icon)
                                .font(.system(size: 10, weight: .semibold))
                        }
                        Text(activeMode.name)
                            .font(.system(size: 11, weight: .semibold))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.accentColor.opacity(0.12), in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.accentColor.opacity(0.35), lineWidth: 1))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("App Pet mode (/mods): \(activeMode.summary)")
            }

            ForEach(identity.previewChips, id: \.self) { chip in
                Text(chip)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.14), in: Capsule())
            }

            Spacer(minLength: 6)

            // Live sidepanel toggle (#191 / #386 parity with App Pet).
            Button {
                promptModel.livePanelOpen.toggle()
            } label: {
                Image(systemName: "sidebar.right")
                    .accessibilityLabel(promptModel.livePanelOpen ? "Hide the panel" : "Show the panel")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(promptModel.livePanelOpen ? Color.accentColor : .secondary)
                    .frame(width: 26, height: 26)
                    .background(
                        promptModel.livePanelOpen ? Color.accentColor.opacity(0.18) : Color.clear, in: Circle()
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(promptModel.livePanelOpen ? "Hide the panel" : "Show progress, files and connectors")
            .accessibilityLabel(promptModel.livePanelOpen ? "Hide the panel" : "Show the panel")

            // Expand opens General Chat in the full window on its Chat tab, seeded with this
            // transcript (#323). Inert while a turn is running — it waits for the answer
            // (owner 2026-10-26); General is always a chat scope, so it is never hidden here.
            let expand = CornerRailRules.expand(isChatScope: true, isAnswering: model.isSending)
            if expand != .hidden {
                Button {
                    GeneralChatWindowController.shared.show(
                        opening: .general, title: "General Chat", seed: model.messages)
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .accessibilityLabel("Open in full window")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(expand == .disabled)
                .help("Open this conversation in the full window")
            }

            // Clear conversation button (user requested delete button)
            Button {
                model.clearActiveThread()
            } label: {
                Image(systemName: "trash")
                    .accessibilityLabel("Clear conversation")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Clear conversation (⌘K)")
            .accessibilityLabel("Clear conversation")

            // Minimize conversation to pill
            Button {
                model.minimizeConversation()
            } label: {
                Image(systemName: "chevron.down")
                    .accessibilityLabel("Minimize conversation")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Minimize conversation")
            .accessibilityLabel("Minimize conversation")

            // Pin toggle
            Button {
                CornerDockController.shared.chatPresentation.toggleGeneralPin()
            } label: {
                let pinned = CornerDockController.shared.chatPresentation.isGeneralPinned
                Image(systemName: pinned ? "pin.fill" : "pin")
                    .accessibilityLabel(pinned ? "Unpin conversation" : "Keep conversation open")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(pinned ? Color.accentColor : .secondary)
                    .frame(width: 26, height: 26)
                    .background(
                        pinned ? Color.accentColor.opacity(0.18) : Color.clear, in: Circle()
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(
                CornerDockController.shared.chatPresentation.isGeneralPinned
                    ? "Unpin" : "Keep this open")

            // Consolidated overflow menu (⋯) for secondary actions
            Menu {
                Button {
                    CornerChatPresentation.shared.appChat.openConversationsBoard()
                } label: {
                    Label("Browse Past Conversations (⌥H)", systemImage: "clock.arrow.circlepath")
                }

                Button {
                    CornerChatPresentation.shared.appChat.openCapabilitiesSkillsBrowser()
                } label: {
                    Label("Browse Capabilities & Skills (⌥K)", systemImage: "sparkles")
                }

                Button {
                    CornerDockController.shared.chatPresentation.toggleKeysOverlay()
                } label: {
                    Label("Keyboard Shortcuts (⌘/)", systemImage: "keyboard")
                }

                Divider()

                Button(role: .destructive) {
                    model.clearActiveThread()
                } label: {
                    Label("Clear Conversation (⌘K)", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 26)
                    .background(Color.primary.opacity(0.04), in: Circle())
                    .contentShape(Circle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("More actions")
        }
        .padding(.horizontal, 15)
        .frame(height: 48)
    }

    /// The subject for the live side panel (#443): General Chat, Combined Chat, or single Pet.
    private var panelSubject: PanelSubject {
        CornerLivePanelLayout.subject(
            kind: model.conversationKind,
            participants: model.participantSet,
            fallbackAppName: model.activeScopeAppName)
    }

    /// Dynamic Pet identity resolution for the live panel (#387, #388).
    private var activePetInfo: (name: String, bundleID: String, icon: NSImage?) {
        model.resolvedConnectedPet
    }

    /// The app this thread is about, if it is about one.
    private var scopedAppName: String? {
        model.activeScopeAppName ?? model.scopeAppNames.first
    }

    /// Names for the header: both when two fit, a count past that.
    private func headerTitle(for members: [String]) -> String {
        switch members.count {
        case 0: return ""
        case 1: return members[0]
        case 2: return members.joined(separator: " + ")
        default: return "\(members[0]) + \(members.count - 1) more"
        }
    }

    /// Every app this conversation is with.
    ///
    /// A combined chat is the cross-app power of this surface, and the header used to name
    /// only the first member — so Messages + Code read as a chat with Messages, and the
    /// second app the user deliberately attached was invisible at the place the eye starts.
    private var membershipAppNames: [String] {
        let names = model.currentMembership
        guard names.isEmpty else { return names }
        return scopedAppName.map { [$0] } ?? []
    }

    /// A file this conversation produced, at the size the corner can carry: name, kind, and
    /// one tap to open it. The window's card carries more; this is the same fact in less room.
    private func artifactRow(_ url: URL) -> some View {
        Button {
            NSWorkspace.shared.open(url)
        } label: {
            HStack(spacing: 8) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                    .resizable()
                    .frame(width: 16, height: 16)
                Text(url.lastPathComponent)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                Image(systemName: "arrow.up.forward.app")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.secondary.opacity(0.10)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Open \(url.lastPathComponent)")
        .accessibilityLabel("Open \(url.lastPathComponent)")
    }

    /// The steps are the truth when there are any. Before the first one arrives there is
    /// still something honest to say — who the question went to — and saying it beats a
    /// spinner, which reports only that the app is busy.
    private var waitingSteps: [String] {
        let steps = model.activeProgress.filter {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        guard steps.isEmpty else { return steps }
        if let status = model.activeStatus, !status.isEmpty { return [status] }
        let members = membershipAppNames
        return members.isEmpty
            ? ["Thinking…"]
            : ["Reading \(members.joined(separator: " and "))…"]
    }

    /// The question the last answer asked, if it asked one.
    ///
    /// Only the newest message, and only when the turn has finished: an older question has
    /// already been answered, and one still being written is not a question yet.
    private var clarification: ChatClarification? {
        guard !model.isSending, let last = model.messages.last else { return nil }
        return ChatClarification.offered(by: last)
    }

    /// Answering by pointing sends what the option says, so the next turn reads a request
    /// rather than a number whose list it can no longer see.
    private func answer(_ option: ChatClarification.Option) {
        guard let clarification else { return }
        model.input = clarification.reply(for: option)
        clarificationSelection = 0
        model.send()
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(model.messages) { message in
                        VStack(alignment: .leading, spacing: 6) {
                            AIChatMessageView(
                                message: message,
                                onInstallProposal: { model.installProposal($0) },
                                onEnableApp: { model.enableApp($0) },
                                onDeclineEnableApp: { model.declineEnableApp($0) },
                                onPickAction: { model.pickRoute($0) },
                                onBranchSideThread: { msg in model.branchSideThread(from: msg) },
                                liveSteps: message.id == model.messages.last?.id
                                    ? model.activeProgress : [],
                                liveActivity: message.id == model.messages.last?.id
                                    ? model.activeActivity : [])

                            // What this answer built. The model extracts artifacts for every
                            // scope, and the window shows them under the message that made
                            // one — the corner extracted them and showed nothing, so a
                            // document written from here existed only on disk.
                            let produced = ArtifactStore.artifacts(
                                mentionedIn: message.content, scope: model.activeScope)
                            if message.role == .assistant, !produced.isEmpty {
                                ForEach(produced, id: \.path) { url in
                                    artifactRow(url)
                                }
                            }
                        }
                        .id(message.id)
                    }
                    // The same step list App mode shows, in the same card.
                    //
                    // General drew one status line here while the frontmost-app chat, two
                    // inches away in the same corner, showed every step it had taken. Both
                    // read the same published progress; only this one was throwing it away,
                    // so the surface that could explain itself least was the one asked the
                    // broadest questions.
                    if model.isSending {
                        LiveAgentProgressView(steps: waitingSteps, activity: model.activeActivity)
                            .id("live-progress")
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
            }
            .defaultScrollAnchor(.bottom)
            .scrollIndicators(.never)
            .onChange(of: model.messages.count) { _, _ in
                guard let last = model.messages.last else { return }
                withAnimation(.easeOut(duration: 0.25)) {
                    proxy.scrollTo(last.id, anchor: .bottom)
                }
            }
        }
    }

    /// The same single row App mode shows, in the same card, at the same height.
    ///
    /// It used to be the shared capsule inside a 12-point inset inside the pill — a border
    /// within a border, and 16 points taller than the App composer for a row holding the
    /// same things. The bar is the row now; the pill is the only chrome.
    private var slashModMatches: [AppPetModeManifest] {
        ChatSlashModPicker.matches(for: model.input, participant: model.participantSet.first)
    }

    private var slashMatches: [ChatAppEntry] {
        guard slashModMatches.isEmpty else { return [] }
        return ChatSlashAppPicker.matches(for: model.input)
    }

    private func pick(_ app: ChatAppEntry) {
        model.attachApp(app.name)
        model.input = ""
        slashSelection = 0
    }

    private func pickMod(_ mode: AppPetModeManifest) {
        model.switchPetMode(to: mode.id)
        model.input = ""
        slashSelection = 0
    }

    /// ↑/↓ move the highlight, and only while there is a list to move it through — the key
    /// has to go back to the field otherwise, or the cursor stops working in a text box.
    private func moveSlashSelection(_ delta: Int) -> Bool {
        if !slashModMatches.isEmpty {
            if let next = ChatSlashModPicker.movedSelection(
                from: slashSelection, by: delta, count: slashModMatches.count)
            {
                slashSelection = next
                return true
            }
            return false
        }
        if let next = ChatSlashAppPicker.movedSelection(
            from: slashSelection, by: delta, count: slashMatches.count)
        {
            slashSelection = next
            return true
        }
        // The same rule for a clarifying question, and only while the field is empty —
        // once the user is typing their own answer the arrows belong to the cursor.
        if model.input.isEmpty, let clarification,
            let next = ChatSlashAppPicker.movedSelection(
                from: clarificationSelection, by: delta, count: clarification.options.count)
        {
            clarificationSelection = next
            return true
        }

        // On an empty field, ↑ expands a minimized conversation, and ↓ minimizes an open conversation (parity with App Pet).
        if model.input.isEmpty && hasChatToShow {
            if delta < 0 && model.isConversationMinimized {
                model.expandConversation()
                return true
            } else if delta > 0 && !model.isConversationMinimized {
                model.minimizeConversation()
                return true
            }
        }
        return false
    }

    /// Escape unwinds what the user built, one layer per press, and only closes the corner
    /// once there is nothing left to undo. Before this there was no key handling here at
    /// all: an open General chat could not be escaped, only clicked or hotkeyed away.
    private func handleEscape() -> Bool {
        if !slashModMatches.isEmpty {
            model.input = ""
            slashSelection = 0
            return true
        }
        if !slashMatches.isEmpty {
            model.input = ""
            slashSelection = 0
            return true
        }
        if !model.input.isEmpty {
            model.input = ""
            return true
        }
        if model.isSending {
            model.cancel()
            return true
        }
        CornerDockController.shared.chatPresentation.dismiss()
        return true
    }

    private func commitSlashSelection() -> Bool {
        if !slashModMatches.isEmpty {
            let index = min(max(slashSelection, 0), slashModMatches.count - 1)
            pickMod(slashModMatches[index])
            return true
        }
        let matches = slashMatches
        if !matches.isEmpty {
            pick(matches[min(max(slashSelection, 0), matches.count - 1)])
            return true
        }
        guard model.input.isEmpty, let clarification, !clarification.options.isEmpty
        else { return false }
        let index = min(max(clarificationSelection, 0), clarification.options.count - 1)
        answer(clarification.options[index])
        return true
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 0) {
            // `.chatWindow` is non-nil only while the General Chat *window* is frontmost,
            // so in the corner this card never appeared and a question raised by a corner
            // turn had nowhere to be answered. It sits over the field with everything else
            // the turn is waiting on.
            if let request = approvals.pending(for: .corner) {
                ApprovalCard(request: request)
                    .frame(height: ApprovalCard.height(for: request))
                Divider().opacity(0.18)
            }

            // A sheet over the field, not a control inside it: list above, input below,
            // the same shape the clipboard panel uses. It stays here rather than in the
            // board so an open conversation is never pushed around by a picker.
            if !slashModMatches.isEmpty {
                ChatSlashModList(
                    matches: slashModMatches,
                    selection: slashSelection,
                    activeModeID: model.activePetMode?.id
                ) { mode in
                    pickMod(mode)
                }
                Divider().opacity(0.18)
            } else if !slashMatches.isEmpty {
                ChatSlashAppList(matches: slashMatches, selection: slashSelection) { app in
                    pick(app)
                }
                Divider().opacity(0.18)
            } else if let clarification, model.input.isEmpty {
                // Typing replaces the card: the composer is the answer the model did not
                // think of, and a list of its own guesses on top of that reads as a wall.
                ChatClarificationCard(
                    clarification: clarification,
                    selection: clarificationSelection,
                    onChoose: { answer($0) },
                    onSomethingElse: { composerFocused = true })
                    .padding(.horizontal, 8)
                    .padding(.bottom, 6)
            }

            if !model.attachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(model.attachments, id: \.self) { url in
                            ChatAttachmentChip(url: url, style: .composerTile) {
                                model.attachments.removeAll { $0 == url }
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                }
                .frame(height: CornerGeneralChatMetrics.attachmentRowHeight)
            }
            AIComposerBar(
                text: $model.input,
                isSending: model.isSending,
                // Said once. With a header up, the scope is named there; the chip down
                // here was the same fact in a second place.
                attachedAppNames: showsTranscript ? [] : model.scopeAppNames,
                onAttachFile: { model.attachFiles() },
                onAttachApp: { model.attachApp($0) },
                onSubmit: {
                    if !CornerGeneralChatSnapshot.pickLeadingSlashApp(in: model) {
                        model.send()
                    }
                },
                extraAttachMenu: {
                    AnyView(Group {
                        Button("Upload Photo") { model.attachFiles(imagesOnly: true) }
                        Button("Chat with a Folder…") { model.attachFolder() }
                        Divider()
                        Button("Take Screenshot") { model.captureScreenshot(interactive: false) }
                        Button("Capture Area") {
                            model.captureScreenshot(interactive: true, windowFirst: true)
                        }
                        Button("Capture Text") { model.captureScreenText() }
                    })
                },
                showsProviderName: true,
                onClear: nil,
                onRemoveApp: { model.removeApp($0) },
                onPasteImages: { urls in
                    model.attachments.append(contentsOf: urls.filter {
                        !model.attachments.contains($0)
                    })
                },
                onEmptyLeftArrow: { false },
                // App Chat arrows into General; General has to arrow back, or the keyboard
                // is a one-way door and only the mouse can undo the trip.
                onEmptyRightArrow: {
                    CornerDockController.shared.chatPresentation.handleRightArrow(
                        draft: model.input)
                },
                onEscape: { handleEscape() },
                onStop: model.isSending ? { model.cancel() } : nil,
                onMoveSelection: { moveSlashSelection($0) },
                onCommitSelection: { commitSlashSelection() },
                usesInlineAppPicker: true,
                // Pin lives in the header once there is one; the bare composer has no
                // header, so it keeps its own.
                isPinned: showsTranscript
                    ? false : CornerDockController.shared.chatPresentation.isGeneralPinned,
                onTogglePin: showsTranscript
                    ? nil
                    : { CornerDockController.shared.chatPresentation.toggleGeneralPin() },
                rendersSlashMatches: false,
                drawsChrome: true,
                cornerStyle: true,
                onTextHeightChange: { height in
                    let lines = DockFieldLines.lines(measuredTextHeight: height)
                    if model.cornerComposerLines != lines { model.cornerComposerLines = lines }
                },
                isExpanded: isComposerExpanded,
                activeModeName: model.activePetMode?.name,
                onSelectMode: { _ in },
                onToggleChat: hasChatToShow ? { model.toggleConversationMinimized() } : nil,
                isChatOpen: showsTranscript,
                hasSheetAbove: hasSheetAbove)
                .frame(height: composerBarHeight)
                .focused($composerFocused)
                .simultaneousGesture(TapGesture().onEnded {
                    CornerDockController.shared.requestComposerFocus()
                })
        }
        .onChange(of: composerFocused) { _, focused in
            CornerDockController.shared.chatPresentation.setGeneralComposerFocused(focused)
        }
    }
}

struct CornerGeneralChatMini: View {
    var body: some View {
        HStack(spacing: 7) {
            AIProviderIcon(provider: AppSettings.shared.selectedAIProvider, size: 20)
            Text("AI")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.secondary)
        }
        .frame(
            width: AppChatPromptMetrics.miniSize.width,
            height: AppChatPromptMetrics.miniSize.height)
        .background(GlassBackground(cornerRadius: 22, isDark: true))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(.white.opacity(0.16)))
        .shadow(color: .black.opacity(0.34), radius: 20, y: 10)
    }
}
