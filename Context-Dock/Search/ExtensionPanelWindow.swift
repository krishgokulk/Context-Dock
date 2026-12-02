// ExtensionPanelWindow.swift
// Context-Dock
//
// Floating panel host for user-authored Global Context extensions.
//
// Shares GlassFloatingPanel with Quick Note, so an extension panel behaves exactly
// like a sticky note: always on top, visible on every Space, non-activating,
// resizable, and pinnable. Content is the extension's script-produced rows plus —
// when the author enabled it — a chat composer wired to the app's AI stack.

import AppKit
import Combine
import SwiftUI

@MainActor
final class ExtensionPanelManager: ObservableObject {
    static let shared = ExtensionPanelManager()

    /// Extensions currently open, in tab order.
    @Published private(set) var openExtensionIDs: [UUID] = []
    @Published var activeExtensionID: UUID?
    /// Pinned panels survive focus loss and the dock closing; unpinned ones close
    /// when the user moves on, matching Quick Note's pin semantics.
    @Published private(set) var pinnedExtensionIDs: Set<UUID> = []

    private var panel: NSPanel?

    private init() {}

    func isOpen(_ id: UUID) -> Bool { openExtensionIDs.contains(id) }
    func isPinned(_ id: UUID) -> Bool { pinnedExtensionIDs.contains(id) }

    func togglePin(_ id: UUID) {
        if pinnedExtensionIDs.contains(id) {
            pinnedExtensionIDs.remove(id)
        } else {
            pinnedExtensionIDs.insert(id)
        }
    }

    /// Open (or focus) an extension's panel.
    func open(_ ext: UserGlobalExtension) {
        ensureWindow()
        if !openExtensionIDs.contains(ext.id) { openExtensionIDs.append(ext.id) }
        activeExtensionID = ext.id
        panel?.makeKeyAndOrderFront(nil)
        panel?.orderFrontRegardless()
    }

    func close(_ id: UUID) {
        guard let idx = openExtensionIDs.firstIndex(of: id) else { return }
        openExtensionIDs.remove(at: idx)
        pinnedExtensionIDs.remove(id)
        if activeExtensionID == id {
            activeExtensionID = openExtensionIDs.indices.contains(idx)
                ? openExtensionIDs[idx]
                : openExtensionIDs.last
        }
        if openExtensionIDs.isEmpty { panel?.close() }
    }

    func closeWindow() { panel?.close() }

    private func ensureWindow() {
        guard panel == nil else { return }

        let p = GlassFloatingPanel.make(
            size: NSSize(width: 720, height: 560),
            minSize: NSSize(width: 480, height: 360)
        )
        p.contentView = NSHostingView(rootView: ExtensionPanelRootView())

        if let screen = NSScreen.main {
            let f = screen.visibleFrame
            p.setFrameTopLeftPoint(NSPoint(x: f.maxX - 780, y: f.maxY - 60))
        }

        NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: p, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.panel = nil
                self?.openExtensionIDs = []
                self?.activeExtensionID = nil
                self?.pinnedExtensionIDs = []
            }
        }

        // One window holds every open extension, so the name on its pill is whichever one
        // is active at the moment it is minimised.
        MinimizedPanelRegistry.shared.watch(
            p, id: "userext.panel", symbol: "puzzlepiece.extension",
            title: { [weak self] in
                MainActor.assumeIsolated {
                    guard let id = self?.activeExtensionID,
                        let ext = UserGlobalExtensionStore.shared.extensions.first(where: {
                            $0.id == id
                        })
                    else { return "Extensions" }
                    return ext.name
                }
            })

        panel = p
        p.orderFrontRegardless()
    }
}

// MARK: - Root view

struct ExtensionPanelRootView: View {
    @ObservedObject private var manager = ExtensionPanelManager.shared
    @ObservedObject private var store = UserGlobalExtensionStore.shared

    private var activeExtension: UserGlobalExtension? {
        guard let id = manager.activeExtensionID else { return nil }
        return store.extensions.first { $0.id == id }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.3)
            if let ext = activeExtension {
                ExtensionPanelContentView(ext: ext)
                    .id(ext.id)
            } else {
                Spacer()
                Text("No extension open")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Spacer()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.ultraThinMaterial)
    }

    private var header: some View {
        HStack(spacing: 8) {
            if let ext = activeExtension {
                Image(systemName: ext.icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.tint)
                Text(ext.name)
                    .font(.system(size: 13, weight: .semibold))
            }
            Spacer()

            if let ext = activeExtension {
                Button {
                    manager.togglePin(ext.id)
                } label: {
                    Image(systemName: manager.isPinned(ext.id) ? "pin.fill" : "pin")
                        .font(.system(size: 11))
                        .foregroundStyle(manager.isPinned(ext.id) ? Color.accentColor : .secondary)
                }
                .buttonStyle(.plain)
                .help(manager.isPinned(ext.id) ? "Unpin panel" : "Pin panel — keeps it open")

                Button {
                    manager.close(ext.id)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Close")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

// MARK: - Content

struct ExtensionPanelContentView: View {
    let ext: UserGlobalExtension
    /// Drawn inside another surface, which brings its own assistant.
    var isEmbedded: Bool = false

    @State private var rows: [UserExtensionRow] = []
    @State private var loadError: String?
    @State private var isLoading = false
    @State private var lastActionOutput: String?

    var body: some View {
        VStack(spacing: 0) {
            rowsSection

            if ext.aiEnabled && !isEmbedded {
                Divider().opacity(0.3)
                ExtensionPanelAIComposer(title: ext.name, subtitle: ext.description,
                                         extraPrompt: ext.aiPrompt)
                    .frame(minHeight: 180)
            }
        }
        .task { await reload() }
    }

    @ViewBuilder
    private var rowsSection: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                if isLoading && rows.isEmpty {
                    ProgressView()
                        .controlSize(.small)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 20)
                }

                if let loadError {
                    Text(loadError)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.orange)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(Color.orange.opacity(0.08),
                                    in: RoundedRectangle(cornerRadius: 8))
                }

                ForEach(rows) { row in
                    Button {
                        Task { await activate(row) }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.title)
                                .font(.system(size: 12, weight: .medium))
                            if !row.subtitle.isEmpty {
                                Text(row.subtitle)
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                if let lastActionOutput, !lastActionOutput.isEmpty {
                    Text(lastActionOutput)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                }
            }
            .padding(8)
        }
        .overlay(alignment: .topTrailing) {
            Button {
                Task { await reload() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .padding(10)
            .help("Re-run the rows script")
        }
    }

    private func envVars() -> [String: String] {
        let ctx = AXContextReader.shared.current
        return [
            "CD_QUERY": "",
            "CD_URL": ctx.currentURL ?? SafariBrowserBridge.shared.currentContext()?.url ?? "",
            "CD_TEXT": ctx.selectedText ?? "",
            "CD_APP": ctx.appName,
        ]
    }

    private func reload() async {
        isLoading = true
        defer { isLoading = false }
        switch await UserExtensionScriptRunner.rows(for: ext, envVars: envVars()) {
        case .success(let loaded):
            rows = loaded
            loadError = nil
        case .failure(let error):
            loadError = error.message
        }
    }

    private func activate(_ row: UserExtensionRow) async {
        switch await UserExtensionScriptRunner.runRowAction(
            for: ext, row: row, envVars: envVars()
        ) {
        case .success(let output):
            lastActionOutput = output
            // Rows often describe mutable state (a toggle, a running process), so
            // re-read them rather than leaving a stale list on screen.
            await reload()
        case .failure(let error):
            lastActionOutput = "Error: \(error.message)"
        }
    }
}

// MARK: - AI composer

/// Chat surface shown inside the panel when the extension author enabled AI.
/// Goes through AIProviderService like every other surface, so the Settings-level
/// Global Context Prompt is folded in by the router automatically; the extension's
/// own `aiPrompt` rides along as the per-surface addendum.
struct ExtensionPanelAIComposer: View {
    /// Plain strings rather than a model, so both extension routes — a
    /// UserGlobalExtension and a SystemCommand list extension — host the same
    /// composer instead of each growing its own.
    let title: String
    let subtitle: String
    let extraPrompt: String

    @ObservedObject private var settings = AppSettings.shared
    @State private var history: [ChatMessage] = []
    @State private var draft = ""
    @State private var isSending = false
    @State private var errorText: String?
    /// Extra context the user pinned onto the conversation. Named apps and files are
    /// described to the model; nothing is read without being shown as a chip first.
    @State private var attachedApps: [String] = []
    @State private var attachedFiles: [String] = []

    var body: some View {
        VStack(spacing: 0) {
            transcript
            composer
        }
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if history.isEmpty && errorText == nil {
                        Text("Ask about \(title)")
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    ForEach(history) { message in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(message.role == .user ? "You" : "AI")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.tertiary)
                            Text(message.content)
                                .font(.system(size: 12))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .id(message.id)
                    }

                    if let errorText {
                        Text(errorText)
                            .font(.system(size: 11))
                            .foregroundStyle(.orange)
                    }
                }
                .padding(10)
            }
            .onChange(of: history.count) { _, _ in
                if let last = history.last { proxy.scrollTo(last.id, anchor: .bottom) }
            }
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Attached context reads back as chips, so what the model will see is
            // visible before sending rather than implied.
            if !attachedApps.isEmpty || !attachedFiles.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(attachedApps, id: \.self) { app in
                            contextChip(app, icon: "app.badge") {
                                attachedApps.removeAll { $0 == app }
                            }
                        }
                        ForEach(attachedFiles, id: \.self) { file in
                            contextChip((file as NSString).lastPathComponent, icon: "doc") {
                                attachedFiles.removeAll { $0 == file }
                            }
                        }
                    }
                }
                .frame(height: 22)
                .padding(.horizontal, 4)
            }

            AIComposerBar(
                text: $draft,
                isSending: isSending,
                attachedAppNames: attachedApps,
                onAttachFile: pickFiles,
                onAttachApp: { app in
                    if !attachedApps.contains(app) { attachedApps.append(app) }
                },
                onSubmit: send
            )
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
    }

    private var canSend: Bool {
        !draft.trimmingCharacters(in: .whitespaces).isEmpty && !isSending
    }

    /// Apps with a visible window, newest first — the same set the dock shows.
    private var runningApps: [String] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && !$0.isTerminated }
            .compactMap(\.localizedName)
            .sorted()
    }

    @ViewBuilder
    private func contextChip(_ label: String, icon: String,
                             remove: @escaping () -> Void) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon).font(.system(size: 8))
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .lineLimit(1)
            Button(action: remove) {
                Image(systemName: "xmark").font(.system(size: 7, weight: .bold))
            }
            .buttonStyle(.plain)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Color.primary.opacity(0.08), in: Capsule())
    }

    private func pickFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        for url in panel.urls where !attachedFiles.contains(url.path) {
            attachedFiles.append(url.path)
        }
    }

    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isSending else { return }

        draft = ""
        errorText = nil
        history.append(ChatMessage(role: .user, content: text))
        isSending = true

        let priorHistory = history
        let apps = attachedApps
        let files = attachedFiles
        let panelIdentity = title
        let panelSubtitle = subtitle
        let panelPrompt = extraPrompt

        Task {
            defer { isSending = false }
            // Gathered at send time, not attach time: "what tabs are open" must mean
            // now, not whenever the chip was added.
            var knowledge: [String] = []
            var withheld = false
            let provider = settings.selectedAIProvider
            for app in apps {
                // Live readings of another app are private context.
                let raw = await AppKnowledgeService.context(forAppNamed: app)
                let block = PrivateContextPolicy.mayShare(with: provider) ? raw : ""
                if !raw.isEmpty, block.isEmpty { withheld = true }
                if !block.isEmpty { knowledge.append(block) }
            }
            if !files.isEmpty {
                knowledge.append("## Attached files\n" + files.joined(separator: "\n"))
            }
            let attachmentNote = knowledge.isEmpty
                ? ""
                : "\n\n# Attached context\n\n" + knowledge.joined(separator: "\n\n")

            do {
                // Scoped to this panel: without an identity of its own the model inherits
                // the launcher-wide persona and proposes shell commands it cannot run here.
                // Attached apps widen that scope deliberately — the user asked for them.
                //
                // Through `PanelAssistant` rather than straight to the provider, so this
                // composer and the corner's field are the same assistant with the same
                // authority: readers yes, changes no. It used to be handed no tools at all,
                // and answered "I can't see that" to questions a reader could have settled.
                let reply = try await PanelAssistant.ask(
                    text,
                    title: panelIdentity,
                    subtitle: panelSubtitle,
                    extraPrompt: panelPrompt,
                    attachmentNote: attachmentNote,
                    history: priorHistory,
                    provider: settings.selectedAIProvider)
                history.append(
                    ChatMessage(
                        role: .assistant,
                        content: withheld ? reply + "\n\n" + PrivateContextPolicy.withheldNote : reply,
                        usedPrivateContext: knowledge.contains { !$0.hasPrefix("## Attached files") }
                            ? true : nil))
            } catch {
                errorText = error.localizedDescription
            }
        }
    }
}


// MARK: - Shared composer bar

/// The one AI input in the app: a glass capsule with the provider on the left and
/// the context controls on the right. Quick Note, pinned extension panels and the
/// folder panels all use it, so the assistant looks like one feature rather than
/// three that grew separately.
struct AIComposerBar: View {
    @Binding var text: String
    var isSending: Bool
    var attachedAppNames: [String]
    var onAttachFile: () -> Void
    var onAttachApp: (String) -> Void
    var onSubmit: () -> Void
    /// Surface-specific attach items (Quick Note's screenshot / window capture).
    /// When nil, "+" is a plain file picker.
    var extraAttachMenu: (() -> AnyView)? = nil
    /// Spell the provider out beside its glyph ("Claude ⌄"). Off on the narrow
    /// panels, where the name ate half the bar; on in the chat window, which has
    /// the width for it.
    var showsProviderName: Bool = false
    /// Clear the conversation. Nil on surfaces that have no transcript to clear.
    var onClear: (() -> Void)? = nil
    /// Detach an app. Nil leaves the attached icons read-only.
    var onRemoveApp: ((String) -> Void)? = nil
    /// Images pasted with ⌘V. Nil leaves paste as text-only on that surface.
    var onPasteImages: (([URL]) -> Void)? = nil
    /// Empty-field layer navigation. Nil on composers that do not participate.
    var onEmptyLeftArrow: (() -> Bool)? = nil
    /// The other direction. A surface that can be arrowed into has to be arrowable out of,
    /// or the keyboard is a one-way door.
    var onEmptyRightArrow: (() -> Bool)? = nil
    /// Escape, handled by the surface so it can unwind its own state before closing.
    /// `onKeyPress` only reaches a focused view, and in the corner this field is the only
    /// thing focused — so a surface with no key handling of its own cannot be escaped at all.
    var onEscape: (() -> Bool)? = nil
    /// Stop the turn that is running. Nil where the surface cannot cancel one.
    var onStop: (() -> Void)? = nil
    /// ↑/↓ while a picker is open above the field. Returning true means the surface moved
    /// its own selection and the field should not treat the key as text navigation.
    var onMoveSelection: ((Int) -> Bool)? = nil
    /// Return, when the surface owns the picker and knows which row is selected. Takes
    /// precedence over this bar's own "first match wins" rule.
    var onCommitSelection: (() -> Bool)? = nil
    /// Corner panels cannot safely host an NSPopover child window. On those surfaces
    /// the app button enters the same inline "/" picker used while typing.
    var usesInlineAppPicker: Bool = false
    /// Corner-only keep-open affordance. Nil on surfaces whose lifecycle is external.
    var isPinned: Bool = false
    var onTogglePin: (() -> Void)? = nil
    /// Whether the bar shows its own `/` matches.
    ///
    /// Off in the corner, which stacks them as a list above the composer and has to know
    /// their height in advance — a strip the bar grew on its own would push itself out
    /// through the top of a card already sized for one row.
    var rendersSlashMatches: Bool = true
    /// Whether the bar draws its own capsule.
    ///
    /// Off in the corner, where the pill is already a bordered card: a capsule inside it
    /// is a second border and a second set of insets, which is what made General mode read
    /// as taller and looser than App mode when the two show the same single row.
    var drawsChrome: Bool = true
    /// The corner's General Chat draws the Context Dock field's controls: the provider as
    /// the app chip, 14-point text, "+", a send button once something is typed, and round
    /// 26-point glyphs (owner 2026-09-26: one UI for both). The window keeps its own look.
    var cornerStyle: Bool = false
    /// The text's own height as it wraps, for a surface that sizes itself to it (the
    /// corner's General Chat grows upward to three lines, #189). Nil elsewhere.
    var onTextHeightChange: ((CGFloat) -> Void)? = nil
    /// Whether to render the expanded composer card layout with multi-line text input and a rich
    /// bottom toolbar row (attachments, multi-line field, (+) attach menu, model picker dropdown,
    /// speed/turbo mode, mic dictation, and circular send button).
    var isExpanded: Bool = false
    /// Active pet or chat mode name (e.g. "Turbo", "Deep Reasoning", or custom pet mode).
    var activeModeName: String? = nil
    /// Callback when user picks a mode from the mode pill.
    var onSelectMode: ((String) -> Void)? = nil
    /// Callback to minimize or expand the conversation (chevron.down / chevron.up).
    var onToggleChat: (() -> Void)? = nil
    /// Whether the conversation board is currently expanded.
    var isChatOpen: Bool = false
    /// Whether there is content or a result sheet above the composer (e.g. slash matches, clarification, approval).
    var hasSheetAbove: Bool = false

    private var shouldEncloseInCard: Bool {
        hasSheetAbove || isChatOpen || (rendersSlashMatches && (!slashMods.isEmpty || !slashApps.isEmpty))
    }

    @ObservedObject private var settings = AppSettings.shared
    @State private var showAppPicker = false
    /// Which attached app the cursor is over — hovering swaps its icon for an "×",
    /// the same affordance the dock's chips use.
    @State private var hoveredAppName: String?

    /// Apps matching the "/" filter — running first, prefix matches before
    /// substring ones, so the leftmost icon is what Return will take.
    ///
    /// Sourced from ChatAppDirectory, the same list the dock filters. Reading the app
    /// catalogue directly was why "/finder" matched nothing here while it worked in the
    /// dock: the catalogue does not scan /System/Library/CoreServices.
    private var slashApps: [ChatAppEntry] {
        ChatSlashAppPicker.matches(for: text)
    }

    private var slashMods: [AppPetModeManifest] {
        guard let firstApp = attachedAppNames.first,
              let pet = AppPetManifestRegistry.shared.manifest(forAppName: firstApp)
        else { return [] }
        return ChatSlashModPicker.matches(
            for: text,
            participant: ConversationParticipant(petID: pet.petID, displayName: pet.appName))
    }

    private func pickSlashApp(_ app: ChatAppEntry) {
        onAttachApp(app.name)
        text = ""
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if rendersSlashMatches, !slashMods.isEmpty {
                ChatSlashModChipStrip(matches: slashMods) { mode in
                    text = "/mods \(mode.id)"
                    onSubmit()
                }
            } else if rendersSlashMatches, !slashApps.isEmpty {
                ChatSlashAppChipStrip(matches: slashApps, onPick: pickSlashApp)
            }

            if isExpanded {
                expandedComposerView
            } else if cornerStyle {
                siriComposerRow
            } else {
                legacyComposerRow
            }
        }
        .acceptsPastedImages { urls in onPasteImages?(urls) }
    }

    @ViewBuilder
    private var expandedComposerView: some View {
        VStack(alignment: .leading, spacing: 6) {
            inputTextField
                .padding(.horizontal, 14)
                .padding(.top, 10)
                .padding(.bottom, 4)

            HStack(spacing: 8) {
                expandedAttachButton

                expandedProviderMenu

                if !attachedAppNames.isEmpty {
                    attachedAppChips
                }

                Spacer(minLength: 4)

                modePill

                micButton

                expandedSendButton
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
        }
        .background {
            if shouldEncloseInCard {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
            }
        }
        .overlay {
            if shouldEncloseInCard {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.22),
                                Color.white.opacity(0.08)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1
                    )
            }
        }
        .padding(.horizontal, shouldEncloseInCard ? 10 : 0)
        .padding(.bottom, shouldEncloseInCard ? 8 : 0)
    }

    @ViewBuilder
    private var expandedAttachButton: some View {
        if let extraAttachMenu {
            Menu {
                Button { onAttachFile() } label: {
                    Label("Attach Files…", systemImage: "paperclip")
                }
                Divider()
                extraAttachMenu()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary.opacity(0.85))
                    .frame(width: 28, height: 28)
                    .background(Color.primary.opacity(0.08), in: Circle())
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
                    .contentShape(Circle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Attach files or media")
        } else {
            Button(action: onAttachFile) {
                Image(systemName: "plus")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary.opacity(0.85))
                    .frame(width: 28, height: 28)
                    .background(Color.primary.opacity(0.08), in: Circle())
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Attach a file")
        }
    }

    @ViewBuilder
    private var expandedProviderMenu: some View {
        Menu {
            ForEach(AIProvider.allCases) { provider in
                Button {
                    settings.selectedAIProvider = provider
                } label: {
                    if provider == settings.selectedAIProvider {
                        Label(provider.displayName, systemImage: "checkmark")
                    } else {
                        Text(provider.displayName)
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                AIProviderIcon(provider: settings.selectedAIProvider, size: 14)
                Text(settings.selectedAIProvider.shortName)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color.primary.opacity(0.08), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
            .contentShape(Capsule())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Select AI Model (\(settings.selectedAIProvider.displayName))")
    }

    @ViewBuilder
    private var modePill: some View {
        Menu {
            Button {
                onSelectMode?("Turbo")
            } label: {
                Label("Turbo (Fast)", systemImage: "bolt.fill")
            }
            Button {
                onSelectMode?("Deep Reasoning")
            } label: {
                Label("Deep Reasoning", systemImage: "brain")
            }
            if !slashMods.isEmpty {
                Divider()
                ForEach(slashMods) { mode in
                    Button {
                        text = "/mods \(mode.id)"
                        onSubmit()
                    } label: {
                        Label(mode.name, systemImage: mode.icon ?? "sparkles")
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "shield.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text(activeModeName ?? "Turbo")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color.primary.opacity(0.08), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
            .contentShape(Capsule())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Select Speed & Mode")
    }

    @ViewBuilder
    private var micButton: some View {
        Button {
            NSApp.sendAction(Selector(("startDictation:")), to: nil, from: nil)
        } label: {
            Image(systemName: "mic")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 28, height: 28)
                .background(Color.primary.opacity(0.06), in: Circle())
                .overlay(Circle().strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help("Dictate (Mic)")
    }

    @ViewBuilder
    private var expandedSendButton: some View {
        if isSending, let onStop {
            Button(action: onStop) {
                Image(systemName: "stop.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .background(Color.secondary.opacity(0.6), in: Circle())
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Stop generating")
        } else if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let onToggleChat {
            Button(action: onToggleChat) {
                Image(systemName: isChatOpen ? "chevron.down" : "chevron.up")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Color.secondary)
                    .frame(width: 28, height: 28)
                    .background(Color.primary.opacity(0.08), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(isChatOpen ? "Minimize conversation" : "Show conversation")
            .accessibilityLabel(isChatOpen ? "Minimize conversation" : "Show conversation")
        } else {
            Button {
                if onCommitSelection?() == true { return }
                onSubmit()
            } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .background(
                        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? Color.secondary.opacity(0.28)
                            : Color.accentColor,
                        in: Circle()
                    )
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .help("Send (Return)")
        }
    }

    @ViewBuilder
    private var siriComposerRow: some View {
        HStack(spacing: 8) {
            providerMenu
                .layoutPriority(1)

            inputTextField
                .layoutPriority(1)

            if !attachedAppNames.isEmpty {
                attachedAppChips
            }

            attachButton

            micButton

            if isSending, let onStop {
                Button(action: onStop) {
                    cornerGlyph("stop.fill", tinted: true)
                }
                .buttonStyle(.plain)
                .help("Stop generating")
            } else if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button {
                    if onCommitSelection?() == true { return }
                    onSubmit()
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Color.white.opacity(0.92))
                        .frame(width: 26, height: 26)
                        .background(Color.accentColor, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Send (Return)")
            } else if let onToggleChat {
                Button(action: onToggleChat) {
                    cornerGlyph(isChatOpen ? "chevron.down" : "chevron.up")
                }
                .buttonStyle(.plain)
                .help(isChatOpen ? "Minimize conversation" : "Show conversation")
                .accessibilityLabel(isChatOpen ? "Minimize conversation" : "Show conversation")
            } else {
                appPickerButton
            }

            if let onTogglePin {
                Button(action: onTogglePin) {
                    cornerGlyph(isPinned ? "pin.fill" : "pin", tinted: isPinned)
                }
                .buttonStyle(.plain)
                .help(isPinned ? "Unpin" : "Keep this open")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background {
            if shouldEncloseInCard {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
            }
        }
        .overlay {
            if shouldEncloseInCard {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.22),
                                Color.white.opacity(0.08)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1
                    )
            }
        }
        .padding(.horizontal, shouldEncloseInCard ? 10 : 0)
        .padding(.bottom, shouldEncloseInCard ? 8 : 0)
        .padding(.top, shouldEncloseInCard ? 4 : 0)
        .animation(.smooth(duration: 0.16), value: text.isEmpty)
        .animation(.smooth(duration: 0.16), value: isSending)
        .animation(.smooth(duration: 0.16), value: shouldEncloseInCard)
    }

    @ViewBuilder
    private var legacyComposerRow: some View {
        HStack(spacing: 8) {
            providerMenu
            inputTextField
            attachButton
            if !attachedAppNames.isEmpty {
                attachedAppChips
            }
            appPickerButton
            if let onClear {
                Button(action: onClear) {
                    Image(systemName: "trash")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Clear this conversation")
            }
            if let onTogglePin {
                Button(action: onTogglePin) {
                    if cornerStyle {
                        cornerGlyph(isPinned ? "pin.fill" : "pin", tinted: isPinned)
                    } else {
                        Image(systemName: isPinned ? "pin.fill" : "pin")
                            .font(.system(size: 13))
                            .foregroundStyle(isPinned ? Color.accentColor : .secondary)
                            .contentShape(Rectangle())
                    }
                }
                .buttonStyle(.plain)
                .help(isPinned ? "Unpin" : "Keep this open")
            }
            if !isSending, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button {
                    if onCommitSelection?() == true { return }
                    onSubmit()
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Color.white.opacity(0.92))
                        .frame(width: 26, height: 26)
                        .background(Color.accentColor, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Send")
                .transition(.opacity)
            }
            if isSending {
                if let onStop {
                    Button(action: onStop) {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.primary)
                            .frame(width: 20, height: 20)
                            .background(Color.primary.opacity(0.12), in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Stop")
                } else {
                    ProgressView().controlSize(.small)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, drawsChrome ? 10 : 0)
        .background {
            if drawsChrome {
                Capsule()
                    .fill(Color.primary.opacity(0.06))
                    .overlay(
                        Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.18), radius: 8, y: 2)
            }
        }
    }

    @ViewBuilder
    private var providerMenu: some View {
        Menu {
            ForEach(AIProvider.allCases) { provider in
                Button {
                    settings.selectedAIProvider = provider
                } label: {
                    if provider == settings.selectedAIProvider {
                        Label(provider.displayName, systemImage: "checkmark")
                    } else {
                        Text(provider.displayName)
                    }
                }
            }
        } label: {
            if cornerStyle {
                HStack(spacing: 5) {
                    AIProviderIcon(provider: settings.selectedAIProvider, size: 16)
                    Text(settings.selectedAIProvider.shortName)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Color.primary.opacity(0.09), in: Capsule())
                .contentShape(Capsule())
            } else {
                HStack(spacing: 4) {
                    AIProviderIcon(provider: settings.selectedAIProvider, size: 14)
                        .foregroundStyle(.primary)
                    if showsProviderName {
                        Text(settings.selectedAIProvider.shortName)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.primary)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(height: 22)
                .contentShape(Rectangle())
            }
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    @ViewBuilder
    private var inputTextField: some View {
        TextField("Ask \(settings.selectedAIProvider.shortName)…", text: $text, axis: .vertical)
            .textFieldStyle(.plain)
            .font(.system(size: isExpanded ? 13 : (cornerStyle ? 14 : 12), weight: (isExpanded || cornerStyle) ? .medium : .regular))
            .lineLimit(isExpanded ? 1...8 : (cornerStyle ? 1...DockFieldLines.maximum : 1...5))
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                onTextHeightChange?(height)
            }
            .onSubmit {
                if onCommitSelection?() == true { return }
                if let first = slashApps.first {
                    pickSlashApp(first)
                    return
                }
                onSubmit()
            }
            .onKeyPress(.leftArrow) {
                guard text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      onEmptyLeftArrow?() == true
                else { return .ignored }
                return .handled
            }
            .onKeyPress(.rightArrow) {
                guard text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      onEmptyRightArrow?() == true
                else { return .ignored }
                return .handled
            }
            .onKeyPress(.escape) {
                onEscape?() == true ? .handled : .ignored
            }
            .onKeyPress(keys: ["p"]) { press in
                guard press.modifiers.contains(.command), let onTogglePin else {
                    return .ignored
                }
                onTogglePin()
                return .handled
            }
            .onKeyPress(keys: ["k"]) { press in
                guard press.modifiers.contains(.command), let onClear else {
                    return .ignored
                }
                onClear()
                return .handled
            }
            .onKeyPress(.upArrow) {
                onMoveSelection?(-1) == true ? .handled : .ignored
            }
            .onKeyPress(.downArrow) {
                onMoveSelection?(1) == true ? .handled : .ignored
            }
    }

    @ViewBuilder
    private var attachButton: some View {
        if let extraAttachMenu {
            Menu {
                Button { onAttachFile() } label: {
                    Label("Attach Files…", systemImage: "paperclip")
                }
                Divider()
                extraAttachMenu()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: cornerStyle ? 12 : 15, weight: .medium))
                    .foregroundStyle(cornerStyle ? Color.secondary : Color.primary.opacity(0.85))
                    .frame(width: cornerStyle ? 26 : 32, height: cornerStyle ? 26 : 32)
                    .background(Color.primary.opacity(0.08), in: Circle())
                    .contentShape(Circle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        } else {
            Button(action: onAttachFile) {
                Image(systemName: "plus")
                    .font(.system(size: cornerStyle ? 12 : 15, weight: .medium))
                    .foregroundStyle(cornerStyle ? Color.secondary : Color.primary.opacity(0.85))
                    .frame(width: cornerStyle ? 26 : 32, height: cornerStyle ? 26 : 32)
                    .background(Color.primary.opacity(0.08), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Attach a file")
        }
    }

    @ViewBuilder
    private var attachedAppChips: some View {
        HStack(spacing: 4) {
            ForEach(attachedAppNames.prefix(5), id: \.self) { name in
                Button {
                    onRemoveApp?(name)
                } label: {
                    ZStack {
                        Group {
                            if let icon = AppContextPicker.icon(forAppNamed: name) {
                                Image(nsImage: icon)
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                            } else {
                                Image(systemName: "app.dashed")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .frame(width: 17, height: 17)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        .opacity(hoveredAppName == name ? 0.22 : 1)

                        if hoveredAppName == name {
                            Image(systemName: "xmark")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(.primary)
                        }
                    }
                    .frame(width: 17, height: 17)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(onRemoveApp == nil)
                .help(onRemoveApp == nil ? name : "Remove \(name)")
                .onHover { hovering in
                    guard onRemoveApp != nil else { return }
                    withAnimation(.easeOut(duration: 0.1)) {
                        hoveredAppName = hovering ? name : nil
                    }
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(Color.accentColor.opacity(0.16), in: Capsule())
    }

    @ViewBuilder
    private var appPickerButton: some View {
        Button {
            if usesInlineAppPicker {
                ChatSlashAppPicker.openInline(text: &text)
            } else {
                showAppPicker = true
            }
        } label: {
            Image(systemName: "app.dashed")
                .font(.system(size: cornerStyle ? 12 : 14))
                .foregroundStyle(.secondary)
                .frame(width: cornerStyle ? 26 : 32, height: cornerStyle ? 26 : 32)
                .background(Color.primary.opacity(0.08), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help("Work with an app")
        .popover(isPresented: $showAppPicker, arrowEdge: .bottom) {
            AppContextPicker(selectedNames: Set(attachedAppNames)) { app in
                onAttachApp(app)
                showAppPicker = false
            }
        }
    }

    /// The Context Dock field's round control, for the corner style.
    private func cornerGlyph(_ symbol: String, tinted: Bool = false) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(tinted ? Color.accentColor : .secondary)
            .frame(width: 26, height: 26)
            .background(
                tinted ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.08),
                in: Circle())
    }
}


// MARK: - App picker

/// Every installed app, searchable, running ones first — the same set the launcher
/// searches. A menu of running apps only was too narrow: "work with Notes" is a
/// reasonable thing to ask before Notes is open.
struct AppContextPicker: View {
    let onPick: (String) -> Void
    /// Apps already attached, so the list can show what is on rather than only offering.
    var selectedNames: Set<String> = []

    @State private var rows: [ScopedAppPickerRow] = []

    var body: some View {
        ScopedAppPickerList(
            rows: rows,
            selectedIDs: Set(selectedNames.map { $0.lowercased() })
        ) { row in
            onPick(row.name)
        }
        .task { rows = ScopedAppPickerRow.allApps() }
    }

    /// The icon for an attached app, wherever it came from. Through the directory rather
    /// than the app catalogue: the catalogue does not carry Finder, so an attached Finder
    /// chip and its sidebar row both drew the dashed placeholder for an app that is
    /// running right there.
    static func icon(forAppNamed name: String) -> NSImage? {
        ChatAppDirectory.all().first {
            $0.name.caseInsensitiveCompare(name) == .orderedSame
        }?.icon
    }
}
