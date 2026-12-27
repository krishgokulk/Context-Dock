// AppScopedChatService.swift
// Context-Dock
//
// One request path for a conversation scoped to an app or a CLI tool, wherever it is
// being held — the dock's frontmost/scoped chat or the chat window's thread.
//
// The window used to ask the provider with `sendMessage` and no grounding at all, so the
// same question answered well in the dock and badly in the window. The difference was
// never the surface: it was that the dock assembled the app's adapters, cached menu
// commands, MCP tools and linked CLIs into the prompt, and gave the model tools to run,
// while the window sent the bare question. That assembly lives here now.

import AppKit
import Foundation
import OSLog

@MainActor
enum AppScopedChatService {

    /// Stage markers for a scoped send. A stall in this path is invisible from the UI —
    /// the thread just says "Thinking…" — so each stage is logged and readable with
    /// `log show --predicate 'subsystem == "com.krishgokul.ContextDock"'`.
    private static let log = Logger(
        subsystem: "com.krishgokul.ContextDock", category: "AppScopedChat")

    struct Answer {
        /// A turn that asks which route to take. It is the whole turn: no step ran and none
        /// may run until the user picks, so this carries no chips, receipts or rows.
        static func asking(_ text: String, choices: [ActionChoice]) -> Answer {
            Answer(text: text, toolChips: [], routeChoices: choices)
        }

        /// True when the turn is waiting on the user to pick a route, which is only valid if
        /// nothing ran in it.
        var isWaitingOnRouteChoice: Bool { !routeChoices.isEmpty }

        var text: String
        /// What actually ran, for the receipt chips — derived from execution, never from
        /// words in the question.
        let toolChips: [String]
        /// Set when the question is about an app this chat may not read. The surface shows
        /// it as a one-tap "Enable <app> for this chat" button.
        var enableApp: EnableAppRequest? = nil
        /// Set when several routes could carry out the request and they differ in
        /// consequence. The surface shows them as pick-one buttons.
        var routeChoices: [ActionChoice] = []
        /// Raw output of a route that ran, for the Console panel.
        var consoleOutput: String? = nil
        /// Files the answer named that exist on disk, so the surface can offer them
        /// instead of leaving a path in a paragraph for the user to retype.
        var files: [URL] = []
        /// Records the capabilities actually read this turn — notes, files, links, apps —
        /// as rows every surface draws the same way. Produced where the reading happened,
        /// never parsed back out of the answer's prose.
        var rows: [ChatResultRow] = []
        /// Typed proof of what ran and what was freshly read back. The Console keeps the
        /// complete log; these receipts make the important outcome visible in the message.
        var evidenceReceipts: [DoraXActionReceipt] = []
        /// A second model's read of whether the answer satisfies the request, on the
        /// subjective work where that is a real question. The dock has shown this since it
        /// was written; the window had no way to receive it.
        var subjectiveEvaluation: SubjectiveEvaluation? = nil
        /// Source collection and planning work performed before tools ran. The window keeps
        /// this behind its completed Steps disclosure instead of exposing debug chips.
        var trace: [String] = []
        /// An `ExtensionProposalData` as JSON when the answer is something to approve
        /// rather than something that happened — a revision of a saved action. The surface
        /// puts it on the message as `structuredData` and the ordinary proposal card draws
        /// it, so both chats offer the same decision.
        var proposalJSON: String? = nil
        /// Active App Pet behavior mode for this turn (e.g. "Research", "Browse", "Inspect") (#341).
        var activeMode: String? = nil
        /// Mode provenance string for this turn (e.g. "Safari: Research") (#341).
        var modeProvenance: String? = nil
        /// Set when this turn was auto-saved as a read skill. Surfaces show "Saved as a skill · Undo".
        var savedSkill: SolvedSkill? = nil
        /// Set when this turn has write calls and qualifies for a save offer. Surfaces show "Save as a skill?".
        var pendingWriteSkillOffer: SolvedSkill? = nil
        /// Private context (selection, page, files, app data, a private tool read) reached the
        /// model in this turn, so a later turn on a model that may not see it must not replay it.
        var usedPrivateContext = false
    }

    /// Maximum age (seconds) for an observed menu snapshot to short-circuit a turn with a
    /// direct answer instead of consulting the model/readers. Older snapshots stay available
    /// in the prompt block with their freshness label so stale state is never presented as a
    /// live direct answer (#56).
    static let directAnswerMenuSnapshotMaxAge: TimeInterval = 30 * 60

    struct ObservedMenuEvidence: Equatable {
        let appName: String
        let root: String
        let freshness: String
        let entries: [String]
        let age: TimeInterval?

        init(
            appName: String, root: String, freshness: String, entries: [String],
            age: TimeInterval? = nil
        ) {
            self.appName = appName
            self.root = root
            self.freshness = freshness
            self.entries = entries
            self.age = age
        }

        /// True when the snapshot is recent enough to return directly without consulting the
        /// model or live readers. An unknown (`nil`) or negative age is treated as stale.
        var isFreshForDirectAnswer: Bool {
            guard let age else { return false }
            return age >= 0 && age <= AppScopedChatService.directAnswerMenuSnapshotMaxAge
        }

        var promptBlock: String {
            var lines = [
                "## \(appName) observed menu data — \(root) (\(freshness))",
                "This is read-only evidence from menu labels DoraX already observed. No menu was opened or clicked for this question.",
                "Answer factual questions from these rows when relevant. Do not call a menu command to inspect them, and do not describe a row as disabled unless the evidence explicitly says so.",
            ]
            lines += entries.prefix(30).map { "- \($0)" }
            return lines.joined(separator: "\n")
        }

        var directAnswer: String {
            let rows = entries.prefix(30).map { "- \($0)" }.joined(separator: "\n")
            return "In \(appName), the \(root) menu shows:\n\n\(rows)"
        }
    }

    /// Dual-Engine Safari routing guidance (Task U8b):
    /// Consults `SafariEscalationPolicy.decide(for:)` so live-tab reads prefer Engine 1
    /// (`Context-DockExtension` + registered `ExtensionHookRegistry` capabilities such as
    /// `safari.extractStructured`), while console/network/screenshot/automation requests
    /// escalate to Engine 2 (`safaridriver --mcp`).
    static func safariEscalationGuidance(
        for query: String
    ) -> (engine: SafariEngine, promptNote: String) {
        let engine = SafariEscalationPolicy.decide(for: query)
        switch engine {
        case .extensionLightweight:
            let hookIDs = ExtensionHookRegistry.shared.capabilities
                .filter { $0.bundleID == nil || $0.bundleID == "com.apple.Safari" }
                .map(\.id)
            let hooksList = hookIDs.isEmpty
                ? "Safari Extension live-tab tools"
                : hookIDs.joined(separator: ", ")
            return (
                engine,
                """
                ## Safari Dual-Engine Route
                \(engine.routeLabel)
                Prefer live-tab extension capabilities (\(hooksList)) for reading page content, \
                links, and tab state without stealing focus or opening an automation session.
                """
            )
        case .safariDriverMCP:
            return (
                engine,
                """
                ## Safari Dual-Engine Route
                \(engine.routeLabel)
                This request requires deep browser inspection or automation (console logs, network \
                requests, screenshots, dialogs, or form automation). Escalate to `safaridriver --mcp` \
                tools via `run_mcp_tool` rather than lightweight extension hooks or menu clicks.
                """
            )
        }
    }

    /// Paths an answer mentions, kept only when they are real.
    ///
    /// A file chat's answer is usually about files, and it names them: "there is one PDF:
    /// /Users/…/Resume.pdf". Left as prose that is a path to select and paste somewhere;
    /// as a row it is a thing to open. Existence is checked because a model naming a file
    /// is not evidence one is there, and a row that opens onto nothing is worse than a
    /// sentence.
    static func shouldSurfaceMentionedFile(_ url: URL) -> Bool {
        let name = url.lastPathComponent
        if name.isEmpty || name.hasPrefix(".") { return false }
        let ext = url.pathExtension.lowercased()
        if ["env", "pem", "key", "p12", "pfx", "kdbx"].contains(ext) { return false }
        let hiddenDirectories: Set<String> = [
            ".claude-mem", ".claude", ".codex", ".gemini", ".ssh", ".aws", ".gnupg", ".git",
        ]
        if url.pathComponents.contains(where: { hiddenDirectories.contains($0) }) { return false }
        return true
    }

    static func mentionedFiles(in text: String, limit: Int = 8) -> [URL] {
        let pattern = #"(/Users/[^\s"'`,;:()\[\]]+|~/[^\s"'`,;:()\[\]]+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        var found: [URL] = []
        var seen = Set<String>()
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range(at: 1), in: text) else { continue }
            // Trailing punctuation belongs to the sentence, not to the path.
            let raw = String(text[range])
                .trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?)"))
            let expanded = (raw as NSString).expandingTildeInPath
            let url = URL(fileURLWithPath: expanded)
            guard shouldSurfaceMentionedFile(url),
                FileManager.default.fileExists(atPath: expanded),
                seen.insert(expanded).inserted
            else { continue }
            found.append(url)
            if found.count >= limit { break }
        }
        return found
    }

    /// Routes offered for the last question, by choice id, so a pick can be executed
    /// without re-resolving (and without the resolution having drifted in between).
    ///
    /// Kept per thread. As one flat dictionary it was shared by every open conversation:
    /// asking a question in one thread overwrote the choices another thread was still
    /// showing, so tapping a button in the older thread ran the newer thread's route —
    /// against a different app, with the older thread's question as its purpose.
    private static var pendingRoutesByScope: [String: [String: ChatRoute]] = [:]

    // Internal, not private: tests drive the pending-route lifecycle directly (seed, read,
    // clear), the way the chat surfaces do — `runChosenRoute` really executes, so it cannot
    // stand in for them offline. Mirrors `pendingRouteIDs` below, already the read seam.
    static func rememberPendingRoutes(_ routes: [ChatRoute], scope: GeneralChatScope) {
        pendingRoutesByScope[scope.storageKey] = Dictionary(
            uniqueKeysWithValues: routes.map { ($0.id, $0) })
    }

    /// The ids this thread is currently offering, so a surface can tell a route it holds
    /// from a candidate another store holds before it tells the user something is gone.
    static func pendingRouteIDs(for scope: GeneralChatScope) -> [String] {
        Array(pendingRoutesByScope[scope.storageKey]?.keys ?? [:].keys)
    }

    /// Drops this thread's pending choices. A pick consumes them and a new turn supersedes
    /// them; left in place, a card from an earlier turn stayed tappable and re-entered the
    /// executor as `.ask` → cancel → "Cancelled — nothing was executed." for a route the
    /// thread had already moved past (#43).
    static func clearPendingRoutes(scope: GeneralChatScope) {
        pendingRoutesByScope.removeValue(forKey: scope.storageKey)
    }

    /// Runs a route the user picked, then has the model phrase the result. The output is
    /// returned verbatim as well, because a receipt the user can read beats a summary they
    /// have to trust.
    static func runChosenRoute(
        _ choiceID: String, query: String, history: [ChatMessage], scope: GeneralChatScope
    ) async -> Answer {
        guard let route = pendingRoutesByScope[scope.storageKey]?[choiceID] else {
            return Answer(text: "That route is no longer available.", toolChips: [])
        }
        // The pick answers the question these choices posed. Consume them now so a second
        // tap — in this turn or a later one — cannot run a superseded route (#43).
        clearPendingRoutes(scope: scope)
        ChatRoutePreferenceStore.remember(
            route.kind, bundleId: route.bundleId, query: query)
        // A picked route arrives from the surface without the turn that produced it, so
        // this one runs in the route's own app scope. Only a skill route re-enters `send`,
        // and a picked skill is already the user naming what they want.
        do {
            return try await execute(
                route: route, query: query, history: history,
                scope: .app(bundleId: route.bundleId), appName: route.appName)
        } catch {
            return Answer(text: "Error: \(error.localizedDescription)", toolChips: [])
        }
    }

    /// Runs one resolved route and phrases the result.
    ///
    /// Everything the turn was asked with is carried through, because a skill route
    /// re-enters `send` — and re-entering with only the query dropped the selection, the
    /// attachments, the extra apps AND the conversation's own scope. "Explain about these
    /// files" in a Finder thread matched the spotlight-search skill, came back through here
    /// with nothing attached, and answered "I don't have context on which specific files".
    /// A folder thread lost more: the scope became .app(Finder), so the folder listing went
    /// with it and it answered "I currently do not have information about your folder"
    /// about a folder it had summarised a minute earlier.
    private static func execute(
        route: ChatRoute, query: String, history: [ChatMessage],
        scope: GeneralChatScope, appName: String,
        attachments: [URL] = [], extraAppNames: [String] = [], finderSelection: [URL] = [],
        alternatives: [ChatRoute] = []
    ) async throws -> Answer {
        // A skill is instructions, not a command: it is carried out by answering with the
        // user's own workflow foregrounded, in the scope it was written for.
        if route.kind == .skill {
            let instructions = SkillStore.shared.skills(for: route.bundleId)
                .first { $0.id == route.payload }
                .map { "## Skill: \($0.name)\n\($0.instructions)" } ?? ""
            ChatConsoleLog.shared.append(
                .tool, title: "skill · \(route.title)", output: instructions,
                success: !instructions.isEmpty,
                scope: scope)
            // The thread's own scope, not the route's app: a skill belonging to Finder
            // does not turn a folder conversation into a Finder one.
            return try await send(
                scope: scope,
                appName: appName,
                query: query,
                history: history,
                attachments: attachments,
                extraAppNames: extraAppNames,
                finderSelection: finderSelection,
                skillOverride: instructions)
        }

        if TaskRunStore.activeRunID == nil,
           (!AppDelegate.isHostingTests || TaskRunStore.testStoreOverride != nil)
        {
            return try await TaskRunStore.current.track(
                request: query,
                provider: "deterministic",
                resumedFrom: nil,
                maxToolCalls: max(4, alternatives.count + 2)
            ) {
                try await execute(
                    route: route, query: query, history: history, scope: scope,
                    appName: appName, attachments: attachments,
                    extraAppNames: extraAppNames, finderSelection: finderSelection,
                    alternatives: alternatives)
            }
        }

        log.notice("route: \(route.kind.rawValue, privacy: .public) \(route.title, privacy: .public)")
        // The console belongs to the conversation, not to the app the route came from.
        // Logging under the route's app sent the receipt to a thread the user was not
        // looking at: "tailscale status" answered "check the Terminal panel for the
        // details" while the panel under the question read "Nothing has run in this thread
        // yet". The app scope is still what state is resolved against — that is about the
        // app — but what ran is reported where it was asked.
        let routeScope = GeneralChatScope.app(bundleId: route.bundleId)

        // The same gate General AI passes through, on the path that never asked it. A CLI
        // route names a tool rather than an app — its bundleId is a `cli://` placeholder —
        // so there is no app authority to consult and nothing to gate on here.
        if let mechanism = route.kind.executionRoute, !route.bundleId.hasPrefix("cli://") {
            let level = AppAccessPolicy.level(for: route.bundleId)
            guard AppAccessPolicy.allows(mechanism, at: level) else {
                let explanation = AppAccessPolicy.explanation(
                    for: route.appName, level: level, wantedRead: route.isReadOnly)
                ChatConsoleLog.shared.append(
                    .note, title: "blocked · \(route.title)", output: explanation,
                    success: false, scope: scope)
                let blockedReceipt = DoraXActionReceipt(
                    command: "authority(\(route.appName), \(mechanism.rawValue))",
                    output: explanation,
                    success: false)
                TaskRunStore.current.recordReceipt(blockedReceipt)
                TaskRunStore.current.markFailed(explanation)
                return Answer(
                    text: explanation,
                    toolChips: ["\(route.kind.rawValue) · blocked"],
                    evidenceReceipts: [blockedReceipt])
            }
        }

        // Taken before the click, because a menu outcome is a difference and there is no
        // difference to read once the app has already drawn it.
        let menuStateBefore: MenuOutcomeVerifier.Snapshot? =
            route.kind == .menuCommand && !route.isReadOnly
            ? MenuOutcomeVerifier.snapshot(bundleID: route.bundleId)
            : nil

        let rowID = ChatConsoleLog.shared.begin(.route, title: route.title, scope: scope)
        let result = await ChatRouteResolver.run(route, query: query)
        ChatConsoleLog.shared.finish(
            rowID,
            output: result.output.isEmpty
                ? (result.success ? "(no output)" : "(failed, no output)") : result.output,
            success: result.success,
            scope: scope)

        // A top route that could not run is not the answer while a granted one below it can:
        // "open a new tab" ranks the MCP `create_tab` first, and a server that is down or a
        // tool the gate refuses must fall through to `File ▸ New Tab`, not end the turn.
        if !result.success,
            let next = ChatRouteResolver.fallbackRoute(
                after: route, output: result.output, wasCancelled: result.wasCancelled,
                in: alternatives)
        {
            TaskRunStore.current.recordReceipt(DoraXActionReceipt(
                command: Self.routeReceiptCommand(for: route),
                output: result.output.isEmpty ? "Primary route failed; falling back." : result.output,
                success: false))
            log.notice("route fell through: \(route.kind.rawValue, privacy: .public) → \(next.kind.rawValue, privacy: .public)")
            return try await execute(
                route: next, query: query, history: history, scope: scope,
                appName: appName, attachments: attachments,
                extraAppNames: extraAppNames, finderSelection: finderSelection,
                alternatives: alternatives.filter { $0.id != route.id })
        }

        let settings = AppSettings.shared
        let provider = settings.selectedAIProvider
        let rawKey = provider.requiresAPIKey ? settings.getAPIKey(for: provider) : ""
        // What used to happen here: re-read the app into prose, hand it to the model, and
        // record a receipt with success: true regardless of what the reading said. A Context
        // Dock action that silently failed showed a green tick, because nothing on this path
        // could return anything but pass.
        //
        // The state block is still read — it is genuinely useful to the model — but it is
        // context now, not the verdict. The verdict comes from a verifier or admits there
        // isn't one.
        var status: VerificationStatus = .notApplicable
        var verificationEvidence: String?
        var verification: String?
        if result.success, !route.isReadOnly {
            try? await Task.sleep(nanoseconds: 400_000_000)  // let the app settle
            if let before = menuStateBefore,
                let outcome = MenuOutcomeVerifier.compare(
                    before: before,
                    appName: route.appName,
                    path: route.payload.split(separator: "\u{1}").map(String.init))
            {
                status = outcome.verified ? .verified : .unverified
                verificationEvidence = outcome.message
            }
            verification = ContextResolver
                .resolve(scope: routeScope, appName: route.appName)
                .promptBlock()
            if let verification {
                ChatConsoleLog.shared.append(
                    .note,
                    title: "\(route.appName) state afterwards",
                    output: verification,
                    success: true,
                    scope: scope)
            }
            if let verificationEvidence {
                ChatConsoleLog.shared.append(
                    .note,
                    title: "verification · \(status.chipLabel)",
                    output: verificationEvidence,
                    success: status.claimsSuccess,
                    scope: scope)
            }
        }

        // What the model may assert. It used to be told "It succeeded" on every route that
        // ran, including the ones nothing had checked.
        let outcomeSentence: String
        switch status {
        case .verified: outcomeSentence = "It succeeded and was verified."
        case .notApplicable: outcomeSentence = "The executor reported success; nothing independent checked it."
        case .unverified: outcomeSentence = "It ran, but the check could not confirm it took effect — say so."
        case .contradicted: outcomeSentence = "The check showed it did not take effect — say so."
        }

        let phrased: String
        if !result.success {
            // Say what happened rather than handing the model an empty result to narrate.
            // A denied command answered as "the current page information is unavailable"
            // told the user nothing about the denial that caused it.
            let reason = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
            phrased = reason.isEmpty
                ? "`\(route.title)` didn't run."
                : "`\(route.title)` didn't run — \(reason)"
        } else if actionOutputIsTrivial(result.output) {
            // An executor that says "Done" and nothing else has reported an outcome, not
            // produced a result. Handing that to the model as output to answer from is what
            // made "open journal about window" — a request the app had just carried out —
            // come back as "the About Journal window is not currently readable, so I cannot
            // provide details about it": an apology for a task nobody set.
            phrased = status.claimsSuccess || status == .notApplicable
                ? "Done — \(route.title)."
                : "Ran \(route.title), but I couldn't confirm it took effect."
                    + (verificationEvidence.map { " \($0)" } ?? "")
        } else if PrivateContextPolicy.isPrivateApp(bundleId: route.bundleId),
            !PrivateContextPolicy.mayShare(with: provider)
        {
            // What this route read or changed belongs to the user (Calendar, Notes, Mail, a
            // web page, ...): a model that may not see it is not handed the output. The
            // user gets it as it is.
            PrivateContextPolicy.markWithheld()
            phrased = route.isReadOnly
                ? result.output
                : "Done — \(route.title)."
        } else if !route.isReadOnly {
            // An action is reported, not answered. The user asked for something to happen;
            // the answer says whether it did, and the state block stays in the Console
            // where it is evidence rather than subject matter.
            phrased =
                (try? await AIProviderService.shared.sendMessage(
                    "Ran `\(route.title)` for \(route.appName). \(outcomeSentence) Output:\n\n"
                        + result.output.prefix(2_000)
                        + "\n\nTell the user in one sentence what was done. Do not answer "
                        + "any other question, do not describe the app's state, and do not "
                        + "apologise for information you were not asked for.",
                    context: .appFocused(name: route.appName, bundleID: route.bundleId),
                    provider: provider,
                    apiKey: rawKey.isEmpty ? nil : rawKey,
                    conversationHistory: history,
                    surfaceScoped: true))
                .map(ChatAnswerSanitizer.clean)
                ?? "Done — \(route.title)."
        } else {
            // The model turns output into an answer; it never invents one, because the
            // output is right there beside it in the Console.
            phrased =
                (try? await AIProviderService.shared.sendMessage(
                    "Ran `\(route.title)` for \(route.appName). Output:\n\n"
                        + result.output.prefix(6_000)
                        + (verification.map { "\n\nState afterwards:\n\($0)" } ?? "")
                        + "\n\nAnswer the user's question from this output only: \(query)",
                    context: .appFocused(name: route.appName, bundleID: route.bundleId),
                    provider: provider,
                    apiKey: rawKey.isEmpty ? nil : rawKey,
                    conversationHistory: history,
                    surfaceScoped: true))
                .map(ChatAnswerSanitizer.clean)
                ?? result.output
        }
        var receipts = [DoraXActionReceipt(
            command: Self.routeReceiptCommand(for: route),
            output: result.output.isEmpty
                ? (result.success ? "Executor confirmed success." : "Executor returned no output.")
                : result.output,
            success: result.success)]
        // A verification receipt is only written when something was verified. The app-state
        // block is evidence the model reads, not proof the action landed, and recording it
        // as a passing verification is how a silent failure drew a green tick.
        if let verificationEvidence {
            receipts.append(DoraXActionReceipt(
                command: "verify_menu_outcome(\(route.appName))",
                output: verificationEvidence,
                success: status.claimsSuccess,
                isVerification: true))
        }
        if let verification {
            receipts.append(DoraXActionReceipt(
                command: "read_app_state(\(route.appName))",
                output: verification,
                success: true))
        }
        for receipt in receipts {
            TaskRunStore.current.recordReceipt(receipt)
        }
        if !result.success {
            TaskRunStore.current.markFailed(result.output.isEmpty ? "`\(route.title)` didn't run." : result.output)
        } else if status == .contradicted {
            TaskRunStore.current.markFailed(verificationEvidence ?? "Verification contradicted the action outcome.")
        }
        return Answer(
            text: phrased,
            toolChips: route.isReadOnly || status == .notApplicable
                ? ["\(route.kind.rawValue) · \(route.title)"]
                : ["\(route.kind.rawValue) · \(route.title)", status.chipLabel],
            consoleOutput: result.output.isEmpty ? nil : result.output,
            evidenceReceipts: receipts)
    }

    private static func routeReceiptCommand(for route: ChatRoute) -> String {
        if route.isReadOnly, PrivateContextPolicy.isPrivateApp(bundleId: route.bundleId) {
            return "route(\(route.kind.rawValue), \(route.title), \(route.bundleId))"
        }
        return "route(\(route.kind.rawValue), \(route.title))"
    }

    /// Adds a plural form of every word alongside the original, so a query written in the
    /// singular still matches an app whose name is plural.
    private static func pluralised(_ query: String) -> String {
        query
            .split(separator: " ")
            .map { word -> String in
                let text = String(word)
                guard text.count > 3, !text.hasSuffix("s") else { return text }
                return "\(text) \(text)s"
            }
            .joined(separator: " ")
    }

    /// The app named in a question that this chat has no access to, if any.
    ///
    /// Selection is the access boundary: General Chat reads only the apps the user chose,
    /// so a question about an app outside that set is answered by asking, not by reaching
    /// into it. The dock has always done this; the window went straight to the model, which
    /// then tried tools it had no grant for and reported a failure the user could not act on.
    static func appNeedingAccess(
        query: String, scope: GeneralChatScope, attachedAppNames: [String]
    ) -> EnableAppRequest? {
        // U2c: OS system primitives (calendar, reminders, contacts, notes, screenshots)
        // are readable directly through ReadOnlyDataRouter without enabling an app scope.
        if scope.isGeneralChat, ReadOnlyDataRouter.domain(for: query)?.isOSPrimitive == true {
            return nil
        }
        // App threads ask too. A Safari conversation told to "add this page to my notes"
        // needs Notes, and until now nothing asked: the capability layer correctly hid
        // Notes' tools, and the request then fell through to driving Notes' MENU BAR from
        // inside a Safari chat — the same app operated by a worse route, with no consent
        // and a prompt that called it "a native Safari command". A scope boundary that
        // holds for tools and not for menus is not a boundary.
        let scopeBundleID: String? = {
            if case .app(let bundleId) = scope { return bundleId }
            return nil
        }()
        guard scope.isGeneralChat || scopeBundleID != nil else { return nil }
        // "do i have any reminder today" names Reminders, but the resolver matches whole
        // words against app names, so the singular missed and the question fell through to
        // a model with no access and no explanation. Try the plural too.
        //
        // Two sources, because one alone offers half the job: apps the sentence names
        // outright, and apps it is plainly about. "Create a note all opened tabs in safari"
        // names Safari and says "a note" — singular, and not an app name at all — so reading
        // only the names offered Safari, reading only the subjects offered Notes, and the
        // cross-app planner needs both in scope before it will look at the request.
        // An app name that is also an ordinary word needs a cue before it counts as a request
        // to reach that app.
        //
        // Apple named its apps after nouns people use all day: Console, Notes, Messages, Music,
        // Photos, Pages, Preview, Home, Books, Weather, Code. "read the console output of this
        // page" offered to enable Console.app; "browser_console_messages" offered Messages. The
        // cue is how a person actually points at an app — *in* Notes, *to* Notes, *using*
        // Safari, or naming it first — and it costs nothing for the requests that do mean it.
        let named =
            (GeneralAIActionResolver.shared.namedInstalledApps(in: query)
                + GeneralAIActionResolver.shared.namedInstalledApps(in: pluralised(query)))
            .filter { namesAppDeliberately(query: query, appName: $0.name) }
        // Subject markers — "tab" means Safari, "reminder" means Reminders — are a General Chat
        // heuristic, and they belong there. Inside an app chat the same words usually mean what
        // they say: "the photos on this page" is images in Safari, not Photos.app, and
        // `browser_console_messages` is a tool name, not Messages. An app chat therefore only
        // offers another app when the sentence points at it.
        var candidates = named
        if scopeBundleID == nil {
            candidates += subjectApps(in: query).map { (name: $0.name, bundleId: $0.bundleId) }
        } else if namesMessagesApp(query),
            !candidates.contains(where: { Self.isMessagesApp(bundleId: $0.bundleId) })
        {
            candidates.append((name: "Messages", bundleId: "com.apple.MobileSMS"))
        } else if namesClockApp(query),
            AppSettings.shared.selectedAIProvider != .onDevice,
            !candidates.contains(where: { $0.bundleId.lowercased() == "com.apple.clock" })
        {
            // Clock.app is iOS-only; this candidate triggers the "Connect Clock" prompt
            // for cloud providers. On-device uses start_notch_timer directly (#188).
            candidates.append((name: "Clock", bundleId: "com.apple.clock"))
        }

        // In a Mail chat "message", "text" and "selected text" are about the mail. Reading
        // "read the latest message and do what it says" as a question for Messages sent the
        // user to enable an app they never asked for, and Mail never got read.
        if scopeBundleID?.lowercased() == "com.apple.mail", !namesMessagesApp(query) {
            candidates.removeAll { Self.isMessagesApp(bundleId: $0.bundleId) }
        }

        let attachedBundleIDs = Set(
            attachedAppNames.compactMap { name -> String? in
                NSWorkspace.shared.runningApplications
                    .first { $0.localizedName == name }?.bundleIdentifier
                    ?? InstalledApplicationsCatalog.cachedInstalledApps()
                    .first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.bundleId
            }.map { $0.lowercased() })

        // Anything already in the conversation, and the thread's own app, are not things to
        // ask permission for. Matched on the name as well as the bundle id: resolving an
        // attached name to an id needs the app running or a warm catalogue, and when neither
        // held the gate asked again and again with the button doing nothing each time.
        var seen = Set<String>()
        candidates = candidates.filter { candidate in
            let id = candidate.bundleId.lowercased()
            guard seen.insert(id).inserted else { return false }
            if let scopeBundleID, isSameApp(candidate: candidate, asScope: scopeBundleID) {
                return false
            }
            guard !attachedBundleIDs.contains(id) else { return false }
            return !attachedAppNames.contains {
                $0.caseInsensitiveCompare(candidate.name) == .orderedSame
            }
        }
        // An app already attached must not silence the offer for the one that is not: with
        // Safari in the chat, "create a note of its tabs" still needs Notes.
        guard let primary = candidates.first else { return nil }
        return EnableAppRequest(
            name: primary.name, bundleId: primary.bundleId, query: query,
            companions: candidates.dropFirst().map {
                EnableAppRequest.AppRef(name: $0.name, bundleId: $0.bundleId)
            })
    }

    nonisolated static func isMessagesApp(bundleId: String) -> Bool {
        ["com.apple.mobilesms", "com.apple.messages"].contains(bundleId.lowercased())
    }

    /// Whether a sentence asks for the Messages app itself, not a mail message: only these
    /// words say so. A bare "message" or "text" inside a Mail chat means the email.
    nonisolated static func namesMessagesApp(_ query: String) -> Bool {
        let q = query.lowercased()
        let variants = [
            "imessage", "i message", "sms", "text message", "messages app", "message app",
            "in messages", "to messages", "from messages", "via messages", "open messages",
            "via imessage", "via i message", "via message", "message to ", "send a message"
        ]
        return variants.contains(where: q.contains)
    }

    /// Whether the query contains a timer/alarm intent that belongs to Clock, not to the
    /// current scoped app — "set a timer for 1 min" is always Clock, never Mail (#188).
    nonisolated static func namesClockApp(_ query: String) -> Bool {
        let q = query.lowercased()
        let clockIntents = [
            "set a timer", "start a timer", "timer for", "set timer",
            "set an alarm", "alarm for", "set alarm", "stopwatch"
        ]
        return clockIntents.contains(where: q.contains)
    }

    /// Whether the sentence points at this app, rather than merely containing its name.
    ///
    /// Two shapes count, and both are how people actually name an app: a cue word in front of
    /// it ("in Notes", "to Notes", "using Safari", "open Code"), or the app named first ("Notes:
    /// add a line"). Everything else is the word doing its ordinary job — "the console output",
    /// "my music", "these photos" — and reaching into an app on the strength of that is how a
    /// Safari question about a page's console offered to open Console.app.
    static func namesAppDeliberately(query: String, appName: String) -> Bool {
        let lowered = query.lowercased()
        let name = appName.lowercased()
        guard !name.isEmpty else { return false }
        // A multi-word name is never an accident: nobody writes "visual studio code" by chance.
        guard !name.contains(" ") else { return true }

        let words = lowered
            .split { !$0.isLetter && !$0.isNumber && $0 != "." }
            .map(String.init)
        guard let index = words.firstIndex(where: { $0 == name || $0 == name + "'s" }) else {
            // The name appears only as part of a longer token — `browser_console_messages`
            // splits on `_`, so this is the "not even a word here" case.
            return false
        }
        if index == 0 { return true }
        let cues: Set<String> = [
            "in", "to", "from", "into", "with", "using", "via", "on", "inside", "open",
            "launch", "through", "my",
        ]
        if cues.contains(words[index - 1]) { return true }
        // "the Notes app", "in the Notes app"
        if index + 1 < words.count, words[index + 1] == "app" { return true }
        return false
    }

    /// Whether a candidate app *is* the app this chat is already about.
    ///
    /// Compared by name as well as by bundle id, because not every caller scopes by id: the
    /// MCP server falls back to `.app(bundleId: "Safari")` when the installed-apps cache is
    /// cold, and a gate comparing ids then decided that Safari was a different app from
    /// Safari — so a Safari chat asked to enable Safari, for a question its own tools answer.
    private static func isSameApp(
        candidate: (name: String, bundleId: String), asScope scopeBundleID: String
    ) -> Bool {
        if candidate.bundleId.caseInsensitiveCompare(scopeBundleID) == .orderedSame {
            return true
        }
        // A scope id with no dot in it is a display name wearing a bundle id's clothes.
        guard !scopeBundleID.contains(".") else { return false }
        return candidate.name.caseInsensitiveCompare(scopeBundleID) == .orderedSame
    }

    /// The apps that could answer a question that names none, when the chat has none open.
    ///
    /// "Who do I talk to most" names no app and needs one; today that question reached a
    /// model with no data source, which answered that it could not see the user's messages —
    /// a true statement that reads as a refusal and leaves the user with nothing to do about
    /// it. The subject is knowable from the question: talking is Messages, meetings are
    /// Calendar, mail is Mail. Asking which one to open is a better answer than declining.
    ///
    /// Only ever a question, never an action: enabling an app is the user's decision, and
    /// this is how they get asked rather than told.
    static func appSuggestionForUnnamedRequest(
        query: String, scope: GeneralChatScope, attachedAppNames: [String]
    ) -> [EnableAppRequest] {
        guard scope.isGeneralChat, attachedAppNames.isEmpty else { return [] }
        // Naming an app already puts the request through the gate above.
        guard GeneralAIActionResolver.shared.namedInstalledApp(in: query) == nil else {
            return []
        }
        return Array(subjectApps(in: query).prefix(3))
            .map { EnableAppRequest(name: $0.name, bundleId: $0.bundleId, query: query) }
    }

    /// Apps a sentence is *about* without naming them: "a note" means Notes, "tabs" means
    /// Safari, "reminder" means Reminders.
    ///
    /// Split out because the same knowledge answers two questions. It was reachable only
    /// when a request named no app at all, so "create a note of all the open tabs in Safari"
    /// — which names Safari and only implies Notes — could offer one of the two apps it
    /// needed and never the pair.
    static func subjectApps(in query: String) -> [(bundleId: String, name: String)] {
        let lowered = query.lowercased()
        // Subjects, not verbs: the word that says what the question is about.
        let subjects: [(markers: [String], bundleId: String, name: String)] = [
            (["message", "text", "imessage", "talk to", "chat with", "sms"],
             "com.apple.MobileSMS", "Messages"),
            (["email", "mail", "inbox", "sender", "unread"], "com.apple.mail", "Mail"),
            (["meeting", "calendar", "event", "schedule", "appointment", "agenda"],
             "com.apple.iCal", "Calendar"),
            (["reminder", "todo", "to-do", "task list"], "com.apple.reminders", "Reminders"),
            (["note", "notes"], "com.apple.Notes", "Notes"),
            (["browsing", "history", "bookmark", "tab"], "com.apple.Safari", "Safari"),
            (["photo", "picture", "screenshot library"], "com.apple.Photos", "Photos"),
            // Timer/alarm intents belong to Clock, not to the scoped app (#188).
            (["timer", "alarm", "stopwatch"], "com.apple.clock", "Clock"),
        ]
        // Whole words, not substrings.
        //
        // `browser_console_messages` — the name of a Safari MCP tool — contains "message", so a
        // question naming that tool offered to enable Messages instead of answering. The same
        // lesson the app-name matcher already learned: a word inside another word is not that
        // word, and an identifier is full of them.
        let words = Set(
            lowered
                .split { !$0.isLetter && !$0.isNumber }
                .map(String.init))
        func mentions(_ marker: String) -> Bool {
            let parts = marker.split(separator: " ").map(String.init)
            // A multi-word marker ("talk to", "task list") still matches as a phrase.
            guard parts.count == 1 else { return lowered.contains(marker) }
            return words.contains(marker) || words.contains(marker + "s")
        }

        var found: [(bundleId: String, name: String)] = []
        for subject in subjects where subject.markers.contains(where: mentions) {
            // Only apps that are actually here. Offering to enable something not installed
            // is a dead end dressed as an option.
            guard NSWorkspace.shared.urlForApplication(
                withBundleIdentifier: subject.bundleId) != nil
            else { continue }
            found.append((subject.bundleId, subject.name))
        }
        return found
    }

    /// Runs `operation` on a detached task and gives up on it after `seconds`.
    ///
    /// Detached and nonisolated on purpose. When this helper was a method on a @MainActor
    /// type, both the work and the timer inherited that isolation, so the timer could not
    /// be scheduled while the work held the actor — the cap never fired, and a stalled MCP
    /// handshake took the whole turn down with it.
    nonisolated static func withTimeout<T: Sendable>(
        seconds: Double,
        fallback: T,
        label: String = "prompt section",
        operation: @escaping @Sendable () async -> T
    ) async -> T {
        // The group version of this abandoned nothing: see AsyncTimeout for why a turn
        // could sit past its own deadline.
        await AsyncTimeout.run(
            seconds: seconds, fallback: fallback, label: label, operation: operation)
    }

    // MARK: - Tool-less providers

    /// The prose "ask, run, re-ask" loop for a provider with no function-calling of its own.
    ///
    /// General Chat has carried this since it was built for Apple Intelligence: the same
    /// prompt block that hands a tool-calling provider its schemas tells a tool-less one, in
    /// prose, how to ask for a capability by writing one line of JSON —
    /// `GeneralChatCapabilityHub.execute` parses that line, runs the capability through the
    /// same approval gate a native tool call goes through, and the result is handed back as
    /// the next turn. This scoped surface had none of it: one call to `sendMessage`, one
    /// answer, and a question needing even one hop of evidence — "what's on my clipboard,
    /// and does it look like an email?" — failed outright, with the model guessing at a
    /// permission system that does not exist.
    ///
    /// Bounded at four rounds, matching General Chat's own loop, and scoped to this chat's
    /// own app via `.contextDock` — `routingBundleId` is nil for a scope the router does not
    /// resolve to one app (a CLI tool, a bare thread), and `.general` there is strictly more
    /// than the zero capability access this path had before, never less. Cross-app reach is
    /// still `CapabilityAuthorizationGate`'s decision, not this loop's — it runs the same
    /// check a native tool call goes through, whichever scope was picked.
    /// Which `AIConversationScope` the tool-less loop's capability search and execution
    /// run under.
    ///
    /// `routingBundleId` is nil for a scope the router does not resolve to one app — a CLI
    /// tool, a bare thread — and `.general` there is strictly more than the zero capability
    /// access this path had before this loop existed, never less. Cross-app reach past
    /// whichever scope this returns is still `CapabilityAuthorizationGate`'s decision.
    nonisolated static func conversationScope(
        routingBundleId: String?, appName: String
    ) -> AIConversationScope {
        guard let routingBundleId, !routingBundleId.isEmpty else { return .general }
        return .contextDock(bundleID: routingBundleId, appName: appName)
    }

    /// The next turn's question, after a capability call returned in this loop.
    ///
    /// Three things this has to say every time: the result is real ("you are connected to
    /// it"), an empty result is itself an answer rather than a reason to guess, and the
    /// model answers the user's original words rather than drifting onto the tool result as
    /// its own topic.
    nonisolated static func toolResultFollowUp(
        originalQuery: String, label: String, output: String, success: Bool
    ) -> String {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        return """
            SYSTEM NOTE: You just called \(label) and it returned the REAL data below. \
            Never claim you lack access to this — you are connected to it.

            Tool result (\(label))\(success ? "" : " — FAILED"):
            \(trimmed.isEmpty
                ? "(no items were returned — say so, not that you lack access)"
                : String(trimmed.prefix(8_000)))

            Using ONLY this result, answer the user's original question: "\(originalQuery)"
            If you still need another capability, reply with ONLY that JSON directive again.
            """
    }

    /// What a step row should say *while* a directive runs.
    ///
    /// The rows were written after the call returned — "Running X…" appeared once X had
    /// already run — so a turn that pressed a menu item or ran a shell command showed nothing
    /// at the moment it mattered, then collapsed into "11 steps". The owner's words: the
    /// command shows but it did not run, and while running it did not show the command. Half
    /// of that is this line; the other half is calling it before `execute`.
    ///
    /// Names the thing, not the mechanism: a person reading a row wants "Pressing Code ▸ Check
    /// for Updates…", not "running an operateApp invocation".
    @MainActor
    /// "Route: File ▸ New Tab · menu command" — the same line the tool loops state, from the
    /// directive the model wrote (#44).
    static func routeLine(for invocation: AITypedInvocation) -> String? {
        let args = invocation.arguments
        switch invocation.kind {
        case .menuAction:
            return AgentToolNarration.route(
                tool: "run_menu_command", arguments: ["path": args["path"] ?? ""])
        case .operateApp:
            return AgentToolNarration.route(
                tool: "operate_app", arguments: ["target": args["target"] ?? ""])
        case .adapterAction:
            return AgentToolNarration.route(
                tool: "run_adapter_action", arguments: ["action_id": args["actionId"] ?? ""])
        case .mcp, .capability:
            return AgentToolNarration.route(
                tool: "run_capability", arguments: ["capability_id": invocation.capabilityID])
        case .synthesizedScript:
            let lang = invocation.arguments["language"]?.lowercased() == "jxa" ? "jxa" : "applescript"
            return AgentToolNarration.route(
                tool: "run_synthesized_script", arguments: ["language": lang])
        case .axSnapshot:
            return "Route: window elements · read"
        case .axAct:
            return "Route: window element · \(args["action"] ?? "act") \(args["id"] ?? "")"
        case .terminal, .share:
            return nil
        }
    }

    static func runningLabel(for invocation: AITypedInvocation) -> String {
        switch invocation.kind {
        case .synthesizedScript:
            let lang = invocation.arguments["language"]?.uppercased() == "JXA" ? "JXA" : "AppleScript"
            return "Running synthesized \(lang)…"
        case .menuAction:
            let path = (invocation.arguments["path"] ?? "")
                .components(separatedBy: "\u{1F}")
                .filter { !$0.isEmpty }
                .joined(separator: " ▸ ")
            return path.isEmpty ? "Pressing a menu item…" : "Pressing \(path)…"
        case .operateApp:
            let target = invocation.arguments["target"] ?? ""
            return target.isEmpty
                ? "Reading the live menu bar…"
                : "Looking for “\(target)” in the live menu bar…"
        case .axSnapshot:
            return "Reading the app's window…"
        case .axAct:
            return "Operating the app's window…"
        case .terminal:
            // The command itself, because that is the thing the user is deciding about — a
            // row saying "running a command" is the same as saying nothing.
            let command = (invocation.arguments["command"] ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return command.isEmpty ? "Running a command…" : "Running `\(command)`…"
        case .adapterAction:
            let action = invocation.arguments["actionId"] ?? ""
            return action.isEmpty ? "Running an app action…" : "Running \(action)…"
        case .mcp, .capability:
            // The capability's own title is the human sentence — "Read Spotify through
            // its scripting dictionary" — where the id ("dict.query.com.spotify.client")
            // tells a person nothing about what was read or how.
            let title = CapabilityRegistry.shared.capability(id: invocation.capabilityID)?
                .title
                .replacingOccurrences(of: " (asks each time)", with: "")
            return title.map { "\($0)…" } ?? "Running \(invocation.capabilityID)…"
        case .share:
            return "Sharing…"
        }
    }

    private static func runToolLessScopedTurn(
        query: String,
        systemPrompt: String,
        provider: AIProvider,
        apiKey: String?,
        history: [ChatMessage],
        attachments: [URL],
        context: UserContext,
        routingBundleId: String?,
        appName: String,
        taskPlan: FrontmostAppTaskPlan,
        liveAppleData: String,
        onStatus: ((String) -> Void)?
    ) async throws -> Answer {
        let conversationScope = Self.conversationScope(
            routingBundleId: routingBundleId, appName: appName)

        // One registry turn for the whole loop (E1c). The capabilities DoraX runs between
        // passes are gated and recorded against it, and a Claude Code pass joins it rather than
        // starting a record that has forgotten the mail it was just handed.
        let registry = AgentToolRegistry.shared
        let chat = ClaudeCodeChat.scope
        let earlier = ClaudeCodeCLIService.sessionTaint(chat)
        let turn = registry.beginTurn(
            userText: TurnUserText.resolve(history: history, message: query),
            promptBlocks: [systemPrompt, query],
            startsPrivate: OutboundGate.isPrivateDataApp(bundleID: routingBundleId)
                || earlier.readPrivateData,
            startsUntrusted: OutboundGate.isThirdPartyContentApp(bundleID: routingBundleId)
                || earlier.readUntrustedContent,
            query: query,
            provider: provider,
            surfaceReadsOnly: TurnToolBudget.current?.surfaceReadsOnly ?? false,
            effect: TurnEffect.decide(query))
        defer {
            ClaudeCodeCLIService.noteRead(registry.taint.taint(for: turn), in: chat)
            registry.endTurn(turn)
        }

        // Claude Code with the DoraX MCP server on reaches capabilities as real tools, so it
        // gets them listed first and the prose "ask, run, re-ask" protocol is left out —
        // two protocols for the same capability is how it ended up hand-writing osascript.
        let mcpCapabilityBlock: String? = await MainActor.run {
            guard provider == .claudeCode,
                UserDefaults.standard.bool(forKey: DoraXMCPServer.enabledKey)
            else { return nil }
            let bundleID = routingBundleId.flatMap { $0.isEmpty ? nil : $0 }
            DoraXMCPServer.shared.capabilityTurn = DoraXMCPServer.CapabilityTurn(
                scope: bundleID.map { .app(bundleId: $0) }, userRequest: query,
                onProgress: onStatus.map { report in { step in report(step) } })
            return CapabilityRegistry.shared.cliPromptBlock(for: bundleID, appName: appName)
        }
        defer {
            if mcpCapabilityBlock != nil {
                Task { @MainActor in DoraXMCPServer.shared.capabilityTurn = nil }
            }
        }

        let toolsBlock: String
        if let mcpCapabilityBlock {
            toolsBlock = mcpCapabilityBlock
        } else {
            toolsBlock = await withTimeout(
                seconds: 8, fallback: "", label: "scoped tool-less capability block"
            ) {
                await GeneralChatCapabilityHub.shared.capabilityPromptBlock(
                    compact: provider == .onDevice,
                    query: query,
                    scope: conversationScope,
                    characterBudget: AIContextBudget.characterBudget(for: provider))
            }
        }
        let promptWithTools = toolsBlock.isEmpty ? systemPrompt : systemPrompt + "\n\n" + toolsBlock

        var loopHistory = history
        var loopQuery = query
        var toolChips: [String] = liveAppleData.isEmpty ? [] : ["Live app data · just now"]
        // Tracked so the "this provider cannot act" notice is never shown underneath an
        // answer where something visibly ran — a capability reached for and returned is not
        // the one-shot blindness the notice exists to explain.
        var executedAnything = false

        for _ in 0..<4 {
            onStatus?(toolChips.isEmpty ? "Thinking…" : "Reading tool result…")
            let raw = try await ClaudeCodeChat.$turn.withValue(turn) {
                try await AIProviderService.shared.sendMessage(
                    loopQuery,
                    context: context,
                    provider: provider,
                    apiKey: apiKey,
                    conversationHistory: loopHistory,
                    additionalContextPrompt: promptWithTools,
                    attachments: attachments.map(AIAttachment.inferred(from:)),
                    // This surface supplies its own capability catalogue; letting the provider
                    // also match a CLI package teaches a [TERMINAL_COMMAND: …] protocol that
                    // nothing here executes, and the directive ends up printed at the user.
                    surfaceScoped: true,
                    // A CLI provider's own steps belong in the same live list DoraX fills for
                    // its own work, rather than in a transcript nobody has open.
                    onStatus: onStatus.map { report in { step in
                        Task { @MainActor in report(step) }
                    } }
                )
            }

            // Say what is about to happen before it happens. The directive is already in the
            // answer text; reading it here costs nothing and is the difference between a live
            // row and a receipt.
            let announced = AITypedInvocationResolver.invocation(from: raw)
            if let announced {
                if let route = Self.routeLine(for: announced) { onStatus?(route) }
                onStatus?(Self.runningLabel(for: announced))
            }
            let call = await GeneralChatCapabilityHub.shared.execute(
                raw, scope: conversationScope, turn: turn, chatScope: chat)
            // The lane decision ("Lane: data") into the trace, so the Progress panel shows
            // why the turn acted (plan §3, #199). Before the result line, in the order it
            // happened.
            for step in call.laneSteps { onStatus?(step) }
            guard call.handled else {
                var text = ChatAnswerSanitizer.clean(raw)
                // The last rung, offered by DoraX rather than asked for by the model. Three
                // turns in a row ended with the model naming operate_app as the thing it
                // lacked while the item sat in the live menu bar — noticing you have run out
                // of routes is this layer's job, not the model's.
                if !Self.queryBlocksWrites(query),
                    ComputerUseFallback.shouldOffer(
                        intent: taskPlan.intent, ranAnything: executedAnything,
                        bundleID: routingBundleId ?? ""),
                    let pressed = await ComputerUseFallback.offer(
                        query: query, bundleID: routingBundleId ?? "", appName: appName)
                {
                    text += ComputerUseFallback.note(for: pressed)
                    return Answer(
                        text: text, toolChips: toolChips + [pressed.displayCommand])
                }
                // The model cannot know why a request to *do* something failed here — it
                // was given neither tools nor the reason — unless something in this very
                // loop already ran.
                let notice = executedAnything
                    ? nil
                    : ProviderActionNotice.note(
                        provider: provider, intent: taskPlan.intent,
                        // Live app data is evidence too: this turn read the user's real tabs
                        // and then told them it could not act.
                        producedEvidence: !toolChips.isEmpty)
                return Answer(text: text + (notice ?? ""), toolChips: toolChips)
            }

            executedAnything = true
            toolChips.append(call.label)
            // Past tense, because by here it has. The row above it said what was running —
            // in the capability's own words when it has a title, so a dictionary read reads
            // as one instead of as an id.
            let ranLabel: String = {
                if let id = announced?.capabilityID,
                    let title = CapabilityRegistry.shared.capability(id: id)?.title
                {
                    return title.replacingOccurrences(of: " (asks each time)", with: "")
                }
                return call.label
            }()
            onStatus?(
                call.success
                    ? (ranLabel == call.label ? "Ran \(call.label)" : ranLabel)
                    : "\(ranLabel) did not run")
            loopHistory.append(ChatMessage(role: .user, content: loopQuery))
            loopHistory.append(ChatMessage(role: .assistant, content: raw))
            // A private read (Calendar, Mail, notes, clipboard, a page) is not handed back to a
            // model that may not see it.
            let followUpOutput = announced.map {
                PrivateContextPolicy.gatedInvocationOutput(
                    call.output, kind: $0.kind, capabilityID: $0.capabilityID, provider: provider)
            } ?? call.output
            loopQuery = Self.toolResultFollowUp(
                originalQuery: query, label: call.label, output: followUpOutput,
                success: call.success)
        }

        // Loop budget exhausted — one final forced plain answer, same as General Chat's own
        // exhaustion path.
        onStatus?("Writing answer…")
        let finalRaw = try await ClaudeCodeChat.$turn.withValue(turn) {
            try await AIProviderService.shared.sendMessage(
                loopQuery + "\n\nAnswer in plain language now. Do NOT call any more tools.",
                context: context,
                provider: provider,
                apiKey: apiKey,
                conversationHistory: loopHistory,
                additionalContextPrompt: promptWithTools,
                attachments: attachments.map(AIAttachment.inferred(from:)),
                surfaceScoped: true
            )
        }
        return Answer(text: ChatAnswerSanitizer.clean(finalRaw), toolChips: toolChips)
    }

    // MARK: - Shared context blocks

    /// Names the files attached to this message and says they are what "this file" means.
    nonisolated static func attachmentsPromptBlock(_ attachments: [URL]) -> String {
        guard !attachments.isEmpty else { return "" }
        let paths = attachments.prefix(10).map { "- \($0.path)" }.joined(separator: "\n")
        return """
            ATTACHED TO THIS MESSAGE (\(attachments.count)):
            \(paths)
            "This file", "it", "these" and "the attachment" mean these files — not the \
            Finder selection and not the app behind the chat. Do not look for a selection \
            first. Their extracted contents are at the end of this prompt; read_file reads \
            one by its path if you need more.
            """
    }

    /// Image files a provider can be shown directly. Capped: a folder of forty photos sent
    /// as vision blocks is a very expensive way to answer one question, and the first few
    /// are what "these" almost always means.
    static func selectedImages(in selection: [URL], limit: Int = 6) -> [URL] {
        let imageTypes: Set<String> = [
            "png", "jpg", "jpeg", "heic", "heif", "gif", "tiff", "bmp", "webp",
        ]
        return selection
            .filter { imageTypes.contains($0.pathExtension.lowercased()) }
            .prefix(limit)
            .map { $0 }
    }

    /// What the user is pointing at, named in full.
    ///
    /// A count alone ("3 files selected") leaves the model to ask which — and the whole
    /// value of a selection is that the user has already said. Capped, because a selection
    /// of two hundred files is a scope, not a list.
    static func selectionBlock(_ selection: [URL]) -> String? {
        guard !selection.isEmpty else { return nil }
        let shown = selection.prefix(30)
        var lines = [
            "SELECTED IN FINDER RIGHT NOW (\(selection.count) item\(selection.count == 1 ? "" : "s"))"
        ]
        lines += shown.map { "- \($0.path)" }
        if selection.count > shown.count {
            lines.append("…and \(selection.count - shown.count) more.")
        }
        lines.append(
            "\"these\", \"them\", \"the selected files\" and \"this one\" mean exactly these "
                + "paths. Act on them rather than searching for something similar.")
        return lines.joined(separator: "\n")
    }

    /// Today's date and time, in the model's prompt. A chat that cannot resolve "today"
    /// answers calendar and reminder questions against nothing.
    static func dateTimeBlock() -> String {
        let now = Date()
        let formatter = DateFormatter()
        formatter.dateStyle = .full
        formatter.timeStyle = .medium
        let localDateTime = formatter.string(from: now)
        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.timeZone = .current
        let isoDateTime = isoFormatter.string(from: now)

        return """
            CURRENT DATE & TIME:
            - Local: \(localDateTime)
            - ISO 8601: \(isoDateTime)
            - Time Zone: \(TimeZone.current.identifier)
            Use this exact date/time for relative time references like today, yesterday, tomorrow, recent, and this week.
            """
    }

    /// What the app has open right now, read from its own accessibility element rather
    /// than from whichever app the last global snapshot belongs to.
    nonisolated static func liveWindowFacts(bundleID: String) -> String? {
        guard let running = NSRunningApplication
            .runningApplications(withBundleIdentifier: bundleID).first,
            running.processIdentifier > 0
        else { return nil }

        let appElement = AXUIElementCreateApplication(running.processIdentifier)
        AXUIElementSetMessagingTimeout(appElement, 1.0)

        func string(_ element: AXUIElement, _ attribute: String) -> String? {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success
            else { return nil }
            if let text = value as? String {
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : trimmed
            }
            return nil
        }

        var lines: [String] = []

        var focused: CFTypeRef?
        if AXUIElementCopyAttributeValue(
            appElement, kAXFocusedWindowAttribute as CFString, &focused) == .success,
            let window = focused as! AXUIElement?
        {
            if let title = string(window, kAXTitleAttribute as String) {
                lines.append("Front window title: \(title)")
            }
            if let document = string(window, kAXDocumentAttribute as String) {
                lines.append("Open document: \(URL(string: document)?.path ?? document)")
            }
        }

        var windowsValue: CFTypeRef?
        if AXUIElementCopyAttributeValue(
            appElement, kAXWindowsAttribute as CFString, &windowsValue) == .success,
            let windows = windowsValue as? [AXUIElement], !windows.isEmpty
        {
            let titles = windows.prefix(8).compactMap { string($0, kAXTitleAttribute as String) }
            if titles.count > 1 {
                lines.append("Open windows (\(windows.count)): " + titles.joined(separator: ", "))
            }
        }

        guard !lines.isEmpty else { return nil }
        return "Live window state (read just now, factual):\n" + lines.joined(separator: "\n")
    }

    /// The page a browser scope is currently on. "What page am I on?" is answerable from
    /// the browser itself; without this the window had the app's capability list and no
    /// idea what was open in it, so it offered to reload a page it could not name.
    static func browserPageFacts(bundleID: String, query: String? = nil) -> String? {
        guard ScopedAppPromptBuilder.isBrowserBundle(bundleID) else { return nil }
        guard let facts = unguardedBrowserPageFacts(bundleID: bundleID, query: query) else {
            return nil
        }
        // A page SensitivePageGuard refuses contributes its reason, never its title or text.
        if let withheld = ScopedGroundingBlocks.withheldPageBlock(forURL: facts.url) {
            return withheld
        }
        return facts.text
    }

    private static func unguardedBrowserPageFacts(
        bundleID: String, query: String?
    ) -> (url: String, text: String)? {
        let detector = ContextDetector.shared
        switch bundleID {
        case "com.apple.Safari":
            if SafariBrowserBridge.shared.isFresh,
                let context = SafariBrowserBridge.shared.currentContext()
            {
                let text = context.compactedPageText(for: query, limit: 5_000)
                return (context.url, "Current page (read just now, factual):\nTitle: \(context.title)\n"
                    + "URL: \(context.url)\nPage content:\n\(text)")
            }
            if let page = detector.getSafariContext() {
                return (page.url, "Current page (read just now, factual):\nTitle: \(page.title)\nURL: \(page.url)")
            }
        case "com.google.Chrome":
            if let page = detector.getChromeContext() {
                return (page.url, "Current page (read just now, factual):\nTitle: \(page.title)\nURL: \(page.url)")
            }
        case "company.thebrowser.Browser":
            if let page = detector.getArcContext() {
                return (page.url, "Current page (read just now, factual):\nTitle: \(page.title)\nURL: \(page.url)")
            }
        default:
            break
        }
        return nil
    }

    /// Recent history for a browser scope, and an honest account of where it came from.
    ///
    /// The library reads Safari's History.db directly, which needs Full Disk Access. Without
    /// it the read returns nothing and the answer became "no visits in that time range" —
    /// which is false, and unfixable by the user because nothing said what was wrong. The
    /// app's own History menu is already cached, so it stands in when the database cannot
    /// be read.
    static func browserHistoryFacts(bundleID: String, appName: String) -> String? {
        guard ScopedAppPromptBuilder.isBrowserBundle(bundleID) else { return nil }

        let menuItems = AppMenuCapabilityCache.shared.menuItems(
            bundleIdentifier: bundleID, appName: appName, query: "History", maxResults: 40)
        let historyEntries = menuItems
            .filter { $0.isLeaf && $0.path.first == "History" }
            .map { $0.path.last ?? "" }
            .filter { title in
                !title.isEmpty
                    && !["Show Personal History", "Back", "Forward", "Home", "Clear History…",
                         "Reopen Last Closed Window", "Reopen All Windows from Last Session",
                         "Return to Search Results"].contains(title)
            }

        var lines: [String] = []
        if !historyEntries.isEmpty {
            let age = AppMenuCapabilityCache.shared.snapshotAge(bundleIdentifier: bundleID)
            let readWhen = age.map { "read \(Int($0 / 60)) min ago" } ?? "from the menu cache"
            lines.append("## \(appName) — History menu (\(readWhen), factual)")
            lines.append(
                "These are the entries in \(appName)'s own History menu. They are real visits, "
                + "in most-recent-first order, though the menu carries no timestamps.")
            lines += historyEntries.prefix(25).map { "- \($0)" }
        }

        // Say when the fuller source is unavailable, so an incomplete answer is not
        // mistaken for an empty history.
        if bundleID == "com.apple.Safari" {
            let dbPath = NSHomeDirectory() + "/Library/Safari/History.db"
            if !FileManager.default.isReadableFile(atPath: dbPath) {
                lines.append(
                    "Safari's full history database is not readable — DoraX needs Full Disk "
                    + "Access in System Settings → Privacy & Security to read dated history. "
                    + "Say that plainly if the user asks about a date range; do not report "
                    + "an empty history.")
            }
        }

        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    /// Turns an already-observed menu snapshot into read-only evidence for a question.
    /// This never opens or clicks a menu. It is deliberately separate from menu-command
    /// routing: labels such as History entries can answer a question, while pressing one
    /// would navigate the app and answer nothing about the list as a whole.
    static func menuSnapshotEvidence(
        query: String, appName: String, paths: [[String]], age: TimeInterval?,
        hasDictionaryReader: Bool = false
    ) -> ObservedMenuEvidence? {
        let normalized = query.lowercased()
        let queryWords = Set(normalized.split { !$0.isLetter && !$0.isNumber }.map(String.init))
        guard !queryWords.isEmpty else { return nil }

        // A menu is a list of commands, so it cannot say how many notes, emails or reminders
        // exist — however well its name matches. "how many notes do i have?" was answered with
        // the contents of the Notes menu, from a snapshot 1700 minutes old, and the count was
        // never attempted. Counting questions belong to a reader.
        guard !normalized.contains("how many"), !normalized.contains("how much") else {
            return nil
        }

        // What is playing *now* is live state, not a menu. Spotify's Playback menu lists
        // Next/Pause/Previous/Shuffle and says nothing about the current track, yet
        // "what's playing?" matched it and was answered with that list — from a snapshot,
        // with no reader tried. A present-tense media question must fall through to a
        // reader; only a question about the menu itself may be answered by the menu.
        // This only applies when the app actually HAS a reader (a learned scripting
        // dictionary here). Suppressing the menu for every app made the menu evidence
        // disappear for apps whose only truthful answer is the menu — a video player with
        // no dictionary was told nothing at all when the snapshot did hold the answer.
        let presentTenseMedia: Set<String> = ["playing", "watching", "listening"]
        let menuWords: Set<String> = ["menu", "menus", "command", "commands", "option", "options"]
        if hasDictionaryReader,
            !queryWords.isDisjoint(with: presentTenseMedia),
            queryWords.isDisjoint(with: menuWords)
        {
            return nil
        }

        var evidenceWords = queryWords
        let mediaReadWords: Set<String> = [
            "watch", "watched", "watching", "view", "viewed", "video", "videos",
            "movie", "movies", "play", "played", "playing", "listen", "listened",
            "song", "songs", "track", "tracks",
        ]
        if !queryWords.isDisjoint(with: mediaReadWords) {
            evidenceWords.formUnion(["history", "playback", "recent", "previous"])
        }
        if queryWords.contains("before") || queryWords.contains("previously") {
            evidenceWords.formUnion(["history", "recent", "previous"])
        }

        var grouped: [String: [[String]]] = [:]
        var rootOrder: [String] = []
        for path in paths {
            let clean = path.map {
                $0.trimmingCharacters(in: .whitespacesAndNewlines)
            }.filter { !$0.isEmpty && $0 != "-" }
            guard clean.count > 1, let root = clean.first else { continue }
            let key = root.lowercased()
            if grouped[key] == nil { rootOrder.append(key) }
            grouped[key, default: []].append(clean)
        }

        // Every app's application menu carries the app's own name, so the app name in a
        // question scores a direct hit on a menu that holds About, Settings, Hide and Quit —
        // which answers nothing anyone asks about the app's contents.
        let appNameWords = Set(
            appName.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))

        let candidates = rootOrder.compactMap { key -> (key: String, score: Int, count: Int)? in
            guard let rows = grouped[key], let displayRoot = rows.first?.first else { return nil }
            let rootIsTheApplicationMenu = !appNameWords.isEmpty
                && Set(displayRoot.lowercased().split { !$0.isLetter && !$0.isNumber }
                    .map(String.init)) == appNameWords
            guard !rootIsTheApplicationMenu else { return nil }
            let rootWords = Set(
                displayRoot.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
            let direct = rootWords.intersection(queryWords).count
            let expanded = rootWords.intersection(evidenceWords).count
            let score = direct * 4 + expanded * 2
            guard score > 0 else { return nil }
            return (key, score, rows.count)
        }
        guard let winner = candidates.max(by: {
            $0.score == $1.score ? $0.count < $1.count : $0.score < $1.score
        }), let rows = grouped[winner.key], let displayRoot = rows.first?.first
        else { return nil }

        let actionPrefixes = [
            "clear ", "delete ", "remove ", "erase ", "show all ", "manage ",
            "back", "forward", "home", "reopen ", "quit ",
        ]
        var seen = Set<String>()
        let entries = rows.compactMap { path -> String? in
            guard let title = path.last else { return nil }
            let key = title.lowercased()
            guard key != displayRoot.lowercased(),
                !actionPrefixes.contains(where: key.hasPrefix),
                !key.hasSuffix("%"),
                seen.insert(key).inserted
            else { return nil }
            return title
        }
        guard !entries.isEmpty else { return nil }

        let freshness: String = {
            guard let age else { return "from the app's saved menu snapshot" }
            if age < 5 { return "observed just now" }
            if age < 60 { return "observed \(Int(age)) seconds ago" }
            return "observed \(Int(age / 60)) minutes ago"
        }()
        return ObservedMenuEvidence(
            appName: appName, root: displayRoot, freshness: freshness,
            entries: Array(entries.prefix(30)), age: age)
    }

    static func menuSnapshotFactBlock(
        query: String, appName: String, paths: [[String]], age: TimeInterval?,
        hasDictionaryReader: Bool = false
    ) -> String? {
        menuSnapshotEvidence(
            query: query, appName: appName, paths: paths, age: age,
            hasDictionaryReader: hasDictionaryReader)?.promptBlock
    }

    static func observedMenuEvidence(
        bundleID: String, appName: String, query: String
    ) -> ObservedMenuEvidence? {
        guard GeneralAIActionResolver.shared.asksOnly(query) else { return nil }
        let running = NSWorkspace.shared.runningApplications.first {
            $0.bundleIdentifier?.caseInsensitiveCompare(bundleID) == .orderedSame
                && !$0.isTerminated
        }
        var items: [AXMenuItem] = []
        var age: TimeInterval?
        if let running {
            items = AXMenuReader.shared.peekCachedAllMenuItems(for: running.processIdentifier)
            if !items.isEmpty { age = 0 }
        }
        if items.isEmpty {
            items = AppMenuCapabilityCache.shared.menuItems(
                bundleIdentifier: bundleID, appName: appName, query: "", maxResults: 120)
            age = AppMenuCapabilityCache.shared.snapshotAge(bundleIdentifier: bundleID)
        }
        let paths = items.filter(\.isLeaf).map(\.path)
        // Only a dictionary-backed app has a better reader to fall through to, so only
        // then does a present-tense media question suppress the menu evidence.
        let hasDictionaryReader = AppDictionaryStore.shared
            .dictionary(forBundleID: bundleID).map { !$0.isEmpty } ?? false
        return menuSnapshotEvidence(
            query: query, appName: appName, paths: paths, age: age,
            hasDictionaryReader: hasDictionaryReader)
    }

    static func observedMenuFacts(bundleID: String, appName: String, query: String) -> String? {
        observedMenuEvidence(bundleID: bundleID, appName: appName, query: query)?.promptBlock
    }

    // MARK: - Request

    /// True when the active turn's read/write effect or surface restricts changes (#504).
    static func queryBlocksWrites(_ query: String) -> Bool {
        TurnEffect.decide(query) == .read || (TurnToolBudget.current?.surfaceReadsOnly ?? false)
    }

    private static func activeReadOnlyRefusalMessage() -> String {
        (TurnToolBudget.current?.surfaceReadsOnly ?? false)
            ? AgentToolRegistry.surfaceReadsOnlyRefusal
            : AgentToolRegistry.questionTurnRefusal
    }

    /// Asks the provider about an app or CLI scope with the grounding above, and lets it
    /// run what it finds. Commands still go through TerminalCommandExecutor, so approval
    /// behaves exactly as it does in the dock — a different window is not a reason to
    /// lower a gate.
    static func send(
        scope: GeneralChatScope,
        appName: String,
        query: String,
        history: [ChatMessage],
        attachments: [URL] = [],
        extraAppNames: [String] = [],
        /// What was highlighted in Finder when the question was asked, already narrowed to
        /// this scope by the caller. Empty means the scope itself is the subject.
        finderSelection: [URL] = [],
        /// A skill the user chose for this request. Present means the route decision is
        /// already made, so the picker is skipped rather than asked again.
        skillOverride: String? = nil,
        /// Called while the provider writes, when it supports streaming.
        ///
        /// Text arriving before a `toolCallStarted` is narration the model wrote on its way
        /// to using a tool; the answer that replaces it comes from the round *after* the
        /// tools ran. A surface showing these should clear what it has drawn when a tool
        /// call starts, or the finished answer will appear underneath a sentence that was
        /// only ever the model thinking out loud.
        onStream: (@Sendable (AIProviderStreamEvent) -> Void)? = nil,
        /// What the turn is doing right now, in words a person can read: "Running mole
        /// scan…", "Verifying the result…". A surface with a status line shows these; one
        /// without passes nil and loses nothing.
        onStatus: ((String) -> Void)? = nil
    ) async throws -> Answer {
        CrashAndUsageStore.current.recordChatTurn(
            scope: scope,
            extraAppNames: extraAppNames
        )
        // One record per turn in the turn log, when it is on: the prompt's sections, every
        // provider pass, and the checks that fired, whichever route the turn takes below.
        //
        // The chat and what its user typed are bound for the turn, so the Claude Code CLI knows
        // whether it may hold its own network and shell (E1c), and the outbound gate knows which
        // addresses the user typed rather than the follow-up prompts DoraX composes.
        let ((answer, trackedRunIDs), withheld, carried) = try await PrivateContextPolicy.trackTurn {
            try await TurnRecorder.run(provider: AppSettings.shared.selectedAIProvider.rawValue) {
                try await ClaudeCodeChat.$scope.withValue(scope) {
                    try await TurnEffect.$current.withValue(TurnEffect.decide(query)) {
                        try await TurnUserText.bind(history: history, query: query) {
                            try await TaskRunStore.observeTrackedRuns {
                                try await sendUntraced(
                                    scope: scope, appName: appName, query: query, history: history,
                                    attachments: attachments, extraAppNames: extraAppNames,
                                    finderSelection: finderSelection, skillOverride: skillOverride,
                                    onStream: onStream, onStatus: onStatus)
                            }
                        }
                    }
                }
            }
        }
        var mutableAnswer = answer
        if !mutableAnswer.evidenceReceipts.isEmpty {
            if trackedRunIDs.isEmpty {
                TaskRunStore.current.recordStandaloneRun(
                    request: query,
                    provider: "deterministic",
                    receipts: mutableAnswer.evidenceReceipts)
            } else if let primaryRunID = trackedRunIDs.first {
                TaskRunStore.current.mergeReceipts(
                    mutableAnswer.evidenceReceipts, onto: primaryRunID)
            }
        }
        // Private context was left out of this turn: say so under the answer, once.
        if withheld, !mutableAnswer.text.contains(PrivateContextPolicy.withheldNote) {
            mutableAnswer.text += "\n\n" + PrivateContextPolicy.withheldNote
        }
        // #205: a verified read the model just solved is kept, so the next one like it skips the
        // model. Taken here, after the answer is assembled, so every provider pass is included.
        let captureOutcome = SolvedSkillCapture.captureIfEligible(
            query: query, scope: scope, answer: mutableAnswer,
            toolCalls: SolvedSkillToolCallCollector.shared.take(scope: scope))
        var tagged = mutableAnswer
        tagged.usedPrivateContext = carried
        tagged.savedSkill = captureOutcome.savedSkill
        tagged.pendingWriteSkillOffer = captureOutcome.pendingWriteSkillOffer
        return tagged
    }

    private static func sendUntraced(
        scope: GeneralChatScope,
        appName: String,
        query: String,
        history: [ChatMessage],
        attachments: [URL],
        extraAppNames: [String],
        finderSelection: [URL],
        skillOverride: String?,
        onStream: (@Sendable (AIProviderStreamEvent) -> Void)?,
        onStatus: ((String) -> Void)?
    ) async throws -> Answer {
        let settings = AppSettings.shared
        let provider = settings.selectedAIProvider
        let rawKey = provider.requiresAPIKey ? settings.getAPIKey(for: provider) : ""
        let apiKey: String? = rawKey.isEmpty ? nil : rawKey

        log.notice("send start scope=\(scope.storageKey, privacy: .public) provider=\(provider.rawValue, privacy: .public)")

        // (#188) On-device pre-guards: short-circuit before routing so the model never runs.
        if provider == .onDevice {
            if DockCore.looksLikeOnDeviceShellQuery(query) {
                return Answer(
                    text: "On‑device intelligence can't run shell commands — try switching to a cloud provider for that.",
                    toolChips: [])
            }
            if let timerSecs = DockCore.parseOnDeviceTimerSeconds(query) {
                await MainActor.run {
                    DynamicNotchState.shared.startTimer(seconds: timerSecs, label: "Timer")
                }
                return Answer(text: "⏱ Timer started.", toolChips: [])
            }
        }

        // Window arrangement fast-path: direct execution, 0 LLM tokens.
        if !Self.queryBlocksWrites(query),
            let (command, app) = WindowArrangementFastPath.resolve(query: query, scope: scope)
        {
            return WindowArrangementFastPath.execute(command: command, app: app)
        }

        // Rows belong to the turn that read them. Clearing here means last turn's notes can
        // never appear under this turn's answer, which is worse than showing none — a stale
        // card looks current.
        ChatResultRowCollector.shared.begin(scope: scope)
        SolvedSkillToolCallCollector.shared.begin(scope: scope)

        // The same for the "which should I use?" choices: a new turn supersedes a prior
        // unanswered question, so drop its pending routes now. Any choices this turn itself
        // raises are stored again below (`rememberPendingRoutes`); a turn that resolves
        // without asking leaves none behind to be tapped into a later turn (#43).
        clearPendingRoutes(scope: scope)

        // The registry is refreshed per turn by the dock engine's preflight, but this
        // surface assembles its own prompt and never went through that path — so a
        // dictionary the store had learned for this app (P13 #208) stayed unregistered
        // until some other chat happened to refresh it. The hand check showed exactly
        // that: Spotify answered "what's playing" from its window title, "list tracks"
        // said "no linked reader", and "Can do here" listed menu commands only.
        //
        // A cold cache must not lose the first turn: await the scan here, for the app this
        // thread is scoped to and any app the user attached. The grant is explicit — the
        // thread's own app, plus the attached apps; scanning alone never registers
        // anything — and the prompt below is built from the manifest that landed.
        var dictionaryGrants: Set<String> = []
        if case .app(let bundleID) = scope, !bundleID.isEmpty {
            dictionaryGrants.insert(bundleID)
        }
        for name in extraAppNames {
            let bundleID =
                NSWorkspace.shared.runningApplications
                .first { $0.localizedName == name }?.bundleIdentifier
                ?? InstalledApplicationsCatalog.cachedInstalledApps()
                .first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.bundleId
            if let bundleID { dictionaryGrants.insert(bundleID) }
        }
        for bundleID in dictionaryGrants
        where AppAdapterManager.shared.adapter(for: bundleID) == nil {
            // The chat's own app name is the human one; an attached app's name is resolved
            // by the store from its bundle, so a folder/CLI thread never labels app B as A.
            var name = ""
            if case .app(let scopedBundleID) = scope, scopedBundleID == bundleID {
                name = appName
            }
            _ = await AppDictionaryStore.shared.ensureScanned(
                bundleID: bundleID, appName: name, grants: dictionaryGrants)
        }
        CapabilityRegistry.shared.refreshBuiltInMCPs(dictionaryGrants: dictionaryGrants)

        // Local inspection precedes app access and specialist bridges. "Is Claude Code
        // installed?" is not a request for Claude Code to inspect a repository, and "is
        // LLMBrain installed?" is not a request for an LLMBrain app adapter. Classify the
        // evidence needed before choosing a product route.
        // Installation state belongs to the Mac, not to whichever chat scope happened to
        // be active when the question was asked. The parser is intentionally narrow, so an
        // explicit local-inspection request is safe to answer before app-specific routing in
        // every scope.
        if let request = LocalInstallationCheck.parse(query) {
            onStatus?("Checking whether \(request.displayName) is installed…")
            let result = LocalInstallationCheck.inspect(request)
            return Answer(
                text: result.answer,
                toolChips: [],
                evidenceReceipts: [result.receipt],
                trace: result.trace)
        }

        // Ask before reaching. This also runs before any tool or capability work, so a
        // question about an app outside the chat's scope can never stall on a tool it was
        // never allowed to use.
        if let request = appNeedingAccess(
            query: query, scope: scope, attachedAppNames: extraAppNames)
        {
            log.notice("stage: access gate — \(request.bundleId, privacy: .public)")
            let inAppThread = { if case .app = scope { return true } else { return false } }()
            return Answer(
                text: inAppThread
                    ? "That needs **\(request.name)**, and this chat is scoped to \(appName). "
                        + "DoraX won't reach into another app without asking — enable "
                        + "\(request.name) below and I'll use its own tools rather than "
                        + "driving its menus."
                    : "**\(request.name)** isn't in this chat's scope yet. General Chat only reads "
                    + "the apps you choose, so you stay in control — enable it below to let me "
                    + "answer about \(request.name).",
                toolChips: [],
                enableApp: request)
        }
        // U2c/U2d: OS system primitives (calendar, reminders, contacts, notes, screenshots)
        // are answered from local data before the provider runs. Without this the query
        // reaches the AI provider which hallucinates about data it cannot see.
        if scope.isGeneralChat,
           let domain = ReadOnlyDataRouter.domain(for: query),
           domain.isOSPrimitive,
           let readAnswer = await DockEngine.shared.core.readOnlyCapabilityAnswer(query: query)
        {
            log.notice("stage: read-only OS primitive")
            TurnRecorder.current?.noteRouteSource(.rule)
            onStatus?("Reading local data…")
            return Answer(
                text: readAnswer,
                toolChips: [],
                evidenceReceipts: [
                    DoraXActionReceipt(
                        command: "read_local_data(\(domain.rawValue))",
                        output: readAnswer,
                        success: true
                    )
                ])
        }
        // Open tabs, browser history, and bookmarks stay local when asked without
        // attachments or selection — avoids spending CLI provider quota (and avoids
        // plugin/banner noise) on questions DoraX already answers directly.
        let scopedBrowserBundleID: String? = {
            if case .app(let bundleId) = scope { return bundleId }
            return nil
        }()
        if attachments.isEmpty, finderSelection.isEmpty, skillOverride == nil,
           DockCore.isBrowserLibraryReadPhrase(
               query.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)),
           let browserAnswer = await DockEngine.shared.core.localBrowserHistoryAnswer(
               query: query,
               scopedBundleId: scopedBrowserBundleID,
               requireAppAdapter: scope.isGeneralChat)
        {
            log.notice("stage: local browser library read")
            TurnRecorder.current?.noteRouteSource(.rule)
            onStatus?("Reading live browser data…")
            return Answer(
                text: browserAnswer,
                toolChips: ["Local browser history"],
                evidenceReceipts: [
                    DoraXActionReceipt(
                        command: "Local browser data", output: browserAnswer, success: true)
                ],
                trace: ["Read live browser data (no model)"])
        }
        // The question needs an app and named none. Ask which, rather than answering from
        // nothing and leaving the user to work out that the app had to be enabled first.
        let suggestions = appSuggestionForUnnamedRequest(
            query: query, scope: scope, attachedAppNames: extraAppNames)
        if let first = suggestions.first {
            log.notice("stage: suggesting scope — \(first.bundleId, privacy: .public)")
            let names = suggestions.map(\.name)
            let list = names.count == 1
                ? names[0]
                : names.dropLast().joined(separator: ", ") + " or " + names[names.count - 1]
            return Answer(
                text: "That looks like a question about \(list). This chat isn't reading any "
                    + "app yet — General Chat only reads what you enable, so nothing is "
                    + "touched until you say so. Enable \(names[0]) below and I'll answer "
                    + "from it.",
                toolChips: [],
                enableApp: first)
        }

        // "test it", "save that as X", "run X" are about the user's own project rather than
        // about an app's capabilities, so they are recognised before route resolution —
        // there is no menu item or MCP tool that means "build what I'm working on".
        if !Self.queryBlocksWrites(query), let intent = WorkbenchIntent.intent(in: query) {
            log.notice("stage: workbench intent")
            TurnRecorder.current?.noteRouteSource(.rule)
            let outcome = await WorkbenchIntent.handle(intent, scope: scope)
            return Answer(
                text: outcome.text, toolChips: outcome.chips,
                proposalJSON: outcome.proposalJSON)
        }
        // #205 (D1): a read DoraX already solved with the model runs again from its saved typed
        // calls, through the same executor and gates, before the model is asked. Any mismatch or
        // failure returns nil and the turn carries on to the model, which repairs the skill.
        // H3 #410: selection-scoped skills cross app boundaries — eligible() merges the bundle's
        // own skills with any selection-type skills whose type matches the current attachments.
        if skillOverride == nil, case .app(let bundleId) = scope {
            let selContext = SlotDerivationContext(
                selectedText: nil,
                selectedFilePaths: attachments.map(\.path),
                appName: appName)
            let eligibleSkills = await SolvedSkillStore.shared.allEligible(
                forBundle: bundleId, context: selContext)
            if let (skill, filled) = SolvedSkillMatch.match(
                query: query, bundleId: bundleId,
                skills: eligibleSkills, context: selContext),
               let answer = await SolvedSkillMatch.run(
                skill, filled: filled, scope: scope, query: query)
            {
                log.notice("stage: saved skill")
                TurnRecorder.current?.noteRouteSource(.rule)
                return answer
            }
        }
        // A question aimed at Claude Code runs Claude Code. It is the only route here that
        // can read the user's repository — files, branch, CLAUDE.md — so answering it from
        // the chat's own model would answer about code in general, and printing a command
        // for the user to run themselves is not answering at all.
        if ClaudeCodeBridge.shouldHandle(query) {
            log.notice("stage: claude code bridge")
            let result = await ClaudeCodeBridge.shared.ask(
                query: query, scope: scope, attachments: attachments,
                onProgress: { activity in
                    // Into the step rows, not only the console. The owner watched their app
                    // be upgraded and could not tell how: the bridge was reporting every
                    // tool call, to a panel nobody had open.
                    onStatus?(activity)
                    ChatConsoleLog.shared.append(
                        .note, title: "claude code", output: activity, success: true,
                        scope: scope)
                })
            return Answer(
                text: result.text,
                toolChips: result.toolsRan.map { "\($0) via Claude Code" },
                consoleOutput: result.transcript.isEmpty ? nil : result.transcript)
        }

        // A request that spans apps gets a plan rather than a route. Candidates are
        // resolved across every app this chat may touch, so the ordering the model does is
        // ordering of real capabilities — not an improvisation it then narrates.
        if !Self.queryBlocksWrites(query), ChatRouteResolver.isActionRequest(query) {
            var crossAppRoutes: [ChatRoute] = []
            var scopeApps: [(String, String)] = []
            if case .app(let bundleId) = scope { scopeApps.append((bundleId, appName)) }
            // A folder thread's actions are Finder's — the same mapping its capabilities
            // and routes already use.
            if scope.folderURL != nil {
                scopeApps.append((ChatAppDirectory.finderBundleID, "Finder"))
            }
            for name in extraAppNames {
                let bundleId =
                    NSWorkspace.shared.runningApplications
                    .first { $0.localizedName == name }?.bundleIdentifier
                    ?? InstalledApplicationsCatalog.cachedInstalledApps()
                    .first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.bundleId
                if let bundleId { scopeApps.append((bundleId, name)) }
            }
            // One app, once. A combined chat can hold an app that is also the thread's own,
            // and resolving its routes twice both doubled the catalogue the model orders from
            // and produced the duplicate ids that crashed the planner.
            var seenScopeApps = Set<String>()
            scopeApps = scopeApps.filter { seenScopeApps.insert($0.0.lowercased()).inserted }

            // Planning used to require two or more apps in the thread, which meant "find
            // the newest export and open it" — two steps in one app — was answered as a
            // single route and quietly did half the job. Several steps is a property of
            // the request, not of how many apps happen to be attached, and the classifier
            // already decides that. Two apps still qualifies on its own, so a combined
            // chat behaves exactly as before.
            let intent = AIRequestClassifier.shared.classify(
                query: query,
                hasExplicitContext: !attachments.isEmpty || !finderSelection.isEmpty)
            let mayNeedPlan = intent.requiresPlanning || scopeApps.count > 1

            if !scopeApps.isEmpty, mayNeedPlan {
                for (bundleId, name) in scopeApps {
                    crossAppRoutes += await ChatRouteResolver.routes(
                        for: query, bundleId: bundleId, appName: name)
                }
                if crossAppRoutes.count > 1,
                    let plan = await ChatPlanRunner.plan(
                        query: query, routes: crossAppRoutes,
                        provider: provider, apiKey: apiKey)
                {
                    log.notice("stage: plan of \(plan.steps.count, privacy: .public) steps")
                    // The thread's own apps, and only those. Routes were resolved from this
                    // set, so a step outside it means the plan drifted from what was
                    // offered — checked per step rather than trusted once.
                    // The plan itself, before anything runs. A person watching should see
                    // what DoraX intends to do while it is doing it — the owner's report was
                    // a spinner, then a paragraph claiming an app could not be launched
                    // while that app sat open on screen.
                    onStatus?("Planned \(plan.steps.count) steps · \(plan.summary)")
                    for (index, step) in plan.steps.enumerated() {
                        onStatus?(
                            "  \(index + 1). \(step.purpose.isEmpty ? step.route.title : step.purpose)"
                            + " — \(step.route.appName) · \(step.route.kind.routeLabel)")
                    }
                    let results = await ChatPlanRunner.run(
                        plan, query: query,
                        authorizedBundleIds: Set(scopeApps.map { $0.0.lowercased() }),
                        conversationScope: scope,
                        onStep: { line in onStatus?(line) })
                    let receipt = ChatPlanRunner.receipt(plan, results: results)
                    let actionReceipts = ChatPlanRunner.actionReceipts(from: results)
                    let allSucceeded = ChatPlanRunner.fullyConfirmed(plan, results: results)
                    // Only a plan that ran end to end is offerable as a recipe. Keeping a
                    // partial one would let "save that as X" preserve a sequence that has
                    // never worked, under a name implying it has.
                    if allSucceeded {
                        WorkbenchIntent.rememberSuccessfulPlan(plan, query: query)
                    }
                    // "Nothing after the failed step was attempted" was appended whenever
                    // the plan was not fully confirmed — including when every step ran and
                    // none failed, and one merely changed nothing observable. It reported
                    // abandoned work that did not exist. The receipt already names what was
                    // skipped, and only when something was.
                    let stoppedEarly = results.count < plan.steps.count
                    return Answer(
                        text: (allSucceeded ? "\(plan.summary)\n\n" : "")
                            + receipt
                            + (stoppedEarly
                                ? "\n\nNothing after that step was attempted."
                                : ""),
                        toolChips: results.map { "\($0.step.route.kind.rawValue) · \($0.step.route.title)" },
                        evidenceReceipts: actionReceipts)
                }
            }
        }

        // Which routes could actually carry this out, resolved before the model is asked
        // anything. Asking the user which to use is only worth it when they differ in
        // consequence — that check is in the resolver.
        // A folder thread routes through Finder: "new folder here", "open this" are Finder
        // work aimed at one directory, and a thread that can list files but not act on
        // them is half a file chat.
        let routingBundleId: String? = {
            switch scope {
            case .app(let bundleId): return bundleId
            case .folder: return ChatAppDirectory.finderBundleID
            default: return nil
            }
        }()
        if let bundleId = routingBundleId, skillOverride == nil {
            // The routes belong to Finder even when the thread is named after a folder —
            // "Invoices can do that more than one way" names the wrong thing.
            let routingAppName =
                bundleId == ChatAppDirectory.finderBundleID && scope.folderURL != nil
                ? "Finder" : appName
            let resolvedRoutes = await ChatRouteResolver.routes(
                for: query, bundleId: bundleId, appName: routingAppName)
            // Questions may use genuine read-only data integrations, but never screen-driving
            // menu commands or writes. A menu click is not a way to find out what a menu lists.
            let permitted = Self.queryBlocksWrites(query)
                || ScopedRecordRead.matches(query: query, bundleId: bundleId)
                ? resolvedRoutes.filter { $0.isReadOnly && !$0.kind.takesTheScreen }
                : resolvedRoutes
            // A destructive command is not an answer to a constructive request. Asked to
            // create a note, this list offered `Edit ▸ Delete Note` third — word overlap put
            // it there, and one mis-click loses the user's work.
            let routes = permitted.filter { ActionReadiness.isOfferable($0, query: query) }
            if ChatRouteResolver.shouldAsk(routes: routes, bundleId: bundleId, query: query) {
                rememberPendingRoutes(routes, scope: scope)
                log.notice("stage: asking which route (\(routes.count, privacy: .public))")
                return Answer.asking(
                    "\(routingAppName) can do that more than one way. Which should I use?",
                    choices: routes.map(\.asActionChoice))
            }
            // The sentence IS one of the routes ("quit mail" is Mail ▸ Quit Mail): run it,
            // rather than asking about it or leaving it to a model.
            if let route = ChatRouteResolver.soleExactRoute(
                routes, query: query, appName: routingAppName)
            {
                log.notice("stage: exact route \(route.kind.rawValue, privacy: .public)")
                TurnRecorder.current?.noteRouteSource(.rule)
                return try await execute(
                    route: route, query: query, history: history, scope: scope,
                    appName: appName, attachments: attachments,
                    extraAppNames: extraAppNames, finderSelection: finderSelection)
            }
            // Already answered for this app and this kind of request: take that route
            // without asking again.
            if let preferred = ChatRoutePreferenceStore.preferredKind(
                bundleId: bundleId, query: query),
                let route = routes.first(where: { $0.kind == preferred })
            {
                TurnRecorder.current?.noteRouteSource(.rule)
                return try await execute(
                    route: route, query: query, history: history, scope: scope,
                    appName: appName, attachments: attachments,
                    extraAppNames: extraAppNames, finderSelection: finderSelection)
            }
            // Deterministic before probabilistic: a read the app can answer itself beats
            // sending the question to a model with a catalogue and hoping it picks well.
            if let route = ChatRouteResolver.unattendedRoute(routes) {
                log.notice("stage: unattended route \(route.kind.rawValue, privacy: .public)")
                TurnRecorder.current?.noteRouteSource(.rule)
                return try await execute(
                    route: route, query: query, history: history, scope: scope,
                    appName: appName, attachments: attachments,
                    extraAppNames: extraAppNames, finderSelection: finderSelection,
                    alternatives: routes)
            }
            // Act by default: no exact match, no learned pick, and no read to run on its own —
            // but the ranking still names one clear primary. Run it rather than handing a
            // settled request to the model (deterministic before probabilistic). Only on an
            // action request, so a question never drives a write; the route's own execution
            // consent still gates a menu press or MCP write at the point of acting.
            if ChatRouteResolver.isActionRequest(query),
                let route = ChatRouteResolver.clearPrimaryRoute(routes)
            {
                log.notice("stage: clear primary route \(route.kind.rawValue, privacy: .public)")
                TurnRecorder.current?.noteRouteSource(.rule)
                return try await execute(
                    route: route, query: query, history: history, scope: scope,
                    appName: appName, attachments: attachments,
                    extraAppNames: extraAppNames, finderSelection: finderSelection,
                    alternatives: routes)
            }
        }

        if case .cli(let command) = scope {
            let routes = ChatRouteResolver.cliRoutes(for: query, command: command)
            if ChatRouteResolver.shouldAsk(
                routes: routes, bundleId: "cli://\(command)", query: query)
            {
                rememberPendingRoutes(routes, scope: scope)
                log.notice("stage: asking which invocation (\(routes.count, privacy: .public))")
                return Answer.asking(
                    "There's more than one \(command) command for that. Which should I run?",
                    choices: routes.map(\.asActionChoice))
            }
            // A single read-only invocation is just the answer: run it and report.
            if routes.count == 1, let route = routes.first, route.isReadOnly {
                TurnRecorder.current?.noteRouteSource(.rule)
                return try await execute(
                    route: route, query: query, history: history, scope: scope,
                    appName: appName, attachments: attachments,
                    extraAppNames: extraAppNames, finderSelection: finderSelection)
            }
        }

        // A simple list question that the app's already-observed menu answers does not
        // need probabilistic planning. Returning typed evidence directly prevents a model
        // from blending History rows with unrelated command labels such as zoom or Quit.
        if case .app(let bundleID) = scope,
            let evidence = observedMenuEvidence(
                bundleID: bundleID, appName: appName, query: query)
        {
            if evidence.isFreshForDirectAnswer {
                log.notice("stage: direct observed menu answer \(evidence.root, privacy: .public)")
                TurnRecorder.current?.noteRouteSource(.rule)
                return Answer(
                    text: evidence.directAnswer,
                    toolChips: ["Observed \(evidence.root) · \(evidence.freshness)"])
            }
            log.notice(
                "stage: skipped stale direct menu answer \(evidence.root, privacy: .public) (\(evidence.freshness, privacy: .public))"
            )
        }

        // Which source this question should be answered from — live state, the app's own
        // documentation, what DoraX has durably learned, or the conversation itself. The
        // dock has decided this per question since it was written; the window asked every
        // question the same way and let the model pick, which is how a "what changed just
        // now" question got answered from a note written last week.
        let effectiveBundleId: String = {
            if case .app(let id) = scope { return id }
            if case .folder = scope { return ChatAppDirectory.finderBundleID }
            if let id = routingBundleId, !id.isEmpty { return id }
            // U2a: General Chat and thread scopes never bleed the previous frontmost app.
            // Falling back to previousFrontmostApp/frontmostApplication pinned General Chat
            // to whatever app happened to be open, injecting its profile and menus.
            if case .general = scope { return "" }
            if case .thread = scope { return "" }
            if let prev = AppDelegate.shared?.previousFrontmostApp,
               let id = prev.bundleIdentifier, id != Bundle.main.bundleIdentifier {
                return id
            }
            if let front = NSWorkspace.shared.frontmostApplication,
               let id = front.bundleIdentifier, id != Bundle.main.bundleIdentifier {
                return id
            }
            return ""
        }()
        let effectiveAppName: String = {
            if !appName.isEmpty { return appName }
            if !effectiveBundleId.isEmpty {
                return NSRunningApplication.runningApplications(withBundleIdentifier: effectiveBundleId).first?.localizedName
                    ?? InstalledApplicationsCatalog.cachedInstalledApps().first { $0.bundleId.caseInsensitiveCompare(effectiveBundleId) == .orderedSame }?.name
                    ?? effectiveBundleId
            }
            return appName
        }()
        let sourceDecision = AgentSourceAuthority.decide(
            query: query,
            scopeBundleId: effectiveBundleId.isEmpty ? nil : effectiveBundleId)
        let taskPlan = FrontmostAppTaskPlan.make(
            query: query,
            bundleId: effectiveBundleId,
            appName: effectiveAppName,
            hasSelection: !finderSelection.isEmpty,
            hasAttachments: !attachments.isEmpty,
            priorConversation: history.suffix(4).map(\.content).joined(separator: "\n"),
            previousUserRequests: history.filter { $0.role == .user }.map(\.content))
        // Assembled into named slots rather than a flat list, so reading order and the
        // budget for a small-context model are one rule shared with the dock instead of two
        // that drifted. This surface had no budget at all: on Apple's on-device model the
        // full inventory overran the window and the reply never arrived.
        var prompt = ScopedPromptAssembler()
        prompt.set(.sourceRule, [
            sourceDecision.promptRule, dateTimeBlock(), UntrustedContent.rule,
            RequestLane.menuRouteInstruction(for: query),
        ].joined(separator: "\n\n"))
        var context: UserContext = .none
        /// The machine as it was before this turn ran anything, kept so a tool's claim can
        /// be checked against what actually changed.
        var contextBefore: ResolvedContext?
        var sourceTrace: [String] = []
        var sourceReceipts: [DoraXActionReceipt] = []

        switch scope {
        case .app(let bundleId):
            // A Finder thread with something highlighted is a question about those files.
            // Handing the tools the selection rather than the app is what lets "rename
            // these" mean the six files on screen instead of whatever folder is frontmost.
            context =
                finderSelection.isEmpty
                ? .appFocused(name: appName, bundleID: bundleId)
                : .filesSelected(finderSelection)
            if let selectionBlock = selectionBlock(finderSelection) {
                prompt.set(.selection, selectionBlock)
            }
            prompt.set(
                .identity,
                """
                This conversation is scoped to \(appName) (\(bundleId)). Answer about that app, \
                using the verified context and capabilities below. If a detail is not in the \
                supplied context, say DoraX could not read it — never answer from generic \
                product knowledge and never claim you lack access to an app listed here.
                """)
            // Resolved once, with its gaps recorded: an answer that could not know
            // something now says which slot was empty instead of inventing a value.
            let resolved = ContextResolver.resolve(scope: scope, appName: appName, query: query)
            contextBefore = resolved
            let mayShareResolved = PrivateContextPolicy.mayShare(with: provider)
            if mayShareResolved,
                resolved.slots.contains(where: { ResolvedContext.privateSlotNames.contains($0.name) })
            {
                PrivateContextPolicy.markCarried()
            }
            let block = (mayShareResolved ? resolved : resolved.withoutPrivateSlots()).promptBlock()
            prompt.set(.resolvedContext, block)
            log.notice("context \(resolved.summary, privacy: .public)")
            // Say what was read, not just that something was. "what's playing" was
            // answered from Spotify's window title (`Hosanna`), and the Progress panel
            // showed "Understood: answer a question" and nothing about the evidence —
            // so a correct answer looked like a guess, and a guess would have looked
            // the same. Name the slot and its reader.
            if let window = resolved.value("window"), !window.isEmpty {
                onStatus?(
                    "Read \(appName)'s window — \(String(window.prefix(70))) (AX)")
            } else if !resolved.gaps.isEmpty {
                onStatus?(
                    "No window readable from \(appName) — "
                        + "\(resolved.gaps.map(\.name).joined(separator: ", ")) unavailable")
            }
            // What the app is doing right now — its project, branch, changes, running
            // agents — and what its vendor documents about it. Both were the dock's alone,
            // so the window could describe an app's tool inventory and nothing about the
            // work in progress inside it.
            log.notice("stage: workspace + reference")
            let workspace = taskPlan.allows(.workspace)
                ? await withTimeout(seconds: 6, fallback: "", label: "workspace") {
                    await ScopedGroundingBlocks.workspace(
                        bundleId: bundleId, appName: appName,
                        forceRefresh: sourceDecision.requiresFreshRead)
                } : ""
            prompt.set(.workspace, workspace)
            let reference = taskPlan.allows(.officialReference)
                ? await withTimeout(seconds: 8, fallback: "", label: "reference") {
                    await ScopedGroundingBlocks.reference(
                        bundleId: bundleId, appName: appName, query: query)
                } : ""
            prompt.set(.reference, reference)
            // The page a browser scope is actually on. Without it a browser thread had the
            // app's capability list and no idea what was open in it, so it offered to reload
            // a page it could not name.
            if taskPlan.allows(.browserPage) {
                onStatus?("Reading the current \(appName) page…")
                sourceTrace.append("Resolved live page source: \(appName)")
            }
            let page = taskPlan.allows(.browserPage)
                ? ScopedGroundingBlocks.browserPage(bundleId: bundleId, query: query) : ""
            if !page.isEmpty {
                prompt.set(.browserPage, UntrustedContent.fenced(page, from: "the current web page"))
                let source = bundleId == "com.apple.Safari" && SafariBrowserBridge.shared.isFresh
                    ? "Context Dock Safari Extension" : "live browser reader"
                if let evidence = BrowserPageReadEvidence.parse(
                    promptBlock: page, browserName: appName, source: source)
                {
                    sourceTrace += evidence.traceLines
                    sourceReceipts.append(evidence.receipt)
                    onStatus?(evidence.traceLines.last ?? "Extracted current page context")
                }
            }
            if let history = browserHistoryFacts(bundleID: bundleId, appName: appName) {
                prompt.append(
                    .browserPage, UntrustedContent.fenced(history, from: "browser history"))
            }
            if let menuFacts = observedMenuFacts(
                bundleID: bundleId, appName: appName, query: query)
            {
                // Menu structure is not private: it must survive when `.liveAppData`
                // (Calendar, Contacts, ...) is withheld from a cloud model.
                prompt.append(.workspace, menuFacts)
            }
            if bundleId == "com.apple.Safari" {
                let safariRouting = safariEscalationGuidance(for: query)
                sourceTrace.append(safariRouting.engine.routeLabel)
                prompt.append(.identity, safariRouting.promptNote)
            }
            // The same block the dock builds for its scoped chat — adapter actions, menu
            // commands, MCP, API, Shortcuts, skills, CLI, and the tool-choice order.
            let capabilities = ScopedAppPromptBuilder.appIdentityBlock(
                bundleId: bundleId, appName: appName, query: query)
            prompt.append(.identity, capabilities)
            // The app's enabled skills, in full. The identity block only counts them, and
            // a Calendar chat that is told "2 skills active" without their instructions
            // behaves differently from the dock's, which reads them.
            // A chosen skill replaces the full set: the user said which workflow applies,
            // and stacking the others behind it would dilute the instruction they picked.
            let skills = skillOverride ?? {
                let perApp = SkillStore.shared.perAppSkillsPromptBlock(for: bundleId)
                return perApp.isEmpty ? SkillStore.shared.instructionsBlock(for: bundleId) : perApp
            }()
            prompt.set(.skills, skills)
            // The app's live MCP tools. For asksOnly turns, use toolListBlock instead of
            // toolPromptBlock: toolPromptBlock teaches the prose {"mcp_call":…} format which
            // the model uses INSTEAD of the native run_mcp_tool function — they conflict (#357).
            // toolListBlock lists the same tools but says "call run_mcp_tool natively", so a
            // read-only question like "how many tabs?" calls the MCP tool and gets a real answer.
            log.notice("stage: mcp block")
            let isReadOnlyTurn = TurnEffect.decide(query) == .read
            let mcpBlock = await withTimeout(seconds: 6, fallback: "") {
                if isReadOnlyTurn {
                    return await MCPRuntime.shared.toolListBlock(forBundleId: bundleId)
                }
                return await MCPRuntime.shared.toolPromptBlock(forBundleId: bundleId)
            }
            prompt.set(.mcp, mcpBlock)
            if isReadOnlyTurn {
                prompt.append(
                    .mcp,
                    "Do NOT write {\"menu_call\":...} JSON."
                        + (mcpBlock.isEmpty ? " No MCP tools are linked for this app." : ""))
            }

        case .folder(let path):
            let url = URL(fileURLWithPath: path)
            // The folder arrives as a selection, which is what the file capabilities
            // already resolve "here" from — so every finder.* tool defaults to this
            // directory instead of the user's Desktop, with no per-capability wiring and
            // no new argument for the model to remember to pass.
            //
            // Highlighted files inside it are narrower and win: "are these duplicates?"
            // with six files selected is a question about those six, and answering it
            // about the whole folder answers something nobody asked.
            context = .filesSelected(finderSelection.isEmpty ? [url] : finderSelection)
            prompt.set(
                .identity,
                """
                This conversation is scoped to the folder \(url.lastPathComponent) \
                (\(path)). Answer about the files in it, using the listing and the file \
                tools below. If something is not in the listing, use a tool to look rather \
                than guessing — and if a tool cannot read it, say so.
                """)
            prompt.set(.folder, FolderScopeDigest.promptBlock(for: url))
            // File work goes through the file tools, never the shell.
            //
            // Asked to tidy a folder, the model wrote `mkdir a b c` and then two `mv`s
            // chained with &&. Writes are not on the unattended allowlist and && is
            // rejected outright, so nothing was created — and the mv commands then ran
            // against destinations that did not exist, reporting "is not a directory"
            // while the answer said the folders had been made. finder.organize does that
            // whole request in one call, inside this folder, with the file list on the
            // approval card and a read-back afterwards.
            prompt.append(
                .identity,
                """
                FILE WORK IN THIS FOLDER
                Use the finder.* capabilities for anything that creates, moves, renames, \
                copies or deletes files — finder.organize for tidying by kind or month, \
                finder.newFolder, finder.moveFiles, finder.renameFiles, finder.trash. They \
                are confined to this folder, ask the user before changing anything, and are \
                checked afterwards.

                Do NOT use run_command for file changes. mkdir, mv, cp and rm are refused \
                by the command gate and chained commands (&&) are rejected, so a shell \
                attempt does nothing and reports failure you must not mistake for success. \
                If a step fails, say so and stop rather than continuing as though it worked.
                """)
            if let selectionBlock = selectionBlock(finderSelection) {
                prompt.set(.selection, selectionBlock)
            }
            // Finder's identity block, because the file tools are registered against
            // Finder's bundle id: a folder thread is the same toolset aimed at one place.
            let fileTools = ScopedAppPromptBuilder.appIdentityBlock(
                bundleId: ChatAppDirectory.finderBundleID, appName: "Finder", query: query)
            prompt.append(.identity, fileTools)

        case .cli(let command):
            let resolved = ContextResolver.resolve(scope: scope, appName: command)
            let resolvedBlock = resolved.promptBlock()
            prompt.set(.resolvedContext, resolvedBlock)
            log.notice("context \(resolved.summary, privacy: .public)")
            let tool = ScopedAppPromptBuilder.appIdentityBlock(
                bundleId: "cli://\(command)", appName: command, query: query)
            prompt.set(.cli, tool)

        case .general, .thread:
            // Unscoped chat is not ungrounded chat: it still answers about the user's
            // machine, so it gets the same capability catalogue the dock's General Chat
            // builds. Without it the model was handed a CLI protocol by the provider's
            // package matcher and nothing that could run it.
            prompt.set(
                .identity,
                """
                You are DoraX's assistant on the user's Mac. Use the capabilities listed \
                below to answer from real data rather than from memory. Never print a tool \
                call as text — call it, then answer in plain language.
                """)
            // Scope integrity: General Chat never injects a frontmost app's identity
            // or skills. effectiveBundleId is "" here (U2a), so this block is intentionally
            // absent — the model receives only the General Assistant identity above and the
            // registered System Capabilities from the hub.
            // General Chat is frontmost while the user asks, so its UserContext cannot name
            // the browser that was underneath it. A live page question still has a direct
            // reader: try supported running browsers and provide the first current page that
            // can be read. Without this, "what page is open?" was correctly classified as
            // live state but received no live evidence and answered from nothing.
            if sourceDecision.primary == .liveState,
                ["page", "tab", "website", "site", "url"].contains(where: {
                    query.lowercased().contains($0)
                })
            {
                var foundCurrentPage = false
                let runningBrowserIDs = NSWorkspace.shared.runningApplications
                    .compactMap(\.bundleIdentifier)
                    .filter(ScopedAppPromptBuilder.isBrowserBundle)
                for bundleID in runningBrowserIDs {
                    if let page = browserPageFacts(bundleID: bundleID, query: query) {
                        prompt.set(
                            .browserPage,
                            UntrustedContent.fenced(page, from: "the current web page"))
                        let browserName = NSRunningApplication
                            .runningApplications(withBundleIdentifier: bundleID).first?
                            .localizedName ?? "Browser"
                        sourceTrace.append("Resolved live page source: \(browserName)")
                        if let evidence = BrowserPageReadEvidence.parse(
                            promptBlock: page, browserName: browserName,
                            source: "live browser reader")
                        {
                            sourceTrace += evidence.traceLines
                            sourceReceipts.append(evidence.receipt)
                            onStatus?(evidence.traceLines.last ?? "Extracted current page context")
                        }
                        foundCurrentPage = true
                        break
                    }
                }
                // Browser history and tab indexes are useful fallback sources for history
                // questions, but they cannot identify the active page. Stop before the
                // provider can blend those rows into a plausible-looking current answer.
                if !foundCurrentPage,
                    BrowserPageUnderstandingIntent.matches(query)
                {
                    let trace = [
                        "Resolved target app: running browser",
                        "Checked live browser page readers",
                        "No current-page snapshot was available",
                    ]
                    let receipt = DoraXActionReceipt(
                        command: "read_current_browser_page",
                        output: "No current-page snapshot was available",
                        success: false,
                        isVerification: true)
                    return Answer(
                        text: "I couldn't identify the current browser page from live data. "
                            + "I did not use browser history or remembered tabs as a substitute. "
                            + "For Safari, open the page and activate the Context Dock extension, then try again.",
                        toolChips: [], evidenceReceipts: [receipt], trace: trace)
                }
            }

            // General Chat file & folder grounding (#384):
            // When asking about files or standard folders, ground to live filesystem facts
            // even if the provider does not support native tools.
            if FinderContextGrounder.wantsFileGrounding(query),
                PrivateContextPolicy.mayShare(with: provider)
            {
                let outcome = FinderContextGrounder.resolveFinderContext(query: query)
                let block = FinderContextGrounder.promptBlock(for: outcome)
                if !block.isEmpty {
                    PrivateContextPolicy.markCarried()
                    prompt.set(.resolvedContext, block)
                    sourceTrace.append("Grounded live filesystem context: \(outcome.targetPath)")
                    if !outcome.matchingFiles.isEmpty {
                        onStatus?("Found \(outcome.matchingFiles.count) matching file(s) in \(outcome.targetPath)")
                    }
                }
            }
        }

        // A combined chat is scoped to several apps; each one is grounded the same way.
        for name in extraAppNames {
            let bundleId =
                NSWorkspace.shared.runningApplications
                .first { $0.localizedName == name }?.bundleIdentifier
                ?? InstalledApplicationsCatalog.cachedInstalledApps()
                .first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.bundleId
            guard let bundleId else { continue }
            let block = ScopedAppPromptBuilder.appIdentityBlock(
                bundleId: bundleId, appName: name, query: query, compact: true)
            prompt.append(.identity, block)
            prompt.append(.resolvedContext, liveWindowFacts(bundleID: bundleId))
            // What the vendor documents about it. An app's own thread has had this since it
            // was written; an app enabled at the access gate got a shortened inventory and
            // nothing else — so "what can Pearcleaner do about caches" was answered from a
            // list of menu items, which does not mention caches, and the honest conclusion
            // was that the feature could not be confirmed. The docs are where that answer
            // lives, and they were never fetched.
            let attachedReference = await withTimeout(
                seconds: 8, fallback: "", label: "attached reference"
            ) {
                await ScopedGroundingBlocks.reference(
                    bundleId: bundleId, appName: name, query: query)
            }
            prompt.append(.reference, attachedReference)
        }

        // Real Calendar / Reminders / Notes / Contacts data when the question is about
        // them — the dock's "Live app data" read. Without it the model has the app's
        // capability list and none of its contents, which is why the window could only
        // explain how to look rather than answer.
        log.notice("stage: live apple data")
        let scopedMailBundleId: String? = { if case .app(let id) = scope { return id }; return nil }()
        let appleOnlyData = await withTimeout(seconds: 8, fallback: "") {
            await AppleLiveDataContext.appleAppsAndWeatherContext(
                for: query, scopeBundleId: scopedMailBundleId)
        }
        var liveAppleData = appleOnlyData
        // A provider with no tools cannot ask for the dictionary read that holds a value the
        // live facts lack (volume, repeat), and answered from the window title instead.
        if !provider.supportsNativeTools, let routingBundleId, !routingBundleId.isEmpty {
            let dictionaryRead = await AppDictionaryCapabilities.liveRead(
                bundleID: routingBundleId, appName: appName, query: query)
            if !dictionaryRead.isEmpty {
                liveAppleData += (liveAppleData.isEmpty ? "" : "\n\n") + dictionaryRead
                // The app's own state (volume, repeat), not the user's Calendar/Contacts.
                prompt.append(.workspace, dictionaryRead)
            }
        }
        prompt.append(.liveAppData, appleOnlyData)

        // Registered capabilities, MCP tools and skills — the same block General Chat uses.
        // A CLI thread is one executable. The cross-app catalogue is noise there — and
        // building it means walking every linked MCP server, which is where these turns
        // were dying: a scope that needs none of it was paying for all of it.
        let needsCrossAppCatalogue: Bool = {
            if case .cli = scope { return false }
            return true
        }()

        // The catalogue is built for the conversation that asked for it. Passing `.general`
        // from every thread handed a Code chat the cross-app inventory — Mail, Messages,
        // Photos — which is the whole catalogue this surface exists to narrow.
        let hubScope: AIConversationScope = {
            if case .app(let bundleId) = scope {
                return .contextDock(bundleID: bundleId, appName: appName)
            }
            if scope.folderURL != nil {
                return .contextDock(bundleID: ChatAppDirectory.finderBundleID, appName: "Finder")
            }
            return .general
        }()
        log.notice("stage: capability hub (\(needsCrossAppCatalogue ? "yes" : "skipped", privacy: .public))")
        let hubBlock = !needsCrossAppCatalogue ? "" : await withTimeout(seconds: 8, fallback: "") {
            await GeneralChatCapabilityHub.shared.capabilityPromptBlock(
                compact: provider == .onDevice,
                query: query,
                scope: hubScope,
                characterBudget: AIContextBudget.characterBudget(for: provider))
        }
        prompt.set(.capabilities, hubBlock)
        // What the user attached to this message, named. The provider router folds the
        // extracted text in at the very end of the prompt, unlabelled as the thing being
        // asked about — so "summarise this file" with a PDF attached was resolved against
        // the app behind the chat (Finder's empty selection) and answered "I can't tell
        // which file you mean". The dock's scoped turn has always had this section.
        prompt.set(.attachments, Self.attachmentsPromptBlock(attachments))

        // What DoraX has durably learned — saved notes, prior findings, the user's own
        // written knowledge for this app. Withheld when the question is about live state,
        // because remembered facts are exactly what must not stand in for a fresh reading.
        // Who is asking goes in whether or not the question sounds personal, and whether or
        // not this turn may lean on remembered facts: identity is not evidence about the
        // world, so the rule that withholds memory from live-state questions does not
        // apply to it. It has its own slot because `.memory` is set wholesale below.
        prompt.set(.userProfile, MarkdownMemoryStore.shared.profileBlock())

        var memoryChips: [String] = []
        if sourceDecision.allowsMemoryEvidence {
            let (threeTierBlock, sourceChips) = AppPetMemoryController.shared.promptContextBlock(
                query: query, scope: scope)
            if !threeTierBlock.isEmpty {
                prompt.set(.memory, threeTierBlock)
                memoryChips = sourceChips
            } else {
                let memoryBundleID = Self.memoryBundleID(for: scope)
                let memory = MarkdownMemoryStore.shared.contextBlock(
                    query: query, appBundleID: memoryBundleID)
                prompt.set(.memory, memory)
                memoryChips = MarkdownMemoryStore.shared.relevantSourceChips(
                    query: query, appBundleID: memoryBundleID)
            }
        }

        // Resolve active App Pet and /mods preset (#341).
        let activePetID: AppPetID? = {
            if let id = scope.petID { return id }
            if let routingBundleId, !routingBundleId.isEmpty { return AppPetID(dockBundleID: routingBundleId) }
            if scope.folderURL != nil { return .app(bundleID: ChatAppDirectory.finderBundleID) }
            return nil
        }()

        var activeTurnMode: AppPetModeManifest? = nil
        var activeTurnManifest: AppPetManifest? = nil
        if let petID = activePetID {
            let manifest = AppPetManifestRegistry.shared.manifest(for: petID)
            activeTurnManifest = manifest
            if let customPrompt = manifest.customPrompt, !customPrompt.isEmpty {
                prompt.append(.identity, "\n" + customPrompt)
            }
            let activeModeID = GeneralChatSessionStore.activeMode(for: petID, scope: scope) ?? manifest.defaultMode
            let mode = manifest.mode(named: activeModeID ?? "") ?? manifest.defaultOrFirstMode()
            if let mode {
                activeTurnMode = mode
                var modeLines = [
                    "Active App Pet Mode [\(mode.name)]: \(mode.systemPromptOverlay)",
                    mode.planDetail.promptInstruction,
                ]
                if let style = mode.responseStyle, !style.isEmpty {
                    modeLines.append("Response style: \(style)")
                }
                modeLines.append(mode.verificationEmphasis.promptInstruction)
                if mode.effectiveFilter.readOnlyOnly {
                    modeLines.append("Capability filter: This mode is strictly read-only. Do not run or propose modifying commands, file writes, sends, or deletes.")
                }
                prompt.set(.petMode, modeLines.joined(separator: "\n"))
            }
        }

        let preservedSources: Set<ScopedPromptSection> = {
            switch sourceDecision.primary {
            case .liveState:
                return [.liveAppData, .browserPage, .workspace, .resolvedContext]
            case .officialReference: return [.reference]
            case .durableMemory: return [.memory]
            case .conversation, .action: return []
            }
        }()
        let systemPrompt = prompt.assemble(for: provider, preserving: preservedSources)
        TurnRecorder.current?.notePromptSections(
            prompt.characterCounts(for: provider, preserving: preservedSources))
        log.notice("stage: prompt ready (\(systemPrompt.count, privacy: .public) chars)")

        // Apple Intelligence has no function-calling API, and Claude Code is deliberately
        // run with none of DoraX's tools (it answers; the app acts) — both used to get
        // exactly one turn here, no capability catalogue and no way to ask for a second
        // read, so a question needing one hop of evidence failed outright. General Chat
        // solved this for the same providers with a prose "ask, run, re-ask" loop; this
        // gives a scoped chat the same one rather than inventing a second protocol.
        guard provider.supportsNativeTools else {
            var answer = try await runToolLessScopedTurn(
                query: query,
                systemPrompt: systemPrompt,
                provider: provider,
                apiKey: apiKey,
                history: history,
                attachments: attachments,
                context: context,
                routingBundleId: routingBundleId,
                appName: appName,
                taskPlan: taskPlan,
                liveAppleData: liveAppleData,
                onStatus: onStatus)
            if let mode = activeTurnMode, let manifest = activeTurnManifest {
                answer.activeMode = mode.name
                answer.modeProvenance = "\(manifest.appName): \(mode.name)"
            }
            return answer
        }

        // Which apps this turn may reach, by name and by bundle id, so a tool asked about
        // "Pearcleaner" can turn that word into something it is allowed to look at.
        var grantedApps: [String: String] = [:]
        if case .app(let bundleId) = scope {
            grantedApps[appName.lowercased()] = bundleId
            grantedApps[bundleId.lowercased()] = bundleId
        } else if !effectiveBundleId.isEmpty {
            grantedApps[effectiveAppName.lowercased()] = effectiveBundleId
            grantedApps[effectiveBundleId.lowercased()] = effectiveBundleId
        }
        for name in extraAppNames {
            let bundleId =
                NSWorkspace.shared.runningApplications
                .first { $0.localizedName == name }?.bundleIdentifier
                ?? InstalledApplicationsCatalog.cachedInstalledApps()
                .first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.bundleId
            guard let bundleId else { continue }
            grantedApps[name.lowercased()] = bundleId
            grantedApps[bundleId.lowercased()] = bundleId
        }

        // Selected images are shown, not just named. "Explain these files" on two JPGs is a
        // question about what they depict, and neither OCR nor a file listing can answer it
        // — the provider has to actually see them. Non-image selections are left alone;
        // they are read on demand by the file tools.
        let visionAttachments = attachments + selectedImages(in: finderSelection)
        log.notice("stage: provider turn")
        // The execution stage is shared with the dock: same executor, same round budget,
        // same checks on what the answer claims. Only the prompt above is this surface's own.
        let outcome = try await ScopedTurnRunner.run(
            query: query,
            systemPrompt: systemPrompt,
            scope: .init(
                chatScope: scope,
                bundleId: routingBundleId ?? "",
                appName: appName,
                cliTool: {
                    if case .cli(let command) = scope { return command }
                    return nil
                }(),
                approvalOrigin: .window,
                userContext: context,
                taskPlan: taskPlan),
            provider: provider,
            apiKey: apiKey,
            history: history,
            grantedApps: grantedApps,
            imageAttachments: visionAttachments,
            onStream: onStream,
            onStatus: onStatus)
        var text = outcome.text
        var executed = outcome.executed
        log.notice("stage: answer received (\(text.count, privacy: .public) chars, \(executed.count, privacy: .public) commands)")

        // Verification for the tool loop. Anything that was not clearly read-only gets the
        // scope read back and compared: a tool that reports success while nothing on the
        // machine moved is the failure mode worth catching, and it cannot be caught by
        // reading the model's own summary of itself.
        if let contextBefore,
            case .app = scope,
            executed.contains(where: { !MCPToolSafety.isClearlyReadOnly(name: $0.command) })
        {
            try? await Task.sleep(nanoseconds: 400_000_000)
            let after = ContextResolver.resolve(scope: scope, appName: appName)
            let changes = after.changes(since: contextBefore)
            ChatConsoleLog.shared.append(
                .note,
                title: "verified \(appName) state",
                output: changes.isEmpty
                    ? "No observable change." : changes.joined(separator: "\n"),
                success: !changes.isEmpty,
                scope: scope)
            if changes.isEmpty {
                text +=
                    "\n\n_Nothing observable changed in \(appName) — if you expected it to, "
                    + "the action may not have taken effect._"
            }
        }

        // A capability call written as prose. The built-in tools section of the prompt
        // teaches exactly this protocol, so a model following the instruction is not
        // misbehaving — and until now the surface stripped it and answered nothing, which
        // is why "sleep now" ended in a confirmation that led nowhere.
        // Either envelope: the documented `{"capability_call": …}` or the id-as-key form a
        // model writes once it has been handed an id. Both name a capability; recovering
        // only the first left the second stripped and the request dropped.
        let prose: (kind: String, id: String, arguments: [String: Any])? = {
            if let call = ChatAnswerSanitizer.knownCall(in: text) {
                let id =
                    (call.arguments["tool"] as? String)
                    ?? (call.arguments["capability"] as? String)
                    ?? (call.arguments["capability_id"] as? String)
                    ?? ""
                return (call.kind, id, (call.arguments["arguments"] as? [String: Any]) ?? [:])
            }
            if let call = ChatAnswerSanitizer.capabilityIDCall(in: text) {
                return ("capability_id_key", call.id, call.arguments)
            }
            return nil
        }()
        if let call = prose {
            log.notice("recovering prose \(call.kind, privacy: .public)")
            // The same function the Dock and the Corner call: one executor, one approval, one
            // set of named reasons.
            var input: [String: String] = [:]
            for (key, value) in call.arguments { input[key] = String(describing: value) }
            let authorisation: AIConversationScope
            if case .app(let bundleID) = scope {
                authorisation = .contextDock(bundleID: bundleID, appName: appName)
            } else {
                authorisation = .general
            }
            if Self.queryBlocksWrites(query),
               AgentToolRegistry.capabilityEffect(id: call.id).changesSomething
            {
                text = Self.activeReadOnlyRefusalMessage()
            } else {
                let recovered = await ChatCapabilityCallRecovery.run(
                    capabilityID: call.id, arguments: input, query: query, context: context,
                    scope: authorisation, chatScope: scope)
                if !call.id.isEmpty {
                    ChatConsoleLog.shared.append(
                        .tool, title: call.id,
                        output: recovered.output.isEmpty ? "(no output)" : recovered.output,
                        success: recovered.succeeded, scope: scope)
                    executed.append(
                        AIProviderService.ExecutedCommand(
                            command: "run_capability(\(call.id))",
                            output: recovered.output,
                            success: recovered.succeeded))
                }
                text = recovered.text
            }
        }

        // The model sometimes writes its tool call out as text instead of calling it. The
        // dock recovers by running it; the window used to render the JSON. One recovery
        // round only — a model that keeps narrating tool calls is not going to stop.
        if let call = ChatAnswerSanitizer.terminalCall(in: text) {
            if Self.queryBlocksWrites(query),
               AgentToolRegistry.shared.effect(
                of: "run_command", arguments: ["command": call.command]
               ).changesSomething
            {
                text = Self.activeReadOnlyRefusalMessage()
            } else {
                log.notice("stage: recovering prose terminal_call")
                let result = await TerminalCommandExecutor.shared.run(
                    call.command, purpose: call.purpose, modelRequiresApproval: false)
                if result.success {
                    let followUp = try await AIProviderService.shared.sendMessage(
                        "Command output:\n\n\(result.output.prefix(6_000))\n\nAnswer the original "
                            + "question from this output: \(query)",
                        context: context,
                        provider: provider,
                        apiKey: apiKey,
                        conversationHistory: history,
                        surfaceScoped: true
                    )
                    text = followUp
                    executed.append(
                        AIProviderService.ExecutedCommand(
                            command: call.command, output: result.output, success: true))
                }
            }
        }
        // The model sometimes invents a protocol for something we do support — sleep is a
        // registered global command, but it asked for it as {"system_call":…}. Look the
        // intent up in the capability registry and say what exists, rather than dropping a
        // request the user watched it make.
        if let invented = ChatAnswerSanitizer.inventedCall(in: text) {
            log.notice("invented call: \(invented.name, privacy: .public)")
            let words = invented.body.lowercased()
                .split { !$0.isLetter }.map(String.init).filter { $0.count > 2 }
            let match = CapabilityRegistry.shared.all.first { capability in
                let haystack = (capability.id + " " + capability.title).lowercased()
                return words.contains { haystack.contains($0) }
            }
            let cleaned = ChatAnswerSanitizer.clean(text)
            if let match {
                let prefix: String = cleaned.isEmpty ? "" : cleaned + "\n\n"
                let advice: String =
                    "I tried to call something that doesn't exist. The real capability is "
                    + "`\(match.id)` — say the word and I'll run it (it asks for approval "
                    + "first)."
                text = prefix + advice
            } else if cleaned.isEmpty {
                text =
                    "I tried to call `\(invented.name)`, which isn't something DoraX exposes, "
                    + "and I couldn't find a registered capability for it."
            } else {
                text = cleaned
            }
        }

        text = ChatAnswerSanitizer.clean(text)

        // The model sometimes writes its tool call out as text instead of calling it, and
        // a bare JSON object is a call that never ran. The surface refuses to show one as
        // an answer — correctly — and until now that was the end of the request here, while
        // the dock recovered the same failure by resolving the words deterministically.
        //
        // Routes are the deterministic path in this surface. If one exists for what was
        // asked, run it; the request is carried out rather than reported undeliverable.
        // A question that produced protocol JSON (the model wrote the wrong format) must
        // not be answered by running a menu command — only action requests get that recovery (#357).
        if ChatAnswerSanitizer.isProtocolOnly(text),
            !Self.queryBlocksWrites(query) {
            // "Yes" agrees to a request made a turn ago. Resolved from the word itself it
            // matches no route, and the surface then reports it could not carry out the
            // thing the user had just approved.
            let intent = ChatRouteRecovery.resolutionQuery(
                current: query, previousUserRequests: history.filter { $0.role == .user }.map(\.content))

            // Every scope that has an app to ask, not only a single-app thread. A combined
            // workspace and a General chat with an app attached both own routes; gating this
            // on `case .app` is what reported a resolved Messages call as undeliverable.
            let candidates = ChatRouteRecovery.candidateApps(
                scope: scope,
                attachedAppNames: extraAppNames,
                scopeAppName: appName,
                bundleID: { GeneralChatWindowModel.bundleId(forAppNamed: $0) })
            log.notice(
                "protocol-only answer; resolving via routes across \(candidates.count) app(s)")

            for candidate in candidates {
                let recovered = await ChatRouteResolver.routes(
                    for: intent, bundleId: candidate.bundleID, appName: candidate.name)
                guard let route = recovered.first else { continue }
                let result = await ChatRouteResolver.run(route, query: intent)
                ChatConsoleLog.shared.append(
                    .route, title: route.title,
                    output: result.output.isEmpty ? "(no output)" : result.output,
                    success: result.success, scope: scope)
                text = result.success
                    ? "Done — \(route.title)."
                    : "`\(route.title)` didn't run — \(result.output)"
                executed.append(
                    AIProviderService.ExecutedCommand(
                        command: Self.routeReceiptCommand(for: route),
                        output: result.output,
                        success: result.success))
                // One route carries the request. Trying the next app after a route already
                // ran would perform the same intent twice in two apps.
                break
            }
        }

        // Everything the model ran during this turn, on the record with its real output.
        // The chips say a tool ran; the console says what it produced, which is the part
        // a user can check.
        // Tool calls the loop made without going through our executor — capabilities, MCP,
        // registry tools. Shell commands are already on the record, live, from the executor
        // above, so they are not written twice.
        let alreadyLogged = Set(
            ChatConsoleLog.shared.entries(for: scope).map(\.title))
        for command in executed where !alreadyLogged.contains(command.command) {
            ChatConsoleLog.shared.append(
                .tool,
                title: command.command,
                output: command.output,
                success: command.success,
                scope: scope)
        }

        var chips = memoryChips + outcome.mcpToolsRan + executed.map(\.command)
        if !liveAppleData.isEmpty { chips.insert("Live app data · just now", at: 0) }

        // A drafted message ends in a button, not in prose to copy out by hand. The user
        // asked for something to be written to a person; whether the model chose to say so
        // or to write it out, sending it is one tap away and still goes through approval.
        var sendChoices: [ActionChoice] = []
        // Read through an agreement to the request it answers, so "yes" offers the same
        // button the request itself would have.
        let sendIntent = ChatRouteRecovery.resolutionQuery(
            current: query, previousUserRequests: history.filter { $0.role == .user }.map(\.content))
        if ChatRouteRecovery.wantsMessageComposition(sendIntent),
            !ChatAnswerSanitizer.isProtocolOnly(text)
        {
            let candidates = ChatRouteRecovery.candidateApps(
                scope: scope,
                attachedAppNames: extraAppNames,
                scopeAppName: appName,
                bundleID: { GeneralChatWindowModel.bundleId(forAppNamed: $0) })
            for candidate in candidates {
                let routes = await ChatRouteResolver.routes(
                    for: sendIntent, bundleId: candidate.bundleID, appName: candidate.name)
                sendChoices = routes.prefix(2).map(\.asActionChoice)
                if !sendChoices.isEmpty { break }
            }
            if !sendChoices.isEmpty {
                log.notice("offering \(sendChoices.count) send route(s) for a drafted message")
            }
        }

        // Nothing linked could carry this out, and it is work rather than a question: offer a
        // specialist instead of ending at what cannot be done. Offered, never taken — the
        // buttons are the whole point, and a worker costs minutes where a route costs none.
        let workerTask = AIWorkerTask.bounded(
            goal: sendIntent,
            scope: scope,
            appName: appName,
            workspace: ChatWorkingDirectory.resolve(for: nil))
        let installedWorkers = AIWorkerRegistry.shared.installed
        if AppSettings.shared.labsCodingWorkersEnabled,  // Settings ▸ Labs (B2)
            AIWorkerOffer.shouldOffer(
            // A turn that already ran something is not asking where to start.
            hasLinkedRoute: !sendChoices.isEmpty || !outcome.mcpToolsRan.isEmpty || !executed.isEmpty,
            task: workerTask, workers: installedWorkers),
            let workerTask
        {
            sendChoices = AIWorkerOffer.choices(for: workerTask, workers: installedWorkers)
            text += "\n\n---\n"
                + AIWorkerOffer.explanation(for: workerTask, workers: installedWorkers)
        }

        // The rung below every offer above, and the last one there is: nothing linked ran, no
        // worker fits, and the thing the user asked for is sitting in the app's live menu bar
        // where the cached map could not see it. The card names the exact item, so the user is
        // answering "press this?" rather than "trust me?".
        var computerUseChips: [String] = []
        if !Self.queryBlocksWrites(query),
            ComputerUseFallback.shouldOffer(
                intent: taskPlan.intent, ranAnything: !chips.isEmpty || !executed.isEmpty,
                bundleID: routingBundleId ?? ""),
            let pressed = await ComputerUseFallback.offer(
                query: query, bundleID: routingBundleId ?? "", appName: appName, scope: scope)
        {
            text += ComputerUseFallback.note(for: pressed)
            computerUseChips = [pressed.displayCommand]
            executed.append(
                AIProviderService.ExecutedCommand(
                    command: pressed.displayCommand,
                    output: pressed.output,
                    success: pressed.success))
        }

        let producedRows = ChatResultRowCollector.shared.take(scope: scope)
        var finalAnswer = Answer(
            text: text, toolChips: chips + computerUseChips,
            routeChoices: sendChoices,
            rows: producedRows,
            evidenceReceipts: sourceReceipts + executed.map(DoraXActionReceipt.init),
            subjectiveEvaluation: outcome.subjectiveEvaluation,
            trace: sourceTrace)
        if let mode = activeTurnMode, let manifest = activeTurnManifest {
            finalAnswer.activeMode = mode.name
            finalAnswer.modeProvenance = "\(manifest.appName): \(mode.name)"
        }
        return finalAnswer
    }

    /// Bundle ID whose durable App Pet memory may be loaded for `scope` (#339).
    ///
    /// General Chat (`ConversationKind.general`) never loads an App Pet's memory, even when
    /// `turnScope` borrows an app capability for one turn.
    static func memoryBundleID(
        for scope: GeneralChatScope,
        participants: ParticipantSet = .empty,
        turnScope: TurnScope = .empty
    ) -> String? {
        _ = turnScope
        let kind = GeneralChatSessionStore.conversationKind(
            for: scope, participants: participants)
        return kind.memoryBundleID(scope: scope)
    }
}


/// Whether an executor's output is an outcome rather than a result.
///
/// "Done", "OK", an empty string: these say the thing happened. They are not material to
/// answer a question from, and treating them as such invites the model to go looking for
/// something to say — which it finds in whatever state block sits beside them.
private func actionOutputIsTrivial(_ output: String) -> Bool {
    let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    return trimmed.isEmpty
        || ["done", "ok", "okay", "success", "succeeded", "(no output)"].contains(trimmed)
}
