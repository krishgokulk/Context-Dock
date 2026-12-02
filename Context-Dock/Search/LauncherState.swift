// LauncherState.swift
// Context-Dock
//
// Grouped @State value-type structs for DockCore.
// Each struct corresponds to one @State var; SwiftUI diffs them like any other value type.

import AppKit
import Combine
import Foundation
import SwiftUI

// MARK: - Search

struct SearchState {
    var query: String = ""
    var results: [SearchResult] = []
    var grouped: GroupedResults = GroupedResults()
    var selectedIndex: Int? = nil
    var revision: Int = 0
    var resultFingerprint: String = ""
    var pinnedResults: [SearchResult] = []
    var pinnedTitle: String? = nil
    var pinnedTypesToExclude: Set<SearchResult.ResultType> = []
    var appPanelAllItems: [SearchResult] = []
    var isLoadingApps: Bool = false
    var isInSmartMode: Bool = false
    var lastSmartQuery: String = ""
    var isInitialLaunch: Bool = true
    var activeSmartQueryKey: String? = nil
    var contextApp: SearchContextApp? = nil
}

// MARK: - L2

/// The Context Dock chat's conversation, held apart from `L2State` so surfaces other than
/// DockCore can render the same turn.
///
/// The dock remains the only writer: its pipeline produces these messages and nothing else
/// appends to them. What this buys is a second *reader* — the corner App Chat shows the
/// dock's own conversation rather than running a second engine beside it, which is how the
/// two stay identical instead of merely similar.
@MainActor
final class AppChatConversation: ObservableObject {
    static let shared = AppChatConversation()

    @Published var messages: [AIChatMessage] = []
    /// True while the dock's pipeline is running a turn.
    @Published var isLoading = false
    /// Steps for the turn still running, shown above the answer as it arrives.
    @Published var liveSteps: [String] = []
    /// The app the live conversation belongs to, for a surface that did not start it.
    @Published var scopeBundleId: String = ""
    @Published var scopeAppName: String = ""
    /// Connected participants in this Corner conversation (#339). Starts as the single App Pet and
    /// promotes in-place to Combined Chat when the user approves connecting another Pet.
    @Published var participantSet: ParticipantSet = .empty
    /// Active /mods mode for the primary Pet in this Corner conversation (#341).
    @Published var activeModeID: String? = nil
    /// Pending participant connection offer (`+ Messages`) for the active Corner conversation (#339).
    @Published var pendingParticipantRequest: EnableAppRequest? = nil
    /// Files attached to the turn that triggered `pendingParticipantRequest`, preserved so clicking
    /// `Connect <App> to this chat` re-runs the request with the same files attached (#339).
    var pendingTurnFiles: [URL] = []
    /// Rows for the turn still running — one per tool call, recorded where it executed.
    @Published private(set) var liveActivity: [ActivityStep] = []
    /// The finished record, per answer. Keyed by message rather than stored on it: the
    /// dock appends its answer from fifty-odd places, and every one of them would have to
    /// remember to copy the steps across.
    @Published private(set) var activityByMessageID: [UUID: [ActivityStep]] = [:]
    /// Active temporary side thread branched off the current conversation (#333).
    @Published var activeSideThread: SideThreadState? = nil

    private var recorder: ActivityRecorder?
    private var messageCountAtStart = 0

    init() {}

    func effectiveParticipants(fallbackAppName: String? = nil) -> ParticipantSet {
        if !participantSet.isEmpty {
            return participantSet
        }
        let name = (fallbackAppName ?? scopeAppName).trimmingCharacters(in: .whitespacesAndNewlines)
        if let petID = AppPetID(dockBundleID: scopeBundleId) {
            return ParticipantSet([
                ConversationParticipant(
                    petID: petID,
                    displayName: name.isEmpty ? petID.dockBundleID : name)
            ])
        }
        return .empty
    }

    var conversationKind: ConversationKind {
        let effective = effectiveParticipants()
        if effective.count >= 2 {
            return .combined
        }
        if let first = effective.first {
            return .appPet(first.petID)
        }
        return .general
    }

    func headerIdentity(fallbackAppName: String? = nil) -> ConversationHeaderIdentity {
        let effective = effectiveParticipants(fallbackAppName: fallbackAppName)
        let preview =
            pendingParticipantRequest
            ?? messages.last(where: { $0.enableAppRequest != nil })?.enableAppRequest
        return ConversationHeaderIdentity.make(
            kind: conversationKind,
            participants: effective,
            fallbackAppName: fallbackAppName ?? scopeAppName,
            previewChips: preview?.previewChips ?? [])
    }

    /// Extra connected app names beyond the primary `scopeAppName` (#339).
    var extraConnectedAppNames: [String] {
        let primary = scopeAppName.trimmingCharacters(in: .whitespacesAndNewlines)
        return effectiveParticipants().displayNames.filter {
            $0.caseInsensitiveCompare(primary) != .orderedSame
        }
    }

    /// Granted app dictionary (`lowercased name/bundleID -> bundleID`) for `ScopedTurnRunner` (#339).
    var grantedAppsMap: [String: String] {
        var map: [String: String] = [:]
        for participant in effectiveParticipants() {
            let bundleID = participant.petID.dockBundleID
            if !bundleID.isEmpty {
                map[participant.displayName.lowercased()] = bundleID
                map[bundleID.lowercased()] = bundleID
            }
        }
        return map
    }

    /// Synchronizes the Corner conversation's participant set when targeting `bundleId`.
    /// Preserves a promoted Combined Chat when `bundleId` is already one of its connected Pets.
    func syncScope(bundleId: String, appName: String) {
        let trimmedBundle = bundleId.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedName = appName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedBundle.isEmpty else { return }

        if let petID = AppPetID(dockBundleID: trimmedBundle),
            participantSet.count >= 2,
            participantSet.contains(petID)
        {
            scopeBundleId = trimmedBundle
            if !trimmedName.isEmpty { scopeAppName = trimmedName }
            return
        }

        let scopeChanged = scopeBundleId.caseInsensitiveCompare(trimmedBundle) != .orderedSame
        scopeBundleId = trimmedBundle
        if !trimmedName.isEmpty { scopeAppName = trimmedName }
        if scopeChanged || participantSet.isEmpty {
            let scope = GeneralChatScope(dockBundleId: trimmedBundle)
            let loaded = GeneralChatSessionStore.loadParticipants(
                scope: scope, fallbackTitle: trimmedName.isEmpty ? nil : trimmedName)
            participantSet = loaded
            if scopeChanged {
                pendingParticipantRequest = nil
                pendingTurnFiles = []
            }
        }
    }

    func consumeParticipantRequest(_ request: EnableAppRequest) {
        if pendingParticipantRequest == request {
            pendingParticipantRequest = nil
        }
        for index in messages.indices where messages[index].enableAppRequest == request {
            messages[index].enableAppRequest = nil
        }
    }

    // MARK: - Side Thread (sub-conversation branch) (#333)

    func branchSideThread(from message: AIChatMessage? = nil, snippet: String? = nil) {
        let parentMsg = message ?? messages.last
        let derivedSnippet = snippet ?? SideThreadSummarizer.extractTurnSnippet(from: parentMsg)
        let scopeKey = scopeBundleId.isEmpty ? "general" : "app:\(scopeBundleId)"
        activeSideThread = SideThreadState(
            parentMessageID: parentMsg?.id,
            parentTurnSnippet: derivedSnippet,
            parentScopeKey: scopeKey,
            parentUsedPrivateContext: parentMsg?.usedPrivateContext ?? false
        )
    }

    func foldBackSideThread() {
        guard let side = activeSideThread else { return }
        let summary = SideThreadSummarizer.generateFoldBackSummary(
            parentSnippet: side.parentTurnSnippet,
            messages: side.messages
        )
        let summaryMessage = AIChatMessage(role: .assistant, content: summary)
        messages.append(summaryMessage)
        if !scopeBundleId.isEmpty {
            let key = "dock_app_\(scopeBundleId)"
            AppPanelChatStore.shared.save(messages, for: key)
        }
        activeSideThread = nil
    }

    func discardSideThread() {
        activeSideThread = nil
    }

    func sendSideThread(query: String) {
        guard var side = activeSideThread else { return }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !side.isSending else { return }

        let userMsg = AIChatMessage(role: .user, content: trimmed)
        side.messages.append(userMsg)
        side.isSending = true
        side.liveSteps = ["Researching side question…"]
        activeSideThread = side

        let parentSnippet = side.parentTurnSnippet
        let history: [ChatMessage] = [
            ChatMessage(
                role: .assistant, content: "Context from main thread: \(parentSnippet)",
                usedPrivateContext: side.parentUsedPrivateContext ? true : nil)
        ] + side.messages.dropLast().compactMap { msg in
            switch msg.role {
            case .user: return ChatMessage(role: .user, content: msg.content)
            case .assistant:
                return ChatMessage(
                    role: .assistant, content: msg.content,
                    usedPrivateContext: msg.usedPrivateContext ? true : nil)
            case .tool, .approval: return nil
            }
        }

        let bundleID = scopeBundleId
        let appName = scopeAppName

        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let activeScope: GeneralChatScope = bundleID.isEmpty ? .general : .app(bundleId: bundleID)
                let resolvedAppName = appName.isEmpty ? "Context Dock" : appName

                let answer = try await AppScopedChatService.send(
                    scope: activeScope,
                    appName: resolvedAppName,
                    query: trimmed,
                    history: history
                )

                if var currentSide = self.activeSideThread, currentSide.id == side.id {
                    var assistantMsg = AIChatMessage(role: .assistant, content: answer.text)
                    assistantMsg.usedPrivateContext = answer.usedPrivateContext
                    currentSide.messages.append(assistantMsg)
                    currentSide.isSending = false
                    currentSide.liveSteps = []
                    self.activeSideThread = currentSide
                }
            } catch {
                if var currentSide = self.activeSideThread, currentSide.id == side.id {
                    let errorMsg = AIChatMessage(role: .assistant, content: "Error: \(error.localizedDescription)", isError: true)
                    currentSide.messages.append(errorMsg)
                    currentSide.isSending = false
                    currentSide.liveSteps = []
                    self.activeSideThread = currentSide
                }
            }
        }
    }

    /// Starts recording a dock turn. The dock's many entry points run in tasks nothing
    /// binds, so its recorder is the fallback every unbound tool call reports to.
    func beginActivity() {
        recorder?.settle()
        let recorder = ActivityRecorder { steps in
            Task { @MainActor in
                guard AppChatConversation.shared.isRecording else { return }
                AppChatConversation.shared.liveActivity = steps
            }
        }
        self.recorder = recorder
        messageCountAtStart = messages.count
        liveActivity = []
        ActivityRecorder.fallback = recorder
    }

    private var isRecording: Bool { recorder != nil }

    /// Ends the turn: the steps go to the answer it produced — the last assistant message
    /// added since it began — and the live rows go away.
    func finishActivity() {
        guard let recorder else { return }
        recorder.settle()
        let steps = recorder.steps
        if ActivityRecorder.fallback === recorder { ActivityRecorder.fallback = nil }
        self.recorder = nil
        liveActivity = []
        guard !steps.isEmpty,
            let answer = messages.dropFirst(min(messageCountAtStart, messages.count))
                .last(where: { $0.role == .assistant })
        else { return }
        activityByMessageID[answer.id] = steps
    }
}

struct L2State {
    /// Storage moved to `AppChatConversation`; the spelling did not, so the 221 places
    /// that read and write this keep meaning exactly what they meant.
    ///
    /// CAREFUL: a class behind a `@State` struct no longer invalidates the view that owns
    /// it. `DockCore` observes `AppChatConversation.shared` for that reason — without
    /// it the dock's chat stops redrawing, which looks like the model went silent.
    var chatMessages: [AIChatMessage] {
        get { AppChatConversation.shared.messages }
        set { AppChatConversation.shared.messages = newValue }
    }
    var handledApprovalIds: Set<UUID> = []
    var terminalDismissed: Bool = false
    var activeDockSessionKey: String? = nil
    /// Shared with the conversation for the same reason as `chatMessages`: a second
    /// surface has to know a turn is in flight.
    var isLoading: Bool {
        get { AppChatConversation.shared.isLoading }
        set { AppChatConversation.shared.isLoading = newValue }
    }
    /// Truthful, user-visible orchestration activity for Context Dock chat.
    /// This reports app/tool work, never private model reasoning.
    var loadingStatus: String? = nil
    /// Every `loadingStatus` line this turn, kept so the finished answer carries the same
    /// "N steps" disclosure Selection Scope shows. `loadingStatus` is a single live line and
    /// is overwritten by the next stage; this is the history of what was actually done.
    var routerTrace: [String] = [] {
        didSet { AppChatConversation.shared.liveSteps = routerTrace }
    }
    var currentTask: Task<Void, Never>? = nil
    var activeRequestID: UUID? = nil
    var contextExtensions: [ExtensionDiscoveryResult] = []
    var extensionResults: [SearchResult] = []
    var lastAutoRunQuery: String = ""
    var lastAutoRunExtensionID: UUID? = nil
    var lastRunnableQuery: String? = nil
    var appCompletion: AppCompletion? = nil
    var targetApp: ScopedApp? = nil
    var focusedPillIndex: Int? = nil
    var pillNavViaKeyboard: Bool = false
    var chatContextKey: String = ""
    var showResultsPopover: Bool = false
    var showChatPopover: Bool = false
    var chatArmed: Bool = false
    var chatAutoArmedForNoMenuMatch: Bool = false
    var chatDismissed: Bool = false
    var chatDraftAppName: String = ""
    var chatDraftBundleId: String = ""
}

// MARK: - AI Mode

struct AIModeState {
    var isActive: Bool = false
    var messages: [AIChatMessage] = []
    var isLoading: Bool = false
    /// When the in-flight request started, so a dead one can be told from a slow one.
    ///
    /// `isLoading` is only ever cleared by an answer arriving or the surface being left, so
    /// a request that never returns leaves it true forever — and every later Return is
    /// swallowed by the guard that reads it, silently, with the question still in the field.
    var loadingStartedAt: Date? = nil
    /// Live agentic-loop status shown beside the typing indicator
    /// ("Searching app tools…", "Running search_items via Artifacts…").
    var loadingStatus: String? = nil
    /// Tool chips collected during the current request, attached to the final answer.
    var pendingToolChips: [String] = []
    var pendingEvidenceReceipts: [DoraXActionReceipt] = []
    /// The typed record of a turn that executed something, set by the path that ran it.
    /// Where this is present it is the source of the message's receipts; the loose fields
    /// above still carry the paths that have no execution record to hand over.
    var pendingWorkflowResult: GeneralChatWorkflowResult? = nil
    var pendingSubjectiveEvaluation: SubjectiveEvaluation? = nil
    /// Ordered routing steps for the current request ("Matching 31 actions…", "Best path: …").
    /// Attached to the answer so the trace survives the loading indicator disappearing.
    var routerTrace: [String] = []
    /// Minimal DoraX Action Chat execution state (planner stages + discovered routes +
    /// chosen route). Nil when no action is in flight. Deliberately tiny — a launcher
    /// progress strip, not an IDE "thinking" log.
    var actionProgress: ActionProgress? = nil
    var currentTask: Task<Void, Never>? = nil
    var streamingId: UUID? = nil
    var attachments: [URL] = []
    // Selection Scope chat context — the selected text / files / page URL the conversation is
    // grounded in. Injected into every message of the session so the AI always answers about
    // the user's current selection (webpage, document, files, …).
    var selectionText: String? = nil
    var selectionFiles: [URL] = []
    var selectionURL: String? = nil
    // Awaiting user confirmation before sending an AI result via Share (two-step "Send via X?").
    var pendingShare: PendingSelectionShare? = nil
    // Awaiting confirmation for a composed email draft ("summarise this and mail it to X"):
    // the content is written first, then offered. Never sent without the user's click.
    var pendingEmailDraft: PendingSelectionEmail? = nil
    // Set when a query targeted an app the user hasn't selected — the answer bubble shows a
    // one-tap "Enable <app> for this chat" button that adds it to the picker and re-runs.
    var pendingEnableApp: EnableAppRequest? = nil
    /// Routes offered for the current answer, rendered as buttons on it.
    var pendingActionChoices: [ActionChoice] = []
}

/// A two-phase delivery request: the router recognised "do X to this, then mail it to
/// someone", so the content is generated in the chat first and the recipient is remembered
/// until it exists. `body` is filled in from the finished answer, never guessed.
struct PendingSelectionEmail: Equatable {
    let to: String
    let subject: String
    var body: String = ""
}

struct PendingSelectionShare: Equatable {
    let text: String
    let destination: String
}

/// A one-tap offer to scope the chat to an app the user asked about but hasn't selected.
///
/// Carries every app the request named, not only the first. "Create a note of all the open
/// tabs in Safari" is one piece of work across two apps, and enabling one of them leaves the
/// chat unable to do the job — the cross-app planner needs both in scope before it runs at
/// all, so a single-app offer turned a workflow into a list of Notes commands.
struct EnableAppRequest: Equatable {
    struct AppRef: Equatable {
        let name: String
        let bundleId: String
    }

    let name: String
    let bundleId: String
    let query: String
    /// The other apps the same sentence named, enabled by the same tap.
    var companions: [AppRef] = []

    /// Every app this offer would enable, the primary first.
    var allApps: [AppRef] {
        [AppRef(name: name, bundleId: bundleId)] + companions
    }

    /// "Notes", or "Notes and Safari", or "Notes, Safari and Mail" — what the button says it
    /// will do, so a tap that changes the scope of a conversation says so first.
    var appsSentence: String {
        let names = allApps.map(\.name)
        guard names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + (names.last ?? "")
    }

    /// Ordered, deduplicated `ConversationParticipant`s represented by this request (#339).
    var participants: [ConversationParticipant] {
        let items = allApps.compactMap {
            ConversationParticipant(bundleID: $0.bundleId, displayName: $0.name)
        }
        return ParticipantSet(items).participants
    }

    /// Preview chip labels (`+ Messages`, `+ Notes`) shown before another Pet's context or
    /// capabilities enter the thread (#339).
    var previewChips: [String] {
        participants.map { "+ \($0.displayName)" }
    }

    var previewBadgeText: String {
        previewChips.joined(separator: " ")
    }

    func actionButtonTitle(for kind: ConversationKind) -> String {
        switch kind {
        case .general:
            return "Use \(appsSentence) for this turn"
        case .appPet, .combined:
            return "Connect \(appsSentence) to this chat"
        }
    }
}

/// One route the user can pick when several fit the request equally well.
///
/// The alternatives used to be printed into the answer as a bullet list, which asked a
/// question the user could not answer by clicking — they had to read the options and retype
/// their intent. `id` is the candidate's id, so the pick executes the exact route that was
/// offered rather than re-resolving from text.
struct ActionChoice: Identifiable, Equatable {
    let id: String
    let title: String
    let routeLabel: String
    let appName: String?
}

/// Tiny planner-progress model for General AI Chat's DoraX Action Chat pipeline. Ordered
/// stage labels with a completed count (first N done, the next is active); an optional
/// discovered-route checklist under "Discovering capabilities"; and the chosen route +
/// reason. Rendered as a compact strip, never a scrolling log.
struct ActionProgress: Equatable {
    var steps: [String] = []
    var completedCount: Int = 0
    var discovered: [String] = []
    var selectedRoute: String? = nil
    var selectedReason: String? = nil
    var failed: Bool = false

    /// Append a stage (if new) and mark everything up to and including the previous one done.
    mutating func advance(to label: String) {
        if let idx = steps.firstIndex(of: label) {
            completedCount = idx
        } else {
            completedCount = steps.count
            steps.append(label)
        }
    }

    /// Mark every stage complete (terminal "Done").
    mutating func finish() { completedCount = steps.count }
}

// MARK: - Frontmost App

struct FrontmostAppState {
    var name: String = ""
    var bundleID: String = ""
    var icon: NSImage? = nil
    var isSectionExpanded: Bool = false
    var lastSwitchDate: Date = .distantPast
}

// MARK: - Active Selection

/// The current meaningful selection the user has in another app.
/// "Meaningful" = >3 chars for text (filters cursor-position noise), any file, any URL.
enum ActiveSelection: Equatable {
    case text(String)
    case files([URL])
    case url(String)

    var label: String {
        switch self {
        case .text(let t): return String(t.prefix(50))
        case .files(let urls):
            return urls.count == 1 ? urls[0].lastPathComponent : "\(urls.count) files selected"
        case .url(let u): return URL(string: u)?.host ?? String(u.prefix(40))
        }
    }
}

// MARK: - Scoped App

struct ScopedApp {
    var name: String
    var bundleId: String
    var icon: NSImage?
}

extension ScopedApp: Equatable {
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.bundleId == rhs.bundleId && lhs.name == rhs.name
    }
}

// MARK: - App Completion

struct AppCompletion: Equatable {
    var appName: String
    var bundleId: String
    var ghost: String
    var actionQuery: String
}

// MARK: - Global Context Activation

struct GlobalContextActivation: Equatable {
    var autoActivated: Bool
    var frozenText: String?
    var frozenFullText: String?
    var frozenIcon: String?
    var sourceBundleId: String?
    var frozenFilePaths: [String]

    static let manual = GlobalContextActivation(autoActivated: false)

    init(
        autoActivated: Bool,
        frozenText: String? = nil,
        frozenFullText: String? = nil,
        frozenIcon: String? = nil,
        sourceBundleId: String? = nil,
        frozenFilePaths: [String] = []
    ) {
        self.autoActivated = autoActivated
        self.frozenText = frozenText
        self.frozenFullText = frozenFullText
        self.frozenIcon = frozenIcon
        self.sourceBundleId = sourceBundleId
        self.frozenFilePaths = frozenFilePaths
    }
}
