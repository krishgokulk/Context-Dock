// AppChatPromptModel.swift
// Context-Dock
//
// Ask the frontmost app something without leaving it: a hotkey puts an input field in the
// corner shell, alongside the clipboard and the shelf.
//
// This is the frontmost app chat. It answers here, and it is the dock's chat — not a
// second one that resembles it.
//
// The turn runs through Context Dock's own pipeline and the answer lands in
// `AppChatConversation`, which the dock writes and this reads. Nothing about routing,
// grounding, or approval is reimplemented here, so the two cannot drift: they are the
// same conversation shown in two places.

import AppKit
import Combine
import Foundation

/// One thing the frontmost app can do, offered before the user has typed anything.
struct AppChatSuggestion: Identifiable, Equatable {
    enum Kind: Equatable {
        case action
        case skill
        case tool
    }

    let icon: String
    let title: String
    let kind: Kind
    /// A proactive Pet suggestion (#343) says why it surfaced and can be dismissed or muted.
    var detail: String? = nil
    var proactiveID: UUID? = nil
    var id: String { proactiveID?.uuidString ?? "\(title)-\(icon)" }
}

/// What is actually behind the selection — `AppChatSelectionScope` is only ever a count
/// and an icon, and showing the selection in place needs something to show.
enum AppChatSelectionContent: Equatable {
    case text(String)
    case files([URL])
}

enum AppChatPromptPhase: Equatable {
    case hidden
    /// Shrunk to the frontmost app's own icon, holding whatever was typed.
    case mini
    /// Global Context at rest: the field folded away, the running apps and the pins
    /// standing as a dock. Nothing typed, nothing waiting.
    case dock
    /// The input field alone: the user is writing a question.
    case prompt
    /// The input plus what this app can do, which is how it opens.
    case suggesting
    /// The conversation.
    case chat
    var isVisible: Bool { self != .hidden }
    /// Every one of these draws the same input row; only what sits under it differs.
    var showsInput: Bool { self == .prompt || self == .suggesting || self == .chat }
}

/// Whether the pointer resting on the field's pills may fold the field into the big bar.
///
/// Only when the pointer chose it. Typing from the resting bar opens the field and gathers
/// the bar's icons into the pill — under a pointer that has not moved — and the first letter
/// is still on its way into the field, so the "only an empty field folds" rule passed and the
/// field collapsed mid-word (owner 2026-09-27).
enum DockHoverFoldGate {
    /// The field's own opening morph, plus a beat.
    static let afterOpening: TimeInterval = AppChatPromptMetrics.dockMorphDuration + 0.2
    /// Someone typing is not reaching for the bar.
    static let afterTyping: TimeInterval = 1.2

    static func allows(now: Date, openedAt: Date?, typedAt: Date?, textPending: Bool) -> Bool {
        if textPending { return false }
        if let openedAt, now.timeIntervalSince(openedAt) < afterOpening { return false }
        if let typedAt, now.timeIntervalSince(typedAt) < afterTyping { return false }
        return true
    }
}

@MainActor
final class AppChatPromptModel: ObservableObject {
    /// How long an untouched prompt waits. Matches the clipboard card: nothing in this
    /// corner outlives the user's attention.
    static let idleDwell: TimeInterval = 5
    /// How long the badge holding an unfinished question waits after that.
    static let miniDwell: TimeInterval = 8
    /// How long the untouched "what this app can do" list stays up before the field
    /// closes back to just itself — the dock's own results sheet doesn't show at all
    /// until the arrow keys ask for it, and this offer is the same kind of thing.
    static let suggestionsDwell: TimeInterval = 2
    /// How long an untouched, empty Global field waits before folding into the dock.
    static let dockDwell: TimeInterval = 2

    /// Read through a closure so a test can flip it without touching UserDefaults. The
    /// key is the General settings toggle; absent means on.
    var autoShrinkEnabled: () -> Bool = {
        UserDefaults.standard.object(forKey: "autoShrinkInputField") as? Bool ?? true
    }

    /// Whether running apps appear in the strip. Read through a closure so tests
    /// do not depend on the developer Mac's live UserDefaults setting.
    var showRunningAppsEnabled: () -> Bool = {
        AppDelegate.isHostingTests ? true : AppSettings.shared.showRunningApps
    }

    /// Running apps the user took off the strip this session. Not persisted: like an icon
    /// dragged out of the Dock while its app runs, it comes back next launch.
    @Published var hiddenRunningBundleIDs: Set<String> = []

    /// What the pointer is over in the strip, for the card above it. An app answers with
    /// its windows; a pinned file, folder or command answers with what it is.
    @Published var hoveredStripTarget: DockHoverTarget? {
        didSet { scheduleWindowRowUpdate() }
    }
    /// What that card is showing, once the pointer has rested long enough. The strip sets
    /// `hoveredStripTarget` on every icon; this follows it after 250 ms and lets go 150 ms
    /// after the pointer has left both the icon and the card.
    @Published private(set) var dockPreviewTarget: DockHoverTarget? {
        didSet {
            // Expanded belongs to the card that was expanded; the next one opens at its
            // own size.
            if dockPreviewTarget != oldValue { pinPreviewExpanded = false }
        }
    }
    /// A pin card the user pinned open. The pointer moving over other icons, or away, no
    /// longer puts it away; unpinning hands the slot back to the hover.
    @Published private(set) var pinnedPreviewPinID: UUID?
    /// The pin card grown by its expand control (`DockPinPreviewMetrics.folderExpanded`).
    @Published private(set) var pinPreviewExpanded = false
    /// Whether the result sheet expands horizontally to display the preview side panel.
    /// Defaults to false (compact single-column mode matching input width like Siri).
    @Published var isSidePanelExpanded = false
    /// Active full-sheet file submode (`Preview`, `Selection Scope`, `Search in File`,
    /// or `User Actions`) rendered inside the result sheet with Raycast-style input chrome.
    @Published var fileSubmode: FileSheetSubmodeState?
    var fileSubmodeExtensionTask: Task<Void, Never>?
    var fileSubmodeExtensionGeneration = UUID()
    var isInFileSubmode: Bool { fileSubmode != nil }
    private var windowRowTask: Task<Void, Never>?
    private var pointerInWindowRow = false

    /// The app whose windows the row is showing, if that is what is up.
    var windowRowBundleID: String? {
        if case .app(let bundleID) = dockPreviewTarget { return bundleID }
        return nil
    }

    /// The pin whose card is up, if that is what is up.
    var previewPinID: UUID? {
        if case .pin(let id) = dockPreviewTarget { return id }
        return nil
    }

    /// A pinned plugin whose panel is open above its tile — a tap in the widget asked for it.
    /// Takes the same slot as the hover cards and wins over them while it is up: a card the
    /// user opened is not put away by the pointer passing over the next icon.
    @Published var pluginCardPinID: UUID?

    @Published private(set) var phase: AppChatPromptPhase = .hidden
    @Published var query = ""
    /// The app the question is about, captured when the prompt opened — not read live,
    /// because opening the prompt is itself an app switch.
    @Published private(set) var appName = ""
    @Published private(set) var appBundleID = ""
    /// What this app can do, shown before anything is typed.
    @Published private(set) var suggestions: [AppChatSuggestion] = []
    /// The app's own menu commands matching what is typed, ranked by the dock's rule.
    /// See `AppChatMenuBrowsing`.
    @Published var menuMatches: [AXMenuItem] = []
    /// Which row the arrow keys are on, or nil when the user has not chosen one.
    ///
    /// Starts nil deliberately. With a row preselected, Enter ran a command when the user
    /// had typed a question — the list is an offer, and taking it should be something you
    /// do, not something that happens because you did not avoid it.
    @Published var focusedMenuIndex: Int?
    /// Which of the field's pills Tab and ←/→ have highlighted, or nil while the caret is
    /// the field's. An index into `globalMatchIcons`. See `DockKeyRules.pillRow`.
    @Published var focusedPillIndex: Int?
    /// Every command the app offers, read once per app rather than per keystroke.
    var allMenuItems: [AXMenuItem] = []
    /// What this app's adapter declares it can do — curated, unlike the menus.
    var adapterActions: [AdapterAction] = []
    /// The one list the card draws: actions and commands ranked together.
    @Published var rows: [AppChatRow] = []
    /// The classified intent of the current query, updated on every keystroke.
    @Published var queryIntent: QueryIntentArchetype = .navigational
    /// Inline ghost completion suffix (gray text after what the user typed).
    /// Nil when no prefix match exists or the query is conversational with no local hit.
    @Published var ghostText: String?
    /// Whether the "Show Results" capsule is visible below the input bar.
    /// True when the query is conversational and has no high-confidence local match.
    @Published var showResultsCapsule = false
    /// What the app has selected right now — carried by the question, so it is shown.
    @Published private(set) var selection: AppChatSelectionScope?
    /// The content behind `selection` — `AppChatSelectionScope` itself is only ever a
    /// label and an icon, never enough to actually preview what would be carried.
    @Published private(set) var selectionContent: AppChatSelectionContent?
    /// The selection icon was clicked: this session's own surface is standing in for the
    /// separate Selection Scope card, showing what is selected in place of the app's own
    /// suggestions rather than opening a second card stacked on top of this one.
    @Published private(set) var isShowingSelectionScope = false
    /// Global Context only: the dock's own top match for what is typed, and the matching
    /// app icons it shows beside the field. Resolved by the dock's coordinator so the two
    /// surfaces agree on what "the best match" means.
    @Published private(set) var globalTopMatch: GlobalContextTopMatch?
    @Published private(set) var globalMatchIcons: [MatchDockIcon] = []
    @Published private(set) var globalOverflowCount = 0
    /// What the field widens for: its running-app pills. The pins are not in the field —
    /// they are the strip's trailing region, which stays on screen while the field is up.
    /// The icons the field holds beside it: Safari's tab pills in a Safari scope, else the
    /// running apps. What the field's width is sized for.
    /// The icons the field keeps room for. In a Safari scope the field leads with the app's
    /// chip rather than the magnifier, and that chip is counted as pill slots too.
    var promptIconCount: Int {
        globalMatchIcons.count + (showsTabBar ? AppChatPromptMetrics.appFieldChromeSlots : 0)
    }
    /// The tabs behind the Safari scope's icons, by icon id.
    var tabsByIconID: [String: SafariTab] = [:]
    /// The app's pins behind its bar's leading icons, by icon id.
    var appPinsByIconID: [String: DockPin] = [:]
    /// How many lines the field's text takes, one to three (`DockFieldLines`, #189). Read
    /// by the shell's size, so the field grows upward and the window hit-tests the same.
    @Published var fieldLines = 1
    static let livePanelOpenKey = "cornerLivePanelOpen"

    /// The Context Dock's panel beside the conversation (#191).
    /// Remembers the user's toggle state across launches: if the user toggled it off,
    /// it stays off on launch until the user explicitly toggles it back on. Defaults to false.
    @Published var livePanelOpen: Bool = {
        (pinStore.object(forKey: livePanelOpenKey) as? Bool) ?? false
    }() {
        didSet {
            Self.pinStore.set(livePanelOpen, forKey: Self.livePanelOpenKey)
        }
    }
    /// The text field's frame in the corner's hosting view (top-left origin). Not published:
    /// only the swipe monitor reads it, and a redraw per layout pass would be for nothing.
    var inputFrame: CGRect = .zero

    /// The app's own bar: a Safari scope's open tabs take the running apps' place in the
    /// Global shell — the strip of big icons at rest, the small pill in the field (owner
    /// 2026-09-25: "exactly like Global"). Any other app's Context Dock gets the same bar
    /// once it has pins (task 4b): the bar is the app's own things, and those are its pins.
    var showsTabBar: Bool {
        guard !isGlobalScope else { return false }
        // Show the app bar only when the user has actually pinned something for this app —
        // browsers included: their tabs appear in the chat sheet, not beside the input
        // (owner 2026-11-03).
        // Finder walking a folder is not a dock; otherwise Finder — in front or stepped into
        // from Global — is its own Context Dock and rests like any app's (owner 2026-10-09).
        let hasDistinctPin = dockPins.pins(forApp: appBundleID).contains { pin in
            if case .app(let pinnedBundleID) = pin.kind,
                pinnedBundleID.caseInsensitiveCompare(appBundleID) == .orderedSame
            {
                return false
            }
            return true
        }
        return isAppContextDock && !isFinderFileSearch && hasDistinctPin
    }
    /// The pins the strip shows: Global's, never an app bar's — that bar is the app's own
    /// things, and its own pins are the leading icons of the bar itself (`tabStripIcons`).
    var stripPins: [DockPin] { showsTabBar ? [] : dockPins.pins }
    /// The Global shell — resting as the big dock and opening back into the field. Global
    /// Context's, and an app bar's (owner 2026-09-26): idle, an app folds into a big bar of
    /// its pins and tabs the way Global folds into its running apps.
    var usesDockShell: Bool { isGlobalScope || showsTabBar }
    /// The field is fitted to its own content rather than to the strip's width. Every app
    /// scope, the app bar's included: open, it is the compact field (owner 2026-09-26:
    /// "stay compact" — the field used to take the big bar's width and looked large one
    /// moment and small the next). Only Global's field shares its strip's width.
    var fitsField: Bool { !isGlobalScope }
    /// How many of the app bar's icons the field makes room for; the rest scroll sideways
    /// inside the pill rather than widening the field or becoming +N.
    static let appBarVisibleIcons = 5
    /// The frontmost app's own chat — its Context Dock, Finder's included — rather than
    /// Global, a CLI tool or an extension's panel.
    var isAppContextDock: Bool {
        !isGlobalScope && !appBundleID.isEmpty && !isCLIScope
            && scopedExtension == nil && scopedCommand == nil && scopedPlugin == nil
            && scopedV3Command == nil
    }
    /// Global's height: Global Context and every app's Context Dock are one bar (owner
    /// 2026-09-25: "why is the Context Dock smaller than Global Context?").
    var usesDockHeight: Bool { isGlobalScope || showsTabBar }
    /// The field carries the small pill of the strip's icons.
    var showsFieldPills: Bool { isSearchField || showsTabBar }
    /// Every running app, uncut — what the strip draws from. `globalMatchIcons` is this
    /// list trimmed to what fits beside the field.
    @Published private(set) var allRunningIcons: [MatchDockIcon] = []
    /// This scope was entered from Global, so leaving it goes back there rather than to the
    /// frontmost app.
    @Published var returnsToGlobalScope = false
    /// The clipboard history the board shows. The shared one; a test hands in its own.
    lazy var clipboardBoard: ClipboardPanelModel = ClipboardPanelController.shared.model
    /// The field is filtering the clipboard, whose board stands over it — an overlay on
    /// whatever scope is underneath, which is left untouched for Back to return to.
    var isClipboardScope: Bool { clipboardBoard.isBoardOpen }
    /// Guards async Finder results against the keystroke that overtook them.
    var finderSearchGeneration = 0
    var globalFileSearchGeneration = 0
    /// True once the user moves list focus with ↑/↓ after the last query edit, allowing Space
    /// to toggle the right-side file preview without hijacking Space mid-word while typing.
    var arrowedIntoListSinceLastEdit = false
    /// The folder Finder's front window shows — the Desktop when no window is open — read
    /// for Finder's Context Dock (`finderFrontFolderRows`). Nil until the first read lands.
    var finderFrontFolder: URL?
    var finderFolderReadAt: Date = .distantPast
    /// Global sections opened past their first rows with "Show N more"; a new query closes
    /// them again (#258 G4).
    var expandedGlobalSections: Set<String> = []
    /// The row listed first under "Top Hit" (S2), when one plainly answers the query.
    var globalTopHitID: String?
    /// What was typed and taken before (S5). Under tests each model starts empty and in
    /// memory: no test writes the user's picks or sees another test's.
    lazy var pickMemory: GlobalPickMemory = AppDelegate.isHostingTests ? GlobalPickMemory(file: nil) : .shared
    /// Where a pick was made: Global, or the app whose list it was — so one app's pick never
    /// reorders another's, even for an action two adapters share an id with.
    var pickScope: String { isGlobalScope ? "global" : appBundleID }
    /// Where the front folder is read from. A test swaps it; the app asks Finder.
    var readFinderFrontFolder: @Sendable () async -> URL? = { await FinderFrontFolder.read() }
    /// Whether a Finder window is on screen (`finderShowsDesktopOnly`). A test swaps it.
    var finderHasWindowOnScreen: () -> Bool = { FinderFrontFolder.hasWindowOnScreen() }
    /// Where a Dock row's search document is found (`scopeDocument(for:)`). A test swaps it.
    var searchDocumentLookup: (String) -> GlobalSearchService.SearchDocument? = {
        GlobalSearchService.shared.document(withID: $0)
    }
    /// Where a plugin's manifest is found. A test swaps it.
    var pluginManifestLookup: (String) -> PluginManifest? = {
        PluginRegistry.shared.plugin(id: $0)?.globalSearchManifest
    }
    /// The folders → has stepped into in the Finder scope, outermost first. Empty while the
    /// scope is a search. Backspace on an empty field climbs back out one at a time (C11, B3).
    @Published var finderBrowseStack: [URL] = []
    /// The Global Context query and focused row ID before → stepped into a folder, so ← / ⌫
    /// out of the outermost folder restores Global Context seamlessly.
    var savedGlobalFolderOrigin: (query: String, focusedID: String?)?
    /// The Global Extension this scope is showing, drawn in the board above the field.
    @Published var scopedExtension: UserGlobalExtension?
    /// The Global Command this scope is showing — Quick Note, Currency Converter, the rest
    /// of Settings → Integrations → Global → Commands.
    @Published var scopedCommand: SystemCommand?
    /// The plugin this scope is showing, its panel drawn in the board above the field — from
    /// Global search, as a strip pin's card already was (owner 2026-09-28, inventory D6).
    @Published var scopedPlugin: PluginManifest? {
        didSet {
            pluginListKeys = scopedPlugin?.views.panel?.root.component == "list" ? PluginListKeys() : nil
        }
    }
    private(set) var pluginListKeys: PluginListKeys?
    /// Active `.doraxpack` v3 command running inside the unified 680 × 440 Result Sheet.
    @Published var scopedV3Command: DoraxBoundCommand?
    /// What the panel's assistant has been asked and has answered, while this scope is up.
    @Published var panelConversation: [ChatMessage] = []
    @Published var isAskingPanel = false
    /// The line above them: "5 actions · 2 skills · 1 built-in tools · 3 cli tools".
    @Published private(set) var capabilitySummary = ""

    /// The dock's conversation, not a copy of it.
    var messages: [AIChatMessage] { conversation.messages }
    var isAnswering: Bool { conversation.isLoading }
    var liveSteps: [String] { conversation.liveSteps }
    /// Files the question should carry.
    @Published var attachments: [URL] = []
    /// The user said "stay". Nothing times the surface out while this holds.
    /// Whether the corner chat starts pinned. A toggle that reset itself every relaunch was
    /// not a preference — it was a button that occasionally worked, so pressing it wrote the
    /// choice down rather than only holding it in memory for as long as this object exists.
    @Published private(set) var isPinned = AppChatPromptModel.pinStore.bool(
        forKey: AppChatPromptModel.pinnedDefaultsKey)
    /// The app's settings card is open in the result board (the chip opens it, owner
    /// 2026-10-07). The user is reading it, so the idle clock stops while it is open and
    /// starts again when it closes.
    @Published var isShowingScopeCard = false {
        didSet {
            guard isShowingScopeCard != oldValue else { return }
            if isShowingScopeCard { cancel() } else { touch() }
        }
    }

    /// Where the pin preference lives. The app's own defaults — except under the test
    /// suite, which runs inside a copy of this app and so shares its domain: a developer
    /// who had pinned their own corner made every model the suite built start pinned, and
    /// a pinned model ignores `standDown`. Half a dozen tests across three files read
    /// "expected .mini, got .prompt" for weeks and were filed as an idle-timer flake. The
    /// test script names a separate suite in `CONTEXT_DOCK_DEFAULTS_SUITE`; nothing else
    /// sets it, so the app never sees it.
    static let pinStore: UserDefaults = {
        if let suite = ProcessInfo.processInfo.environment["CONTEXT_DOCK_DEFAULTS_SUITE"],
            let store = UserDefaults(suiteName: suite)
        {
            return store
        }
        return .standard
    }()

    /// A question is out and its answer has not arrived. The transcript legitimately goes
    /// empty in between, so the card holds rather than reading that as "nothing here".
    private var awaitingAnswer = false
    private var answerWatchdog: Task<Void, Never>?
    /// How long a handed-over question may stay unanswered before the card gives up. Long
    /// enough for a model to start speaking, short enough that a lost question is visibly
    /// lost rather than a card that sits there.
    private static let answerGrace: TimeInterval = 12

    private(set) var isStandDownArmed = false
    private(set) var isPointerInside = false
    var hasPresentedConversation = false
    private let conversation: AppChatConversation
    let globalResultSource: GlobalContextResultSource
    /// Safari's open tabs, as the shared tab manager last read them. Tests replace it.
    var tabSource: () -> [SafariTab] = {
        // A quit Safari has no tabs, whatever the cache last held. Otherwise the last list
        // read, however old: a 45-second limit turned it into no tabs at all, and the bar
        // opened with its pins and nothing else (owner 2026-09-26). Opening and folding the
        // bar ask for a fresh read, which replaces it a moment later.
        NSRunningApplication.runningApplications(withBundleIdentifier: BrowserTabList.safariBundleID)
            .isEmpty ? [] : SafariTabManager.shared.cachedTabs(maxAge: .infinity)
    }
    /// The page Safari is showing, which leads the pills. Tests replace it.
    var currentTabURL: () -> String? = { SafariTabManager.shared.lastSelectedTab()?.url }
    /// Shows a tab in Safari. Tests replace it so they never script the user's Safari.
    var switchTab: (SafariTab) -> Void = { SafariTabManager.shared.switchTo($0) }
    /// Where pins live. Tests hand in their own so they never touch the user's pins.
    var dockPins: DockPinStore = .shared
    /// Loads a page in the app a pinned tab belongs to, when that tab is no longer open.
    /// Tests replace it.
    var openPage: (URL, String) -> Void = { url, bundleID in
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        else { NSWorkspace.shared.open(url); return }
        NSWorkspace.shared.open(
            [url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }
    /// The consent gate a pinned menu command passes before it runs — the same one every
    /// menu click the AI makes goes through. Tests replace it.
    var askMenuConsent: ([String], String, String) async -> Bool = { path, bundleID, name in
        await AppAdapterManager.shared.ensureMenuConsent(
            path: path, targetBundleId: bundleID, appName: name)
    }
    /// Runs a menu path in this scope's app once consent is settled. Tests replace it.
    var performMenuPath: (([String]) -> Void)? = nil
    /// Reads Safari's tabs again, then calls back. Tests replace it so they never script
    /// the user's Safari.
    var refreshTabCache: (@escaping @MainActor () -> Void) -> Void = { done in
        SafariTabManager.shared.refreshCachedTabsIfNeeded { _ in done() }
    }
    private var standDownTask: Task<Void, Never>?
    private var conversationObservation: AnyCancellable?
    private var proactiveObservation: AnyCancellable?
    /// The app's own suggestions, kept apart from the Pet's proactive ones laid over them.
    private var appSuggestions: [AppChatSuggestion] = []
    private var messagesObservation: AnyCancellable?
    private var selectionObservation: AnyCancellable?
    private var globalResultsObservation: AnyCancellable?
    private var runningAppsObservation: AnyCancellable?
    private var clipboardPillObservation: AnyCancellable?
    private var shelfObservation: AnyCancellable?

    /// Whether the Drop Shelf's icon is in the row (`DropShelfVisibility`), read from the one
    /// shelf. A seam, so a test decides without driving the process-wide store.
    var shelfVisible: @MainActor () -> Bool = {
        DropShelfVisibility.shows(
            itemCount: DropShelfStore.shared.items.count,
            phase: DropShelfController.shared.presentation.phase)
    }

    /// The row's shelf, as the field, the strip and the keys read it.
    var showsShelf: Bool { shelfVisible() }
    private var pinPillObservation: AnyCancellable?
    /// Guards against the reconfirming read below feeding straight back into the sink
    /// that triggered it — `refreshSelectionForCurrentScope` publishes through the same
    /// reader this observation reads, so calling it from inside the sink without this
    /// would re-enter itself on every publish it makes.
    private var isReconfirmingSelection = false
    /// Half-written questions, kept per scope so a walk between them loses nothing.
    private var drafts: [String: String] = [:]

    var onPhaseChange: ((AppChatPromptPhase) -> Void)?
    /// → on a file row: the corner opens that file's Selection card. Returns whether it did.
    var onStepIntoFile: ((URL) -> Bool)?
    /// A Global Context row acted on an app, and that app appears to have taken the front a
    /// moment later — args are (name, bundleID). The corner reads this as "follow me there",
    /// not as an incidental background switch to ignore.
    var onAppLaunchedFromGlobalContext: ((String, String) -> Void)?
    /// Leaving a selected Pet or step-in scope back to Global Context.
    var onLeaveScopeForGlobal: (() -> Void)?

    var selectionReader: AppChatSelectionReading
    var runningAppsSource: RunningAppsSourcing

    init(
        conversation: AppChatConversation? = nil,
        globalResultSource: GlobalContextResultSource? = nil,
        selectionReader: AppChatSelectionReading? = nil,
        runningAppsSource: RunningAppsSourcing? = nil
    ) {
        let source = conversation ?? AppChatConversation.shared
        self.conversation = source
        self.globalResultSource = globalResultSource ?? .shared
        self.selectionReader = selectionReader ?? (AppDelegate.isHostingTests ? FakeAppChatSelectionReader() : AXContextReader.shared)
        self.runningAppsSource = runningAppsSource ?? (
            AppDelegate.isHostingTests
                ? FixedRunningAppsSource.defaultTestFixture
                : WorkspaceRunningAppsSource()
        )
        globalResultsObservation = self.globalResultSource.updates.sink { [weak self] in
            guard let self, self.isSearchField, self.phase.showsInput else { return }
            let focusedID = self.focusedRow?.id
            self.updateMenuMatches()
            self.focusedMenuIndex = focusedID.flatMap { id in self.rows.firstIndex { $0.id == id } }
        }
        conversationObservation = source.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
        // A briefing arrives a moment after its app does, and a dismissal on the detached Pet
        // must clear the strip too: one suggestion state, every view.
        proactiveObservation = AppPetSuggestionCoordinator.shared.$activeSuggestions
            .dropFirst()
            .sink { [weak self] active in
                guard let self else { return }
                self.showSuggestions(self.appSuggestions, proactive: active)
            }
        // The dock switches the conversation one hop after the corner asks it to, so a
        // scope change reads the *outgoing* app's messages, goes to .chat, and is then
        // left holding a full-height card with nothing in it. Watch the messages
        // themselves and step back to the field when they go.
        messagesObservation = source.$messages.sink { [weak self] incoming in
            self?.followConversation(messages: incoming)
        }
        // The selection changes under the corner while it is open — the user highlights
        // something and then asks about it, which is the whole point of the surface.
        selectionObservation = self.selectionReader.contextPublisher
            .receive(on: RunLoop.main)
            .sink { [weak self] context in
                guard let self, !self.isReconfirmingSelection else { return }
                // Global Context is scoped to no app in particular — `adoptScope` gives it
                // an empty bundle id on purpose — so matching against `appBundleID` the way
                // every other scope does could never pass, and the selection button had no
                // way to be anything but permanently nil there. What it means instead is
                // "whatever is selected in whichever real app is out there right now" — so
                // it trusts the reader's own bundle id, the same one `.appActivated`
                // already keeps pointed at a real app and never at us.
                let scopedTo =
                    self.isGlobalScope
                    ? (context.bundleId == Bundle.main.bundleIdentifier ? "" : context.bundleId)
                    : self.appBundleID
                let next = AppChatSelectionScope.from(context: context, scopedTo: scopedTo)
                if next == nil, self.selection != nil {
                    // A live event just claimed the selection is gone. That is either a
                    // real deselection, or the same race `refreshSelectionOnly` and
                    // `updateFocusedElement` already guard against — a read that came
                    // back empty because our own window just took key focus, not because
                    // the user deselected anything. This is the one path that skipped
                    // that check, which is what made the icon appear correctly on open
                    // and then erase itself moments later. One more explicit, targeted
                    // read before believing a passive event over what this session
                    // already knew — off the stack this sink is running on, since that
                    // read publishes right back through the reader this sink observes.
                    self.isReconfirmingSelection = true
                    DispatchQueue.main.async { [weak self] in
                        guard let self else { return }
                        self.refreshSelectionForCurrentScope()
                        self.isReconfirmingSelection = false
                    }
                    return
                }
                self.applySelection(from: context, scopedTo: scopedTo)
            }
        // The dock's own running-app row refreshes the instant an app launches or quits —
        // it watches `NSWorkspace` directly rather than waiting for the next keystroke.
        // This pill row reads the same running apps but only ever recomputed them when
        // typing changed, so a switch made anywhere but this field never showed up in it.
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        runningAppsObservation = Publishers.Merge(
            workspaceCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification),
            workspaceCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] _ in
            guard let self else { return }
            self.updateGlobalTyping(for: self.query)
        }
        // Same staleness, one copy away: the clipboard pill leads this row precisely
        // because copying is the thing that just happened, but nothing here noticed a
        // copy until the next keystroke recomputed the row anyway.
        pinPillObservation = Publishers.Merge(
            DockPinStore.shared.$pins.map { _ in () },
            DockPinStore.shared.$appPins.map { _ in () }
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] _ in
            guard let self else { return }
            self.updateGlobalTyping(for: self.query)
        }
        clipboardPillObservation = ClipboardPanelController.shared.model.$entries
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.updateGlobalTyping(for: self.query)
            }
        // The shelf comes and goes with what it holds and with a drag (owner 2026-10-06):
        // the row, and the shell measured from it, follow.
        shelfObservation = Publishers.Merge(
            DropShelfStore.shared.$items.map { _ in () },
            DropShelfController.shared.presentation.$phase.map { _ in () }
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] _ in self?.objectWillChange.send() }
    }

    /// Set by `AppChatMenuBrowsing` as the user types in Global Context.
    ///
    /// Takes the running apps whole and cuts them here, because the two surfaces that draw
    /// them do not want the same number. Beside a 372-point field four icons fit and the
    /// rest are `+N`; the strip is a dock as wide as the screen, and cutting to four before
    /// it ever saw the list is why it stopped growing at four apps however much room stood
    /// empty beside it. `DockStripPlan` does the strip's own cutting, against the width it
    /// actually has.
    func setGlobalTyping(
        top: GlobalContextTopMatch?, running: [MatchDockIcon],
        fieldCapacity: Int = AppChatPromptMetrics.matchIconBaseCount
    ) {
        globalTopMatch = top
        allRunningIcons = running
        globalMatchIcons = Array(running.prefix(max(1, fieldCapacity)))
        globalOverflowCount = max(running.count - globalMatchIcons.count, 0)
    }

    /// Point the surface at a scope. The scope's identity stays `private(set)` — only the
    /// model may change what it is about — and this is the one door.
    ///
    /// Each scope keeps its own half-written question. App Chat and Global Context share
    /// this one model, so without that a walk from one to the other threw away whatever the
    /// user had typed — and walking back did not bring it home.
    func adoptScope(
        name: String, bundleID: String, suggestions: [AppChatSuggestion] = [],
        summary: String = ""
    ) {
        let outgoing = scopeKey
        let incoming = Self.scopeKey(name: name, bundleID: bundleID)
        let isEnteringGlobal = incoming == Self.scopeKey(name: Self.globalScopeName, bundleID: "")
        let leavingChat = outgoing != incoming && phase == .chat
        if outgoing != incoming {
            if !appBundleID.isEmpty, conversation.scopeBundleId.isEmpty, !conversation.messages.isEmpty {
                conversation.scopeBundleId = appBundleID
                conversation.scopeAppName = appName
            }
            drafts[outgoing] = query
            query = drafts[incoming] ?? ""
            // The answer being waited for belonged to the scope being left.
            stopAwaitingAnswer()
            // So did a conversation on screen or put away by its ⌄.
            hasPresentedConversation = false
            isConversationHidden = isEnteringGlobal
            // A folder walk belongs to the Finder scope it was taken in.
            finderBrowseStack = []
            savedChatCache = nil
        }
        appName = name
        appBundleID = bundleID
        showSuggestions(suggestions)
        capabilitySummary = summary
        if leavingChat || isEnteringGlobal {
            set(restingInputPhase)
        }
    }

    /// What a scope is called when it holds a draft. The bundle id where there is one, the
    /// name otherwise — Global Context has no bundle id and is still a scope.
    private var scopeKey: String { Self.scopeKey(name: appName, bundleID: appBundleID) }

    private static func scopeKey(name: String, bundleID: String) -> String {
        bundleID.isEmpty ? name : bundleID
    }

    // MARK: - Opening

    func summon(
        app name: String,
        bundleID: String = "",
        suggestions: [AppChatSuggestion] = [],
        summary: String = ""
    ) {
        // The app in front's own Context Dock, not one stepped into from Global: a flag left
        // from an earlier step-in swallowed every sideways swipe here (owner 2026-10-09).
        returnsToGlobalScope = false
        savedGlobalFolderOrigin = nil
        clearScopedPanel()
        adoptScope(
            name: name, bundleID: bundleID, suggestions: suggestions, summary: summary)
        isShowingSelectionScope = false
        refreshSelectionForCurrentScope()
        loadMenuItems()
        // The running-app pills used to be a Global Context-only concept. They are really
        // "what else is running, and where can this field take me next" — true of this
        // scope too, and the dock's own equivalent shows them here as well.
        updateGlobalTyping(for: "")
        set(restingInputPhase)
        armForIdle()
    }

    /// The reader's snapshot, refreshed against whichever app this session's selection
    /// should reflect right now — opening a scope is itself an app switch, so without this
    /// the snapshot could still be of whatever the reader last saw, and the selection
    /// button either showed a stale selection or none at all until the next unrelated AX
    /// event happened to refresh it. `runAdapterAction` already does this for the same
    /// reason; nothing that opens a scope did before this.
    ///
    /// Global Context has no one app to refresh against — `adoptScope` gives it an empty
    /// bundle id on purpose — so it reads whichever real app the menu bar says owns the
    /// screen right now instead, the same resolver the hotkey path already trusts to never
    /// resolve to us.
    func refreshSelectionForCurrentScope() {
        let ownBundleID = Bundle.main.bundleIdentifier ?? ""
        if !AppDelegate.isHostingTests {
            if isGlobalScope {
                let menuOwner = AppDelegate.shared?.menuBarOwningUserFacingApplication()
                let previousApp = AppDelegate.shared?.previousFrontmostApp
                if let app = menuOwner ?? previousApp,
                    app.bundleIdentifier != ownBundleID
                {
                    selectionReader.refreshLightweight(from: app)
                    selectionReader.refreshSelectionOnly(from: app, includeFinderFiles: true)
                }
            } else if !appBundleID.isEmpty,
                let app = NSWorkspace.shared.runningApplications.first(where: {
                    $0.bundleIdentifier == appBundleID && !$0.isTerminated
                })
            {
                selectionReader.refreshLightweight(from: app)
                selectionReader.refreshSelectionOnly(from: app, includeFinderFiles: true)
            }
        }
        let context = selectionReader.current
        // The Corner just took AX focus — the reader holds our own empty context.
        // Don't clear any existing selection; the observation sink will update it
        // once the async refresh delivers the prior app's selection.
        if isGlobalScope, context.bundleId == ownBundleID { return }
        let scopedTo = isGlobalScope ? context.bundleId : appBundleID
        applySelection(from: context, scopedTo: scopedTo)
    }

    /// Sets `selection` and `selectionContent` together — the two must never disagree, or
    /// the icon could promise a selection the in-place view then has nothing to show.
    private func applySelection(from context: AXContext, scopedTo bundleID: String) {
        selection = AppChatSelectionScope.from(context: context, scopedTo: bundleID)
        guard selection != nil else {
            selectionContent = nil
            return
        }
        if !context.selectedFilePaths.isEmpty {
            selectionContent = .files(context.selectedFilePaths.map { URL(fileURLWithPath: $0) })
        } else if let text = context.selectedText?.trimmingCharacters(in: .whitespacesAndNewlines),
            !text.isEmpty
        {
            selectionContent = .text(text)
        } else {
            selectionContent = nil
        }
    }

    /// The selection icon, clicked: show what is selected in place of this session's own
    /// suggestions, rather than opening the separate Selection Scope card on top of it.
    func toggleSelectionScope() {
        guard selection != nil || isShowingSelectionScope else { return }
        isShowingSelectionScope.toggle()
        // The chip sits right above the field either way; the suggestions board sitting
        // above that too was three things stacked for what should read as one small
        // addition to the composer, not a second board's worth of attention.
        if isShowingSelectionScope, phase == .suggesting { set(.prompt) }
        touch()
    }

    /// Esc back out of the in-place selection view — to whatever this session was showing
    /// before, not a dismiss. Returns false when there was nothing to back out of, so the
    /// key keeps its other meanings.
    @discardableResult
    func leaveSelectionScope() -> Bool {
        guard isShowingSelectionScope else { return false }
        isShowingSelectionScope = false
        touch()
        return true
    }

    /// The field, alone. It used to open on the app's suggestions whenever there were any,
    /// on the theory that a blank field asks the user to guess what the app can do — and
    /// what that produced was a sheet of 224 rows over a field nobody had typed into, gone
    /// again two seconds later. The owner asked not to see it (2026-09-16). The list is
    /// still there: ↓ opens it (`moveMenuFocus`), the same door the dock's own results
    /// sheet has, and the capability summary under the field still says what is in scope.
    private var restingInputPhase: AppChatPromptPhase {
        if isInFileSubmode { return .suggesting }
        let typed = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        // Inside a folder the listing is what the step went to fetch, typed filter or not.
        if isFinderScope, !finderBrowseStack.isEmpty { return .suggesting }
        // "/" opens its list of apps by itself; Return takes the first (owner 2026-10-10).
        if slashAppFilter != nil { return rows.isEmpty ? .prompt : .suggesting }
        // Finder's typed list opens by itself, under its Ask AI row — Return still asks; the
        // arrows choose a file or command (owner 2026-10-09).
        if showsAskAIRow { return rows.isEmpty ? .prompt : .suggesting }
        // A window snapshot occupies the board even with no rows to list, and so does an
        // extension's own interface.
        if showsWindowSnapshot || showsExtensionPanel { return .suggesting }
        // The chip's card is the sheet's right half, the app's commands its left: it opens
        // and stays open while the card is up (owner 2026-10-16), rather than floating alone.
        if isShowingScopeCard, !isGlobalScope, !rows.isEmpty { return .suggesting }
        // A scope stepped into from Global shows only what it found. With nothing found the
        // field rests alone rather than opening an empty board. An *app* stepped into from
        // Global never reaches this line — it answers with its window snapshot above — so
        // what this governs is Finder and a CLI tool, where the rows are the thing the step
        // went to fetch: the search results, the tool's subcommands.
        // An app stepped into from Global rests as its own Context Dock: the field alone, ↓
        // opens its actions (owner 2026-10-07: "don't show the launch sheet").
        if isAppStepIn { return .prompt }
        if returnsToGlobalScope { return rows.isEmpty ? .prompt : .suggesting }
        // Attaching a file is composing a question about it. A list open over that is
        // answering something the user has already stopped asking.
        if !attachments.isEmpty { return .prompt }
        // Once the sheet is open (the user arrowed into it), typing keeps it open while
        // matching rows exist; clearing the field closes it (owner 2026-10-12).
        if phase == .suggesting, typed, !rows.isEmpty { return .suggesting }
        // A list the user arrowed open stays open while they are still standing in it —
        // this is also asked when a live menu read lands, and that must not close what was
        // just opened. The focused row is what "still in it" means, and it is why the rule
        // reads it rather than the phase alone: a list opened to pick "Library" out of what
        // was typed stayed open after the row ran, and `rows` had meanwhile been rebuilt
        // for the now-empty field — so what stood over that field was every action the app
        // has, 174 of them, which is the sheet the owner asked not to see wearing a
        // different coat. Taking a row or asking a question lets go of the focus, and the
        // list goes with it.
        if phase == .suggesting, focusedMenuIndex != nil, !rows.isEmpty { return .suggesting }
        // Nothing else opens the list by itself: not a scope-in, not a cleared field, not
        // a detached file, not the pointer coming back to the badge. Only the arrows.
        return .prompt
    }

    // MARK: - Controls

    /// Pinning is the user saying "stay", so the clock stops entirely rather than being
    /// reset — a pinned surface is not waiting for attention, it has been given some.
    /// The pick-one buttons the newest answer is offering — a route it could take, or a
    /// specialist it could ask.
    ///
    /// Shown as a card above the composer rather than as buttons inside the transcript, the
    /// way the clipboard panel stacks its preview: a decision the turn is waiting on belongs
    /// where the eye already is, not somewhere the user has to scroll back to.
    var pendingChoices: [ActionChoice] {
        guard !isAnswering, let last = messages.last, last.role == .assistant else { return [] }
        return last.actionChoices
    }

    /// The turn belongs to the dock's pipeline, so the choice does too.
    func pick(_ choice: ActionChoice) {
        NotificationCenter.default.post(
            name: .appChatPromptPickAction, object: nil,
            userInfo: ["choiceID": choice.id, "title": choice.title])
    }

    func togglePin() {
        isPinned.toggle()
        // Only here, not wherever this session happens to reset the in-memory flag (idling
        // out, dismissing): a toggle is the user stating a preference, an idle timeout is
        // not them changing their mind about it.
        Self.pinStore.set(isPinned, forKey: Self.pinnedDefaultsKey)
        if isPinned {
            cancel()
        } else {
            armForIdle()
        }
    }

    /// Not private: tests reset this key explicitly so one test's pin does not leak into
    /// the next — `UserDefaults.standard` is one real domain shared by the whole process.
    static let pinnedDefaultsKey = "cornerChatPinned"

    /// Stop the turn that is running.
    ///
    /// The turn belongs to the dock's pipeline, so this asks for the same reason clearing
    /// does — and a request that arrives after the turn already finished is simply ignored
    /// on the other side.
    /// The chat sheet put away — by its ⌄ (owner 2026-10-08), or ⌫ / ↓ on the empty field
    /// (2026-10-16): the conversation is kept, a turn keeps running, and the field's ⌃ or ↑
    /// brings it back (`showConversation`).
    @Published var isConversationHidden = false

    @discardableResult
    func hideConversation() -> Bool {
        guard phase == .chat else { return false }
        stopAwaitingAnswer()
        hasPresentedConversation = false
        focusedMenuIndex = nil
        isConversationHidden = true
        set(restingInputPhase)
        touch()
        return true
    }

    /// This app has a conversation that is not on screen — put away, or there from before
    /// (a scope reached by "/" or from Global): what the field's ⌃ and ↑ bring back, always
    /// on offer (owner 2026-10-16). Another app's messages still in the shared conversation
    /// for a moment after a switch are not this app's.
    var hasConversationToShow: Bool {
        guard phase.showsInput, phase != .chat, !isGlobalScope else { return false }
        if isAnswering { return true }
        let owner = conversation.scopeBundleId
        return !messages.isEmpty && (owner.isEmpty || owner == appBundleID)
    }

    /// This app has a chat from earlier visits: the sheet shows only the visit it is in
    /// (`AppPanelChatStore.beginSession`) and the chat window keeps the rest. Read from disk
    /// once per app.
    var hasSavedChat: Bool {
        // Not while a chat is on screen: there is nothing to bring back.
        guard !isGlobalScope, !appBundleID.isEmpty, phase != .chat else { return false }
        if let cached = savedChatCache, cached.bundleID == appBundleID { return cached.exists }
        let exists = !GeneralChatSessionStore.load(scope: .app(bundleId: appBundleID)).isEmpty
        savedChatCache = (appBundleID, exists)
        return exists
    }
    private var savedChatCache: (bundleID: String, exists: Bool)?

    /// The field's ⌃ and ↑: this visit's conversation, else the app's earlier one — both in
    /// the sheet, never a window (owner 2026-10-16).
    @discardableResult
    func openChat() -> Bool {
        showConversation() || showSavedChat()
    }

    /// The app's earlier conversation, brought into the sheet. The sheet normally holds one
    /// visit (`AppPanelChatStore.beginSession`); this visit is made to span the whole history,
    /// so saving the sheet keeps it whole instead of writing the older messages twice.
    @discardableResult
    func showSavedChat() -> Bool {
        guard hasSavedChat,
            let key = GeneralChatSessionStore.dockPanelKey(.app(bundleId: appBundleID))
        else { return false }
        AppPanelChatStore.shared.beginSession(for: key, at: .distantPast)
        conversation.scopeBundleId = appBundleID
        conversation.scopeAppName = appName
        conversation.messages = AppPanelChatStore.shared.load(for: key)
        return showConversation()
    }

    @discardableResult
    func showConversation() -> Bool {
        guard hasConversationToShow else { return false }
        isConversationHidden = false
        isShowingScopeCard = false
        hasPresentedConversation = true
        set(.chat)
        touch()
        return true
    }

    /// Explicitly opens the conversation chat sheet for the active scope (#342),
    /// even before the first message is sent in this session.
    @discardableResult
    func forceOpenChat() -> Bool {
        guard !isGlobalScope else { return false }
        if openChat() { return true }
        isConversationHidden = false
        isShowingScopeCard = false
        hasPresentedConversation = true
        set(.chat)
        touch()
        return true
    }

    func cancelTurn() {
        guard isAnswering else { return }
        NotificationCenter.default.post(name: .appChatPromptCancel, object: nil)
        touch()
    }

    /// Start the app-scoped conversation over.
    ///
    /// `AppChatConversation` has one writer and this is not it: the dock's pipeline produces
    /// those messages, so clearing them is a request to the dock rather than something the
    /// corner does behind its back.
    func newConversation() {
        NotificationCenter.default.post(name: .appChatPromptNewChat, object: nil)
        query = ""
        attachments = []
        hasPresentedConversation = false
        stopAwaitingAnswer()
        set(restingInputPhase)
        touch()
    }

    func attach(_ url: URL) {
        guard !attachments.contains(url) else { return }
        attachments.append(url)
        syncListPhase()
        touch()
    }

    func detach(_ url: URL) {
        attachments.removeAll { $0 == url }
        syncListPhase()
        touch()
    }

    /// Typing is attention: it puts the clock back rather than making the prompt immortal.
    /// It also puts the suggestion list away — a typed question is not a browse — and
    /// brings it back if the field is cleared again.
    func queryChanged() {
        pluginListKeys?.clear()
        lastTypedAt = Date()
        arrowedIntoListSinceLastEdit = false
        // Text → empty: the user cleared what they were looking for, so the sheet goes with
        // it. Letting go of the highlighted row is what lets the resting phase close it.
        let typedNow = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if hadTypedQuery, !typedNow { focusedMenuIndex = nil }
        hadTypedQuery = typedNow
        expandedGlobalSections = []
        // Typing is the caret's: the pills leave the field while anything is typed.
        focusedPillIndex = nil
        guard phase.isVisible else { return }
        updateMenuMatches()
        syncListPhase()
        touch()
    }

    /// The pill's height comes from its phase, so the phase has to follow the list — which
    /// can also arrive *after* typing, when the live menu read lands.
    func syncListPhase() {
        // Not from the dock: a list refresh — the menu read landing after a tab switch —
        // opened the field under a click on the big bar (owner 2026-09-26: it opens on
        // hover, not on a click). The dock opens by hover, typing or the magnifier only.
        guard phase.isVisible, phase != .chat, phase != .dock else { return }
        set(restingInputPhase)
    }

    /// The card follows the conversation in both directions.
    ///
    /// Only the drop existed, and it took the card away from the question that had just
    /// been asked: entering a scope with no history of its own — a CLI tool, an app never
    /// chatted with — makes the dock start a fresh session, and a fresh session publishes
    /// an empty transcript one hop after the question is handed over. The card went back to
    /// being a list of subcommands, and when the answer landed nothing put it back, so the
    /// tool looked like it had ignored the question entirely.
    private func followConversation(messages incoming: [AIChatMessage]) {
        guard !isGlobalScope else { return }
        if incoming.isEmpty {
            // Our own question emptied it. Hold the card until the turn either shows up or
            // gives up, rather than treating the clear as "there is nothing here".
            guard !awaitingAnswer else { return }
            dropChatPhaseWithoutAConversation(messages: incoming)
            return
        }
        guard awaitingAnswer else { return }
        awaitingAnswer = false
        answerWatchdog?.cancel()
        answerWatchdog = nil
        hasPresentedConversation = true
        guard phase.isVisible else { return }
        set(.chat)
    }

    /// A conversation surface with no conversation and no turn running is a field.
    ///
    /// Guards the gap between asking for a scope change and the dock performing it, which
    /// is where the empty card came from.
    private func dropChatPhaseWithoutAConversation(messages incoming: [AIChatMessage]) {
        guard phase == .chat, incoming.isEmpty, !isAnswering else { return }
        hasPresentedConversation = false
        set(restingInputPhase)
    }

    /// Stop waiting for an answer, and let the ordinary rules take the card back.
    private func stopAwaitingAnswer() {
        awaitingAnswer = false
        answerWatchdog?.cancel()
        answerWatchdog = nil
    }

    /// A question that never reaches a turn must not leave an empty card standing forever.
    private func armAnswerWatchdog() {
        answerWatchdog?.cancel()
        answerWatchdog = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.answerGrace * 1_000_000_000))
            guard !Task.isCancelled, let self, self.awaitingAnswer else { return }
            self.awaitingAnswer = false
            self.dropChatPhaseWithoutAConversation(messages: self.messages)
        }
    }

    /// Any interaction puts the clock back, unless the surface is pinned.
    func cancelIdleTimer() {
        cancel()
    }

    func touch() {
        // A dock has no clock to put back.
        guard !isPinned, !isAnswering, !isShowingScopeCard, !isInFileSubmode,
            phase.isVisible, phase != .dock
        else { return }
        armForIdle()
    }

    func hoverBegan() {
        guard phase.isVisible else { return }
        isPointerInside = true
        // Coming back reopens the conversation if there is one.
        if phase == .mini {
            set(hasPresentedConversation ? .chat : restingInputPhase)
        }
        cancel()
    }

    func hoverEnded() {
        guard phase.isVisible else { return }
        isPointerInside = false
        touch()
    }

    /// Follow the live frontmost-app scope while this corner entry point is visible. The
    /// shared dock handler switches the actual conversation before this chooses which
    /// presentation to show, so the corner never owns a parallel per-app history.
    /// The app's suggestions with this Pet's proactive ones (#343) on top.
    private func showSuggestions(
        _ base: [AppChatSuggestion], proactive active: [AppPetSuggestion]? = nil
    ) {
        appSuggestions = base
        guard let petID = AppPetID(dockBundleID: appBundleID) else {
            suggestions = base
            return
        }
        let proactive = (active ?? AppPetSuggestionCoordinator.shared.activeSuggestions)
            .filter { $0.petID == petID }
            .map {
                AppChatSuggestion(
                    icon: "sparkles", title: $0.title, kind: .action,
                    detail: $0.provenance.trigger.summary, proactiveID: $0.id)
            }
        suggestions = proactive + base
    }

    func frontmostAppDidChange(
        app name: String,
        bundleID: String,
        suggestions: [AppChatSuggestion],
        summary: String
    ) {
        guard phase.isVisible, !bundleID.isEmpty, bundleID != appBundleID else { return }
        // A scope the user chose is not the frontmost app's to take. Global Context, a tool,
        // an app stepped into from Global — clicking away from any of them used to swap the
        // field to whatever came forward, losing the place the user had picked.
        guard !isGlobalScope, !returnsToGlobalScope else { return }
        // Kept open is kept on its app (owner 2026-09-26): the pin holds the dock awake and
        // on the app it was pinned in, whatever comes forward after.
        guard !isPinned else { return }
        // A resting dock stays resting: it follows the new app without opening. The next app
        // coming forward as one quits popped the field open (owner 2026-10-14).
        let wasResting = phase == .dock
        let wasMini = phase == .mini
        let wasChat = phase == .chat
        query = ""
        attachments = []
        appName = name
        appBundleID = bundleID
        showSuggestions(suggestions)
        capabilitySummary = summary
        Self.changeScope(app: name, bundleID: bundleID)
        applySelection(from: selectionReader.current, scopedTo: bundleID)
        isShowingSelectionScope = false
        stopAwaitingAnswer()
        hasPresentedConversation = !messages.isEmpty
        if wasResting {
            cancel()
            set(.dock)
            return
        }
        // A folded badge is resting too: it follows the new app without opening. Switching
        // apps with the badge up popped the field — or a whole conversation — open over the
        // app the user had just gone to (owner 2026-11-11). Its own clock still puts it away.
        if wasMini { return }
        // An open field stays a field: the new app's earlier conversation is one click away,
        // not something to unfold over the app the user just went to (owner 2026-11-11).
        // Only a conversation that was already open carries over to the new app's.
        set(wasChat && hasPresentedConversation ? .chat : restingInputPhase)
        if isPinned || isPointerInside {
            cancel()
        } else {
            armForIdle()
        }
    }

    // MARK: - Standing down

    /// One step smaller. An idle prompt shrinks to the frontmost app's own icon rather
    /// than a generic dot, so the corner still says which app it is about, and it keeps
    /// any half-written question for whoever comes back for it.
    func standDown() {
        // The clipboard board is a deliberate ask, held until Back or a paste.
        guard !isPinned, !isPointerInside, !isAnswering, !isClipboardScope, !staysOpenWhenIdle
        else { return }
        switch phase {
        case .suggesting where !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty:
            // Results for what is typed stay up while it is typed, as Spotlight's do: idling
            // closed them mid-word, and the field rebuilt under the caret and selected the
            // text (owner 2026-10-12). Emptying the field or Esc still closes them.
            break
        case .suggesting:
            // The dock's own results sheet does not show at all until the arrow keys ask
            // for it; this offer is the same kind of thing, so idling closes it back to
            // just the field rather than shrinking the whole thing down to a badge over
            // an offer nobody asked to see again.
            set(.prompt)
            armForIdle()
        case .prompt where !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty:
            // Words in the field are the user mid-question, not an abandoned surface: it
            // stays open until they send, clear it, or dismiss it (owner 2026-09-27: "don't
            // hide if input is in the field"). It used to shrink to the app's icon here.
            break
        case .prompt where canRestAsDock:
            // The dock has no timer of its own: it stays until Esc, a click outside, or a
            // Space switch, the way the Dock does.
            set(.dock)
        case .prompt, .chat:
            set(.mini)
            arm(after: Self.miniDwell)
        case .mini:
            dismiss()
        case .dock, .hidden:
            break
        }
    }

    /// An empty Global field with the setting on is the only thing that rests as a dock.
    /// Centred like Spotlight: the field stays a field — no folding into a strip, no idle
    /// shrink — until it is closed.
    var staysOpenWhenIdle = false

    var canRestAsDock: Bool {
        !staysOpenWhenIdle && usesDockShell
            && query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && autoShrinkEnabled()
    }

    /// The strip's running section: the dock's own running pills, minus the removed ones.
    /// Returns empty when the user has disabled running app visibility in settings.
    var stripIcons: [MatchDockIcon] {
        guard showRunningAppsEnabled() else { return [] }
        return allRunningIcons.filter { icon in
            guard let bundleID = icon.bundleID else { return true }
            return !hiddenRunningBundleIDs.contains(bundleID)
        }
    }

    func hideRunningApp(_ bundleID: String) {
        hiddenRunningBundleIDs.insert(bundleID)
    }

    /// The tools at the strip's end, in the order they are drawn, shelf last. The corner's
    /// own affordances — the clipboard when a copy just happened, the selection when there is
    /// one, the result of an action for a few seconds after it ran — and then the Drop Shelf,
    /// while it holds something or a drag is in flight (`DropShelfVisibility`).
    func dockTools(clipboardVisible: Bool, feedbackVisible: Bool = false) -> [DockToolKind] {
        // An app bar is the app's own things (owner 2026-09-25) — plus, at its end after the
        // pins and tabs, a copy's clipboard icon for its few seconds and the selection icon
        // while something is selected (owner 2026-09-26). No action results.
        DockTools.row(
            showsTabBar: showsTabBar, clipboard: clipboardVisible, selection: selection != nil,
            feedback: feedbackVisible, shelf: showsShelf)
    }

    /// How many of those there are, which the strip's width is measured for.
    func dockToolCount(clipboardVisible: Bool, feedbackVisible: Bool = false) -> Int {
        dockTools(clipboardVisible: clipboardVisible, feedbackVisible: feedbackVisible).count
    }

    /// The first printable character brings the field back and lands in it. Anything the
    /// field would have done with the key itself — arrows, Return, Esc — is not this.
    @discardableResult
    func expandFromDock(seeding text: String?) -> Bool {
        guard phase == .dock else { return false }
        set(.prompt)
        if let text, !text.isEmpty {
            // A draft the pointer folded away is kept (`restAsDockNow(keepsDraft:)`): the
            // key carries on from it rather than replacing it.
            query += text
            queryChanged()
        }
        armForIdle()
        return true
    }

    /// Puts the plugin card away however it came up. A tapped-open card is closed by
    /// forgetting the tap; a hover-opened one by letting go of the hover, so it stays away
    /// until the pointer leaves the icon and comes back — the pointer is still on the icon
    /// that opened it, and a card that came straight back would read as the × misfiring.
    func dismissPluginCard() {
        pluginCardPinID = nil
        windowRowTask?.cancel()
        dockPreviewTarget = nil
    }

    func togglePinPreviewPinned(_ id: UUID) {
        pinnedPreviewPinID = pinnedPreviewPinID == id ? nil : id
        if pinnedPreviewPinID == nil { scheduleWindowRowUpdate() }
    }

    func togglePinPreviewExpanded() {
        pinPreviewExpanded.toggle()
    }

    /// What the card slot shows: a pinned card wins over whatever the pointer is on.
    nonisolated static func previewTarget(
        hovered: DockHoverTarget?, pinnedPin: UUID?
    ) -> DockHoverTarget? {
        if let pinnedPin { return .pin(id: pinnedPin) }
        return hovered
    }

    /// Puts away the card above the strip — windows, pin preview — and leaves the strip up.
    /// An app quit from its window row takes the row with it; the dock stays where it was.
    func dismissDockPreview() {
        windowRowTask?.cancel()
        hoveredStripTarget = nil
        dockPreviewTarget = nil
        pointerInWindowRow = false
    }

    func windowRowHovered(_ inside: Bool) {
        pointerInWindowRow = inside
        if inside { windowRowTask?.cancel() } else { scheduleWindowRowUpdate() }
    }

    private func scheduleWindowRowUpdate() {
        windowRowTask?.cancel()
        let target = hoveredStripTarget
        let delay: TimeInterval = target == nil ? 0.15 : 0.25
        // The app's windows are captured during the dwell, so the card opens on them.
        let snapshots = AppWindowSnapshotService.shared
        if case .app(let bundleID) = target { snapshots.refreshWindows(bundleID: bundleID) }
        windowRowTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            if target == nil, self.pointerInWindowRow { return }
            if case .app(let bundleID) = target {
                // Never an empty card (owner 2026-10-08: "No windows" over a pinned web app):
                // wait out the capture, briefly, and open only on windows to show — or on
                // the Screen Recording ask, which is worth a card.
                var waited = 0
                while snapshots.isCapturingWindows(for: bundleID), waited < 12 {
                    try? await Task.sleep(nanoseconds: 50_000_000)
                    waited += 1
                }
                guard !Task.isCancelled else { return }
                if !Self.windowCardHasContent(
                    windows: snapshots.windowSnapshots(for: bundleID).count,
                    capturing: snapshots.isCapturingWindows(for: bundleID),
                    denied: snapshots.isDenied)
                {
                    self.dockPreviewTarget = Self.previewTarget(
                        hovered: nil, pinnedPin: self.pinnedPreviewPinID)
                    return
                }
            }
            self.dockPreviewTarget = Self.previewTarget(
                hovered: target, pinnedPin: self.pinnedPreviewPinID)
        }
    }

    /// Pure: whether an app's windows card has anything to show — windows, the capture still
    /// running, or the Screen Recording ask. "No windows" alone is not a card.
    nonisolated static func windowCardHasContent(windows: Int, capturing: Bool, denied: Bool)
        -> Bool
    {
        windows > 0 || capturing || denied
    }

    /// ← on an empty Global field folds it now rather than waiting out the dwell.
    @discardableResult
    func foldToDock() -> Bool {
        guard phase == .prompt, canRestAsDock, !isPinned, !isAnswering else { return false }
        cancel()
        set(.dock)
        return true
    }

    /// Straight to the dock, whatever "fold on its own" says: auto-hide's edge summons the
    /// resting strip, the way the macOS Dock shows its icons — typing is what opens the field.
    /// `keepsDraft`: the pointer resting on the apps asked for the dock, typed text or not
    /// (owner 2026-10-08: "nothing happens while split"); the draft stays for the field's
    /// return. Everything else still refuses a typed field.
    @discardableResult
    func restAsDockNow(keepsDraft: Bool = false) -> Bool {
        guard usesDockShell, !isAnswering,
            keepsDraft || query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return false }
        cancel()
        set(.dock)
        return true
    }

    /// The pointer rested on an app bar's pill: show the big bar of its pins and tabs at
    /// once (owner 2026-09-26), as resting on Global's small pill does. Asked for by hand,
    /// so "keep open" does not refuse it — that setting is about not folding on its own.
    /// When the field last opened out of the bar, and when it was last typed in — what
    /// `DockHoverFoldGate` asks before a hover folds it.
    private var fieldOpenedAt: Date?
    private var lastTypedAt: Date?
    /// Whether the field held text at the last keystroke, to tell clearing it from an empty
    /// field that was arrowed open.
    private var hadTypedQuery = false

    var hoverMayFold: Bool {
        DockHoverFoldGate.allows(
            now: Date(), openedAt: fieldOpenedAt, typedAt: lastTypedAt,
            textPending: FieldCaret.isWaitingForFocus)
    }

    @discardableResult
    func expandAppBar() -> Bool {
        guard showsTabBar, usesDockShell, phase == .prompt, !isAnswering,
            query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return false }
        cancel()
        set(.dock)
        return true
    }

    /// → on the dock does what → on an empty Global field does: step into the first
    /// running app. The caller falls through to the presentation's own right-arrow when
    /// there is nothing to step into.
    @discardableResult
    func arrowRightFromDock() -> Bool {
        guard phase == .dock else { return false }
        guard scopeIntoFirstRunningApp() else { return false }
        if phase == .dock {
            set(.prompt)
            syncListPhase()
        }
        return true
    }

    /// Switching Space is leaving, and the question was about an app on the screen the
    /// user walked away from.
    func userLeftTheSpace() {
        isPointerInside = false
        if !isPinned { armForIdle() }
    }

    func dismiss() {
        cancel()
        if fileSubmode != nil {
            fileSubmode = nil
            CornerDockController.shared.selection.isSheetSubmode = false
            CornerDockController.shared.selection.dismiss()
        }
        windowRowTask?.cancel()
        dockPreviewTarget = nil
        hoveredStripTarget = nil
        pluginCardPinID = nil
        query = ""
        suggestions = []
        capabilitySummary = ""
        attachments = []
        isPinned = false
        hasPresentedConversation = false
        stopAwaitingAnswer()
        set(.hidden)
    }

    // MARK: - Sending

    /// Asks. The turn runs on Context Dock's pipeline — the same code the dock's own
    /// chat uses — and the answer arrives in the shared conversation this renders.
    @discardableResult
    func submit() -> Bool {
        let question = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !isAnswering else { return false }

        // Handle /side command (#333).
        if question.lowercased().hasPrefix("/side") {
            let sideQuery = String(question.dropFirst(5)).trimmingCharacters(in: .whitespacesAndNewlines)
            AppChatConversation.shared.branchSideThread(from: AppChatConversation.shared.messages.last)
            focusedMenuIndex = nil
            query = ""
            attachments = []
            hasPresentedConversation = true
            isConversationHidden = false
            set(.chat)
            touch()
            if !sideQuery.isEmpty {
                AppChatConversation.shared.sendSideThread(query: sideQuery)
            }
            return true
        }

        // Open Conversations Board via slash command (#334).
        if question.lowercased() == "/conversations" || question.lowercased() == "/history" {
            openConversationsBoard()
            query = ""
            return true
        }

        // Open Capabilities & Skills Browser via slash command (#335).
        if question.lowercased() == "/skills" || question.lowercased() == "/capabilities" {
            openCapabilitiesSkillsBrowser()
            query = ""
            return true
        }

        // Global Context AI queries route to General Chat (Dora's Mac-wide conversation)
        if isGlobalScope {
            query = ""
            attachments = []
            focusedMenuIndex = nil
            CornerDockController.shared.chatPresentation.showGeneral(seeding: question)
            return true
        }

        Self.handOff(
            app: appName, bundleID: appBundleID, query: question, attachments: attachments)
        // The question was asked from the list, not into it.
        focusedMenuIndex = nil
        query = ""
        attachments = []
        if !isGlobalScope {
            hasPresentedConversation = true
            awaitingAnswer = true
            isConversationHidden = false
            armAnswerWatchdog()
            set(.chat)
        }
        touch()
        return true
    }

    /// Siri fallback: Search the web via default browser.
    func openWebSearch() {
        let question = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return }
        if let encoded = question.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
           let url = URL(string: "https://www.google.com/search?q=\(encoded)") {
            NSWorkspace.shared.open(url)
        }
        dismiss()
    }

    /// Siri fallback: Search files on Mac via Finder.
    func openFinderSearch() {
        let question = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return }
        let script = """
        tell application "Finder"
            activate
        end tell
        """
        if let appleScript = NSAppleScript(source: script) {
            appleScript.executeAndReturnError(nil)
        }
        dismiss()
    }

    /// A question was asked elsewhere and its answer belongs here.
    ///
    /// The same state `submit()` enters, for the case where another corner surface —
    /// Selection Scope — owns the question. Without it the transcript would open empty,
    /// see the dock clear the session for the new scope, and step straight back to a field.
    func expectAnswer() {
        hasPresentedConversation = true
        awaitingAnswer = true
        armAnswerWatchdog()
        set(.chat)
        touch()
    }

    private static func handOff(
        app: String, bundleID: String, query: String, attachments: [URL]
    ) {
        NotificationCenter.default.post(
            name: .appChatPromptSubmitted,
            object: nil,
            userInfo: [
                "appName": app,
                "bundleId": bundleID,
                "query": query,
                "attachments": attachments.map(\.path),
            ])
    }

    static func changeScope(app: String, bundleID: String) {
        NotificationCenter.default.post(
            name: .appChatPromptScopeChanged,
            object: nil,
            userInfo: ["appName": app, "bundleId": bundleID])
    }

    /// Opens the Conversations Board to browse past conversations across all scopes (#334).
    func openConversationsBoard() {
        if let cmd = SystemCommandsRegistry.shared.commands.first(where: { $0.isConversationsBoard }) {
            scopedCommand = cmd
            scopedExtension = nil
            scopedPlugin = nil
            isShowingScopeCard = false
            query = ""
            set(.suggesting)
            touch()
        }
    }

    /// Opens the Capabilities & Skills Browser in the surface (#335).
    func openCapabilitiesSkillsBrowser() {
        if let cmd = SystemCommandsRegistry.shared.commands.first(where: { $0.isCapabilitiesSkillsBoard }) {
            scopedCommand = cmd
            scopedExtension = nil
            scopedPlugin = nil
            isShowingScopeCard = false
            query = ""
            set(.suggesting)
            touch()
        }
    }

    // MARK: - Timer

    /// Arms the idle timer for whichever phase is showing right now: the "what this app
    /// can do" offer gets the short dwell, everything else gets the long one. Callers used
    /// to all reach for the same delay regardless of what they were arming down from,
    /// which is what let the suggestions list sit open as long as a real conversation did.
    private func armForIdle() {
        if phase == .suggesting { arm(after: Self.suggestionsDwell); return }
        arm(after: phase == .prompt && canRestAsDock ? Self.dockDwell : Self.idleDwell)
    }

    private func arm(after delay: TimeInterval) {
        standDownTask?.cancel()
        isStandDownArmed = true
        standDownTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.standDown()
        }
    }

    private func cancel() {
        standDownTask?.cancel()
        standDownTask = nil
        isStandDownArmed = false
    }

    func set(
        _ next: AppChatPromptPhase, caller: String = #function, file: String = #fileID,
        line: Int = #line
    ) {
        guard phase != next else { return }
        if phase == .dock, next.showsInput { fieldOpenedAt = Date() }
        // Which code moved the field, for the turn log (owner 2026-10-08: the field came
        // back after resting on the apps folded it, and nothing on screen said what did).
        DoraXTurnLog.record("corner.phase \(phase) → \(next) by \(caller) \(file):\(line)")
        phase = next
        // The clipboard board stands over the field; the field going takes it along.
        if !next.showsInput, clipboardBoard.isBoardOpen { clipboardBoard.closeBoard() }
        // A highlight on the field's pills does not outlive the field.
        if !next.showsInput || next == .chat { focusedPillIndex = nil }
        // A plugin's card belongs to the strip; leaving the dock takes it down with it.
        if next != .dock { pluginCardPinID = nil }
        // The bar opening or folding shows the tabs: read them again so what it shows is
        // current. The tab manager throttles this to one read every two seconds.
        if showsTabBar, next == .dock || next == .prompt { refreshTabs() }
        onPhaseChange?(next)
    }
}

extension Notification.Name {
    /// Corner prompt → Context Dock's app-scoped chat. Carried by notification because the
    /// chat's state lives inside DockCore and is not reachable from a window.
    static let appChatPromptSubmitted = Notification.Name("appChatPromptSubmitted")
    static let appChatPromptScopeChanged = Notification.Name("appChatPromptScopeChanged")
    /// Corner prompt → the dock, asking it to empty the app-scoped transcript both of them
    /// are showing. The corner does not clear it itself: that conversation has one writer.
    static let appChatPromptNewChat = Notification.Name("appChatPromptNewChat")
    /// Corner prompt → the dock, asking it to stop the turn it is running. The pipeline is
    /// the dock's, so stopping it is the dock's to do.
    static let appChatPromptCancel = Notification.Name("appChatPromptCancel")
    /// The corner picked one of the answer's offered routes; the dock runs it.
    static let appChatPromptPickAction = Notification.Name("appChatPromptPickAction")
    /// The corner approved connecting another Pet to the active conversation (#339).
    static let appChatPromptEnableApp = Notification.Name("appChatPromptEnableApp")
    /// The corner declined connecting another Pet to the active conversation (#339).
    static let appChatPromptDeclineEnableApp = Notification.Name("appChatPromptDeclineEnableApp")
}
