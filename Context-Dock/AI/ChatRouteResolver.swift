// ChatRouteResolver.swift
// Context-Dock
//
// The ways DoraX can actually carry out a request for an app, found before the model is
// asked anything.
//
// An app can be reached through its CLI, its adapter actions, its menu bar and its MCP
// tools, and the model was left to guess which. It guessed badly and invisibly: a
// Pearcleaner question became a `rem` command, a Reminders question became advice about
// opening the app. Resolving the routes first makes the choice inspectable — one route
// runs, several are offered to the user, and the answer says which one produced it.

import AppKit
import Foundation

struct ChatRoute: Identifiable, Equatable {
    enum Kind: String {
        case cli
        case adapterAction
        case menuCommand
        case mcpTool
        /// An adapter skill: the user's own written workflow for this app. Not a command —
        /// it steers the model rather than running anything — but it is a real, chooseable
        /// way to carry out a request, and it belongs in the same list as the rest.
        case skill
        case model
        /// DoraX drives the app's interface — AX press first, pixel click last.
        ///
        /// A route like the rest, not the thing that happens when everything else failed.
        /// It was reachable only through `ComputerUseFallback`, gated on nothing else having
        /// run, which is backwards: for App Store's "Update All" there is no headless path
        /// and the button is right there, so driving the screen is the honest answer rather
        /// than a consolation after a failure.
        ///
        /// Ranked last and labelled plainly, because it is the most expensive surface and
        /// the least verifiable.
        case computerUse

        /// What picking this actually does, in the user's terms. "No window opens" is the
        /// distinction people care about far more than which subsystem is involved.
        var routeLabel: String {
            switch self {
            case .cli: return "Command line · no window opens"
            case .adapterAction: return "App action"
            case .menuCommand: return "App menu · opens the app"
            case .mcpTool: return "App data · no window opens"
            case .skill: return "Your saved workflow for this app"
            case .model: return "Answer without running anything"
            case .computerUse: return "DoraX drives the screen"
            }
        }

        /// Fixed preference order: the app's own API, then structured tools, then
        /// inspectable commands, then the screen, then the model. Deterministic before
        /// probabilistic, without asking the model which it prefers.
        var rank: Int {
            switch self {
            case .adapterAction: return 1
            case .mcpTool: return 2
            case .cli: return 3
            case .menuCommand: return 4
            case .skill: return 5
            case .computerUse: return 6
            case .model: return 7
            }
        }

        /// True when running it takes the screen. The user is choosing between "answer me"
        /// and "drive my Mac"; that is the cost that matters to them.
        var takesTheScreen: Bool { surface == .takesScreen || surface == .opensApp }

        /// What this route costs, in the vocabulary the index and the decision layer share.
        ///
        /// `takesTheScreen` came first and asked a narrower question — it meant "the app
        /// comes forward". Keeping both as separate truths is how two gates end up
        /// disagreeing, so it is a projection of this now rather than a second source.
        var surface: CapabilityRecord.Surface {
            switch self {
            case .adapterAction, .mcpTool, .cli: return .headless
            case .menuCommand: return .opensApp
            case .computerUse: return .takesScreen
            case .skill, .model: return .advisory
            }
        }

        /// The execution mechanism this route uses, in the vocabulary the authority layer
        /// speaks. `nil` for the two kinds that run nothing.
        ///
        /// Context Dock Chat resolved its own routes and ran them without ever asking
        /// AppAccessPolicy, so an app the user had granted nothing beyond "I know it is
        /// installed" could still have its MCP tools called from a chat scoped to it. The
        /// gate exists and was simply not on this path; naming the mechanism is what lets
        /// this path ask the same question General AI asks.
        var executionRoute: DoraXActionCandidate.ExecutionRoute? {
            switch self {
            case .cli: return .cli
            case .adapterAction: return .adapter
            case .menuCommand: return .verifiedMenu
            case .mcpTool: return .mcp
            // Computer Use has its own consent path and its own tool; it must not be handed
            // to the generic executor, which knows nothing about per-app operate permission.
            case .computerUse, .skill, .model: return nil
            }
        }

        var symbol: String {
            switch self {
            case .cli: return "terminal"
            case .adapterAction: return "bolt.fill"
            case .menuCommand: return "filemenu.and.selection"
            case .mcpTool: return "server.rack"
            case .skill: return "brain.head.profile"
            case .model: return "text.bubble"
            case .computerUse: return "cursorarrow.rays"
            }
        }
    }

    let id: String
    let kind: Kind
    let title: String
    /// Command, action id, or menu path — what will be run, verbatim.
    let payload: String
    let appName: String
    let bundleId: String
    /// True when running it cannot change anything. Read-only routes are taken without
    /// asking; the point of asking is to give the user the call on consequence, and there
    /// is no consequence to weigh here.
    let isReadOnly: Bool

    static func == (lhs: ChatRoute, rhs: ChatRoute) -> Bool { lhs.id == rhs.id }

    /// This route as something the shared executor can run, or nil when it must not be
    /// handed over.
    ///
    /// Gate A wants one canonical executor per capability. Context Dock Chat ran its own,
    /// which cost it an audit line, a task-run receipt and a verified click, and let it
    /// report outcomes it had not checked. `nil` is returned for the three kinds that must
    /// stay where they are, each for a stated reason.
    func asCandidate() -> DoraXActionCandidate? {
        // .skill steers the model and .model answers from nothing: neither executes, so
        // neither has anything for an executor to do.
        //
        // .cli is the deliberate exception. ChatRouteResolver diverts commands that need a
        // TTY into the thread's own terminal, and the shared executor has no such branch —
        // sending one through terminal.runCommand is the recorded bug where a working
        // terminal-browser became a two-and-a-half minute timeout.
        guard kind != .skill, kind != .model, kind != .cli,
            let executionRoute = kind.executionRoute
        else { return nil }

        let resolvedCapID: String? = (kind == .adapterAction && CapabilityRegistry.shared.capability(id: payload) != nil) ? payload : nil

        var candidate = DoraXActionCandidate(
            id: id,
            title: title,
            appName: appName,
            bundleID: bundleId,
            source: kind == .mcpTool ? .mcp : (kind == .menuCommand ? .cachedMenu : .appAdapter),
            route: executionRoute,
            capabilityID: resolvedCapID,
            requiredInputs: [],
            // A route that changes something is not low risk because a chat asked for it.
            // Risk is what the approval card reads from and what the hard .critical block
            // checks, so a write filed as low is a write nobody is warned about.
            riskLevel: isReadOnly ? .low : .medium,
            confidence: 1.0,
            // Per route and per app, never app-wide: a yes to one menu command is not a
            // yes to every menu command the app has.
            permissionKey: "contextDock.execute.\(bundleId).\(kind.rawValue).\(payload)",
            debugReason: "Context Dock Chat route: \(kind.rawValue)")
        // A listing must never be executed as a change.
        candidate.operation = isReadOnly ? .read : .execute

        switch kind {
        case .computerUse:
            // Unreachable: `executionRoute` is nil for this kind, so a Computer Use route
            // never becomes a candidate in the first place. Stated rather than defaulted,
            // because a `default:` here would silently hand a future kind to the generic
            // executor, which knows nothing about per-app operate consent.
            return nil
        case .adapterAction:
            if resolvedCapID == nil {
                candidate.adapterActionID = payload
            }
        case .menuCommand:
            candidate.menuPath = payload.split(separator: "\u{1}").map(String.init)
            candidate.caveat =
                "Plan: launch or activate \(appName), live-check this exact menu item, "
                + "click it, then read back the app and Now Playing state to verify it worked."
        case .mcpTool:
            let parts = payload.split(separator: "\u{1}").map(String.init)
            // Half a payload would reach the runtime as a tool call with an empty name and
            // come back reported as that tool being broken.
            guard parts.count == 2 else { return nil }
            candidate.inputValues["mcpServer"] = parts[0]
            candidate.inputValues["mcpTool"] = parts[1]
        case .cli, .skill, .model:
            return nil
        }
        return candidate
    }

    var asActionChoice: ActionChoice {
        ActionChoice(id: id, title: title, routeLabel: kind.routeLabel, appName: appName)
    }

    /// The menu path this route clicks, split the way `asCandidate` splits it. Empty for
    /// any other kind; a menu route with no separators is its own single-element path.
    var menuCommandPath: [String] {
        guard kind == .menuCommand else { return [] }
        let path = payload.split(separator: "\u{1}").map(String.init)
        return path.isEmpty ? [title] : path
    }

    /// True when this menu command destroys local state (Close, Quit, Delete…) or reaches
    /// another person (Send, Reply, Forward, Share) — the exact set `AppMenuConsentStore`
    /// already gates unattended runs by, read through the one classifier verified menus and
    /// Computer Use share. A benign, reversible click (New Tab, Zoom, a View toggle) is false.
    @MainActor
    var isDestructiveMenuCommand: Bool {
        guard kind == .menuCommand else { return false }
        return ActionReadiness.destroysSomething(path: menuCommandPath)
    }
}

@MainActor
enum ChatRouteResolver {

    /// Verbs that mean "do something", as opposed to "tell me something". Only these make
    /// a route worth confirming — a read is run and reported.
    private nonisolated static let mutatingVerbs = [
        "delete", "remove", "uninstall", "clean", "clear", "quit", "close", "kill",
        "create", "add", "install", "update", "move", "rename", "empty", "reset", "run",
    ]

    /// Routes for a CLI scope: the tool's own subcommands that match the request. A CLI
    /// thread has exactly one executable, so the choice is which invocation to run — the
    /// same decision, one level down.
    static func cliRoutes(for query: String, command: String) -> [ChatRoute] {
        guard let package = TerminalPackageManager.shared.packages.first(where: {
            $0.command.caseInsensitiveCompare(command) == .orderedSame
        }) else { return [] }
        let terms = wordTerms(query)
        guard !terms.isEmpty else { return [] }

        let matching = package.subcommands.filter { subcommand in
            let words = DataLane.wordSet(in: subcommand)
            return !words.isDisjoint(with: terms)
                || terms.contains { subcommand.lowercased().hasPrefix($0) }
        }
        let mutatingSet = Set(mutatingVerbs)
        return matching.prefix(4).map { subcommand in
            let invocation = "\(package.command) \(subcommand)"
            return ChatRoute(
                id: "cli:\(invocation)",
                kind: .cli,
                title: invocation,
                payload: invocation,
                appName: package.command,
                bundleId: "cli://\(package.command)",
                isReadOnly: DataLane.wordSet(in: invocation).isDisjoint(with: mutatingSet))
        }
    }

    /// True when the user asked for something to be *done*. "what page am I on" is a
    /// question about state; offering to run a menu command for it is noise, and the
    /// answer should come from context the app already exposes.
    /// `nonisolated` because it is pure string work and the task plan — which is not
    /// main-actor isolated — has to ask the same question this answers.
    nonisolated static func isActionRequest(_ query: String) -> Bool {
        let lowered = query.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let words = DataLane.words(in: lowered)
        guard let firstWord = words.first else { return false }
        let questionStartWords: Set<String> = [
            "what", "which", "who", "when", "where", "why", "how",
            "is", "are", "do", "does", "did", "can", "my", "list",
        ]
        // "show me" / "list" / "find me" are requests to *see* something, and were being
        // read as commands because they begin with a verb that also names a GUI action.
        // "show me recent files i viewed" ran Preview's "Show Inspector" — a menu item
        // matched on the word "show", unattended, answering nothing.
        let questionStartPhrases: [[String]] = [
            ["am", "i"], ["tell", "me"], ["to", "whom"], ["to", "what"], ["to", "which"],
            ["show", "me"], ["give", "me"], ["find", "me"], ["search", "for"],
        ]
        if questionStartWords.contains(firstWord)
            || questionStartPhrases.contains(where: { words.starts(with: $0) })
        {
            return false
        }
        if lowered.hasSuffix("?") { return false }
        let directMessageStarts: Set<String> = ["text", "message", "to", "tell", "msg", "dm"]
        if words.count >= 2 && directMessageStarts.contains(firstWord) {
            return true
        }
        let actionVerbWords = Set(mutatingVerbs).union([
            "open", "launch", "start", "stop", "show", "list", "export", "copy", "paste",
            "refresh", "reload", "search", "find", "jump", "switch", "toggle",
            "send", "compose", "draft", "reply",
            // Window verbs. Their absence is why "minimize safari" was not treated as a
            // command at all: with no verb matched the turn never resolved a route, so the
            // menu item that does exactly this was never looked for. They are unambiguous
            // imperatives — nobody asks "minimize?" as a question — so they cost nothing in
            // false positives.
            "minimize", "minimise", "maximize", "maximise", "hide", "unhide", "zoom",
            "resize", "fullscreen", "collapse", "expand", "focus", "activate", "arrange",
            "tile", "split", "dock", "undock",
            // Settings and controls: imperatives that name an option in the app's UI.
            "enable", "disable", "uncheck", "untick", "click", "press",
        ])
        let wordSet = Set(words)
        if !wordSet.isDisjoint(with: actionVerbWords) { return true }
        let actionPhrases: [[String]] = [
            ["turn", "on"], ["turn", "off"], ["switch", "on"], ["switch", "off"],
        ]
        return actionPhrases.contains { DataLane.containsPhrase($0, in: words) }
    }

    /// Words longer than two letters, lowercased. Used for ranking, not for intent checks.
    nonisolated static func wordTerms(_ text: String) -> Set<String> {
        Set(DataLane.words(in: text).filter { $0.count > 2 })
    }

    /// Verbs that only point at an app. "open in Mail" names the app and a verb; it does not
    /// name a command, so nothing in the app's menus is a route for it.
    private nonisolated static let appPointingVerbs: Set<String> = [
        "open", "launch", "start", "show", "switch", "use", "go",
    ]

    /// What the user asked for, with the app's own name taken out.
    ///
    /// Empty when nothing but the app and a pointing verb is left ("open in mail"), because
    /// then there is no command to match and any list offered would be noise.
    nonisolated static func contentTerms(query: String, appName: String) -> Set<String> {
        let all = wordTerms(query)
        let nameWords = wordTerms(appName)
        guard !nameWords.isEmpty, !all.isDisjoint(with: nameWords) else { return all }
        let rest = all.subtracting(nameWords)
        return rest.isSubset(of: appPointingVerbs) ? [] : rest
    }

    /// True when the text shares a word with the request.
    ///
    /// A glue word is not a shared word. Asked "any mails from uel?", Mail's "Read an email's
    /// full body (the latest one, or by id from mail.recent)" matched on "from" alone and was
    /// run: the newest message was read and reported as "not from UEL".
    nonisolated static func termsMatch(_ haystack: String, terms: Set<String>) -> Bool {
        let words = DataLane.wordSet(in: haystack)
        return !words.isDisjoint(with: terms.subtracting(glueWords))
    }

    /// Words that carry no intent and are everywhere: "and" is what let "Open and Close
    /// Window" clear the bar for "…and open it".
    nonisolated static let glueWords: Set<String> = [
        "and", "the", "a", "an", "of", "to", "in", "on", "for", "with", "it",
        "me", "my", "this", "that", "then", "please", "from",
    ]

    /// A stricter test for commands that take the screen.
    ///
    /// One shared word is enough to match a tool that answers quietly and wrong; it is
    /// not enough to justify driving someone's menu bar. "Open it" matched "File ▸ Open
    /// and Close Window" on the word "open" alone, and a plan step that was supposed to
    /// open a screenshot closed a window instead. So most of the command's own words
    /// must be words the user said — short commands ("Open", "New Folder") still match
    /// on one or two, while a four-word command needs real overlap.
    nonisolated static func commandStronglyMatches(_ command: String, terms: Set<String>) -> Bool {
        // "from" stays a counted word here: dropping it would let one shared word drive
        // "Remove from Sidebar" or "Import from File".
        let glue = glueWords.subtracting(["from"])
        let words = DataLane.words(in: command)
            .filter { !glue.contains($0) }
        guard !words.isEmpty else { return false }
        let matched = words.filter { terms.contains($0) }.count
        if words.count <= 2 { return matched >= 1 }
        return Double(matched) / Double(words.count) >= 0.5
    }

    /// The one route that IS the sentence ("quit mail" and `Mail ▸ Quit Mail`), when exactly
    /// one does. A single exact command needs no question and no model.
    static func soleExactRoute(
        _ routes: [ChatRoute], query: String, appName: String
    ) -> ChatRoute? {
        let exact = routes.filter { route in
            let leaf = route.kind == .menuCommand
                ? (route.title.components(separatedBy: " ▸ ").last ?? route.title)
                : route.title
            return ExactCommand.matches(query: query, titles: [leaf], appNames: [appName])
        }
        return exact.count == 1 ? exact[0] : nil
    }

    static func routes(
        for query: String, bundleId: String, appName: String
    ) async -> [ChatRoute] {
        guard !bundleId.isEmpty else { return [] }
        let lowered = query.lowercased()
        // The request's own words, without the app's name. In a Mail chat every command
        // that contains "Mail" shares a word with "quit mail" — Hide Mail, Mail Help, Get
        // New Mail, and every skill whose title starts with the app — so the name matched
        // everything and the choice list held no answer to the question.
        let terms = contentTerms(query: query, appName: appName)
        guard !terms.isEmpty else { return [] }
        let contentQuery = terms.count < wordTerms(lowered).count
            ? terms.sorted().joined(separator: " ") : query

        func matches(_ haystack: String) -> Bool { termsMatch(haystack, terms: terms) }
        func stronglyMatches(_ command: String) -> Bool {
            commandStronglyMatches(command, terms: terms)
        }

        var routes: [ChatRoute] = []

        // CLI first: it answers without taking the screen, which is what the user usually
        // wants from a question they typed into a chat window.
        // A tool is "for" an app when the user linked it, or when its name is plainly the
        // app's own.
        //
        // Linking is manual, and nobody does it: `pear` sat installed and enabled next to
        // Pearcleaner with no link, so a Pearcleaner chat had no command-line route at all
        // and offered to click through the menu bar instead — for a tool whose entire
        // point is not opening the app. The prefix has to be long enough to mean something
        // (`ls` must not claim every app starting with those letters) and the app name has
        // to start with it, so this recognises pear/Pearcleaner without inventing links
        // between unrelated things.
        func namedForThisApp(_ package: TerminalPackage) -> Bool {
            let command = package.command.lowercased()
            guard command.count >= 4 else { return false }
            let name = appName.lowercased().replacingOccurrences(of: " ", with: "")
            return name.hasPrefix(command)
        }

        for package in TerminalPackageManager.shared.packages
        where package.isEnabled
            && (package.contextAppBundleIds.contains(bundleId) || namedForThisApp(package)) {
            let subcommand = package.subcommands.first { matches($0) }
            // Offering the bare binary for any question is how "what page am I on" was
            // answered with a choice between `markitdown` and `play`. A linked tool is a
            // route only when something in it actually matches the request.
            guard subcommand != nil || terms.contains(package.command.lowercased()) else {
                continue
            }
            let command = subcommand.map { "\(package.command) \($0)" } ?? package.command
            routes.append(
                ChatRoute(
                    id: "cli:\(command)",
                    kind: .cli,
                    title: command,
                    payload: command,
                    appName: appName,
                    bundleId: bundleId,
                    isReadOnly: !mutatingVerbs.contains { command.lowercased().contains($0) }))
        }

        if let adapter = AppAdapterManager.shared.adapters.first(where: {
            $0.bundleId == bundleId
        }) {
            for action in adapter.actions
            where action.type != .aiPrompt && matches(action.name) {
                routes.append(
                    ChatRoute(
                        id: "action:\(action.id)",
                        kind: .adapterAction,
                        title: action.name,
                        payload: action.id,
                        appName: appName,
                        bundleId: bundleId,
                        isReadOnly: isReadOnly(action)))
            }
        }

        // Built-in first-party capabilities (EventKit Calendar, Reminders, Contacts,
        // Music, Photos, Messages, Notes, Finder, Safari, Mail).
        let isMessagesApp = bundleId.caseInsensitiveCompare("com.apple.MobileSMS") == .orderedSame
        let parsedMessageIntent = isMessagesApp ? MessagesAutomation.parseMessageIntent(from: query) : nil
        let isDraftIntent = query.lowercased().contains("draft") || query.lowercased().contains("compose")

        let registeredCaps = CapabilityRegistry.shared.capabilities(for: bundleId)
        let isQuestion = !isActionRequest(query)
        for cap in registeredCaps
        where (cap.appBundleID?.caseInsensitiveCompare(bundleId) == .orderedSame
               || (cap.appBundleID == nil && cap.id.lowercased().hasPrefix(appName.lowercased())))
            && (
                parsedMessageIntent != nil
                ? (isDraftIntent ? cap.id == "messages.compose" : cap.id == "messages.send")
                : (isQuestion
                    ? cap.riskLevel == .low
                    : (matches(cap.title) || matches(cap.id) || matches(AppAdapterCapabilityCatalog.verbSynonyms(for: cap.id))))
            ) {
            routes.append(
                ChatRoute(
                    id: "capability:\(cap.id)",
                    kind: .adapterAction,
                    title: cap.title,
                    payload: cap.id,
                    appName: appName,
                    bundleId: bundleId,
                    isReadOnly: cap.riskLevel == .low))
        }

        let menuItems = AppMenuCapabilityCache.shared.menuItems(
            bundleIdentifier: bundleId, appName: appName, query: contentQuery, maxResults: 6)
        for item in menuItems
        where item.isLeaf && !item.path.isEmpty
            // Match the command, not its menu. Matching any path component is what put
            // "Edit ▸ Copy" and "Edit ▸ Delete" in front of a question about an IP address,
            // because both live under a menu whose name shares nothing with the request.
            && item.path.last.map(stronglyMatches) == true {
            let path = item.path.joined(separator: " ▸ ")
            routes.append(
                ChatRoute(
                    id: "menu:\(path)",
                    kind: .menuCommand,
                    title: path,
                    payload: item.path.joined(separator: "\u{1}"),
                    appName: appName,
                    bundleId: bundleId,
                    isReadOnly: false))
        }

        // MCP tools that are already connected. Cached only: resolving a list of choices
        // must never spawn a process, and a server that has not been used yet is not a
        // route the user can be offered honestly.
        let mcpTools = await AppScopedChatService.withTimeout(
            seconds: 2, fallback: [(server: String, serverId: UUID, tool: MCPTool)]()
        ) {
            await MCPRuntime.shared.cachedTools(forBundleId: bundleId)
        }
        for entry in mcpTools where matches(entry.tool.name + " " + entry.tool.description) {
            let required = (entry.tool.inputSchema["required"] as? [String]) ?? []
            // A tool that needs arguments cannot be offered as a one-tap route; the model
            // has to fill it in through the normal tool loop.
            guard required.isEmpty else { continue }
            routes.append(
                ChatRoute(
                    id: "mcp:\(entry.server):\(entry.tool.name)",
                    kind: .mcpTool,
                    title: entry.tool.name.replacingOccurrences(of: "_", with: " "),
                    payload: "\(entry.server)\u{1}\(entry.tool.name)",
                    appName: appName,
                    bundleId: bundleId,
                    isReadOnly: MCPToolSafety.isClearlyReadOnly(name: entry.tool.name)))
        }

        // The user's own workflows for this app. A skill runs nothing on its own, so it is
        // read-only by definition; it changes how the request is answered, not the machine.
        // Auto-generated background knowledge skills (`AppKnowledgeSkill`) are already
        // included in the system prompt's `.skills` section on every turn and must never
        // match action requests (e.g. "update this app.") as an executable route.
        let referenceKnowledgeID = AppKnowledgeSkill.id(for: bundleId)
        for skill in SkillStore.shared.skills(for: bundleId)
        where skill.isEnabled
            && skill.id != referenceKnowledgeID
            && !skill.name.hasSuffix("— what this app is")
            && matches("\(skill.name) \(skill.summary)")
        {
            routes.append(
                ChatRoute(
                    id: "skill:\(skill.id)",
                    kind: .skill,
                    title: skill.name,
                    payload: skill.id,
                    appName: appName,
                    bundleId: bundleId,
                    isReadOnly: true))
        }

        // Deduplicate by title so the same capability offered by two subsystems is one
        // choice, and cap the list: five ways to do one thing is not a decision, it is a
        // quiz. Ranked first, so the cap keeps the best routes rather than the first-found
        // ones, and so the leading choice is the one the layer would take unattended.
        // Authority, asked here as the dock's resolver asks it.
        //
        // This list decides what an app may be made to do, and it never asked. The three
        // access levels landed in the dock's resolver, in discovery and in the agent tool
        // registry — and not here, so a window thread for an app with no adapter could
        // still reach that app's linked CLI tools, its MCP servers and the user's skills
        // for it. Two engines, one of them guarded, is how every bug in this area has
        // started.
        // "using cli", "in the terminal" — the user naming the mechanism is an instruction,
        // not a hint. Offering menu clicks after it is answering a different question than
        // the one that was asked.
        let lowerQuery = query.lowercased()
        let asksForCommandLine = ["using cli", "use cli", "via cli", "with cli",
                                  "command line", "commandline", "in terminal",
                                  "using terminal", "via terminal"]
            .contains { lowerQuery.contains($0) }
        if asksForCommandLine, routes.contains(where: { $0.kind == .cli }) {
            routes = routes.filter { $0.kind == .cli }
        }

        let level = await MainActor.run { AppAccessPolicy.level(for: bundleId) }
        routes = routes.filter { route in
            let executionRoute: DoraXActionCandidate.ExecutionRoute
            switch route.kind {
            case .cli: executionRoute = .cli
            case .adapterAction: executionRoute = .adapter
            case .menuCommand: executionRoute = .verifiedMenu
            case .mcpTool: executionRoute = .mcp
            // A skill orchestrates the app's own capabilities, so it inherits their
            // authority rather than sitting outside it.
            case .skill: executionRoute = .adapter
            // Answering without running anything needs no permission to run anything.
            case .model: return true
            // Its permission is per-app operate consent, asked at the point of the press by
            // ComputerUseTool. Filtering it here against AppAccessPolicy would be a second
            // gate answering a question the first one does not ask.
            case .computerUse: return true
            }
            return AppAccessPolicy.allows(executionRoute, at: level)
        }

        var seen = Set<String>()
        return
            routes
            .sorted {
                if $0.kind.rank != $1.kind.rank { return $0.kind.rank < $1.kind.rank }
                // Same kind: a read is a safer default than something that changes state.
                if $0.isReadOnly != $1.isReadOnly { return $0.isReadOnly }
                return $0.title.count < $1.title.count
            }
            .filter { seen.insert($0.title.lowercased()).inserted }
            .prefix(4)
            .map { $0 }
    }

    /// The route the layer takes when no decision is needed: highest-ranked, read-only.
    /// Deterministic before probabilistic means acting on it without consulting the model
    /// about which subsystem it would rather use.
    /// Whether an adapter action can run as a read: without a model, without asking.
    ///
    /// This used to be `!isDestructive && !requiresApproval` — "nobody declared it dangerous".
    /// That is not the same thing. New Note is a menu click, not destructive, needs no
    /// approval, and creates a note. Classified read-only, it became the unattended route for
    /// "how many notes do i have?" and ran deterministically, before any model, with no
    /// approval — and a blank note appeared on the user's Mac.
    ///
    /// Two decisions rest on this flag: `unattendedRoute` runs a read-only route on its own,
    /// and `executionApproval` grants one without asking. So the flag has to mean what it
    /// says. A menu click is never a read — it presses a command, and the route's kind
    /// (`.adapterAction`) hides that the action underneath is a `.menubar` click, which is why
    /// `takesTheScreen` did not catch it either.
    nonisolated static func isReadOnly(_ action: AdapterAction) -> Bool {
        guard action.type != .menubar else { return false }
        return !action.isDestructive && !action.requiresApproval
    }

    static func unattendedRoute(_ routes: [ChatRoute]) -> ChatRoute? {
        routes.first { $0.isReadOnly && !$0.kind.takesTheScreen }
    }

    /// App access makes a route available; it does not approve taking over the screen.
    /// Kept as a pure decision so every chat surface can share and test the same boundary.
    static func executionApproval(for route: ChatRoute) -> ExecutionApproval {
        // Reads have no consequence, and adapter writes retain their own per-action consent
        // prompt. Menu control and MCP writes have no later gate, so app-level access is not
        // enough: ask for this exact action at the point of execution — except a menu command
        // that neither destroys local state nor reaches another person. Granting menu control
        // to an app is what authorises a benign, reversible click (New Tab, Zoom, a View
        // toggle); raising an execution card for one is the over-ask that surfaced a spurious
        // "Cancelled — nothing was executed." on "open a new tab in Safari" (#43). The
        // destructive/outbound set is the one AppMenuConsentStore already gates unattended runs
        // by — no new classification — so deletes, sends and anything irreversible keep the card.
        if route.isReadOnly { return .granted(.accessPolicy) }
        switch route.kind {
        case .menuCommand:
            return route.isDestructiveMenuCommand ? .ask : .granted(.accessPolicy)
        case .mcpTool:
            return .ask
        // Never granted from here. The press itself is consented per app, and offering it
        // as pre-approved would let an access level stand in for a decision about driving
        // somebody's screen.
        case .computerUse:
            return .ask
        case .adapterAction, .cli, .skill, .model:
            return .granted(.accessPolicy)
        }
    }

    /// Whether running `route` requires consequential write/send/delete approval at execution time,
    /// even when its app is already a connected participant in the conversation (#339).
    ///
    /// Connecting a Pet is scope (`ParticipantSet` / `authorizedBundleIds`), never permission to
    /// write, send, or delete. Read-only routes run unattended once connected; consequential routes
    /// still require their own per-action approval (either via `executionApproval == .ask` or via
    /// the adapter/CLI executor's per-action consent prompt).
    static func requiresActionApproval(for route: ChatRoute) -> Bool {
        if route.isReadOnly { return false }
        switch route.kind {
        case .menuCommand:
            return route.isDestructiveMenuCommand
        case .mcpTool, .computerUse:
            return true
        case .adapterAction, .cli:
            return !GeneralAIActionExecutor.suppressesAdapterPrompt(executionApproval(for: route))
        case .skill, .model:
            return false
        }
    }

    /// The one route that plainly wins, when the ranking names a clear primary.
    ///
    /// Routes arrive deterministically ordered (`kind.rank`, then read-over-write, then
    /// shorter title — see `routes(for:)`), so the first is the highest-confidence way to
    /// carry out the request. It is a *clear* primary unless the runner-up is tied with it
    /// on both axes that decide consequence — same rank and same risk — in which case
    /// neither is obviously right and the user should make the call. This is the app-scoped
    /// twin of the General AI path's `confidence < 0.7` gate
    /// (`DockCore+GeneralAIActions.swift`): deterministic ranking stands in for confidence.
    static func clearPrimaryRoute(_ routes: [ChatRoute]) -> ChatRoute? {
        guard let primary = routes.first else { return nil }
        guard routes.count > 1 else { return primary }
        let runnerUp = routes[1]
        let sameConsequence = primary.kind.rank == runnerUp.kind.rank
            && primary.isReadOnly == runnerUp.isReadOnly
        // A qualified variant of the same command is not a genuine tie. Safari offers both
        // "File ▸ New Tab" and "File ▸ New Tab at End" for "new tab"; ordering already puts the
        // plainer, shorter title first, so the runner-up merely extends it. The plain form is
        // the obvious primary — asking there is the over-ask #42 set out to remove. A real tie
        // is between distinct options ("New Tab" vs "New Private Tab"), where neither extends
        // the other, and that still asks.
        let tied = sameConsequence && !isQualifiedVariant(of: primary.title, runnerUp.title)
        return tied ? nil : primary
    }

    /// True when `candidate` is `base` plus a trailing qualifier — "File ▸ New Tab" vs
    /// "File ▸ New Tab at End" — rather than a distinct command. A qualifier is extra words
    /// after a word boundary, so "New Tab" does not count "New Private Tab" as its variant.
    private nonisolated static func isQualifiedVariant(of base: String, _ candidate: String) -> Bool {
        let b = base.lowercased()
        let c = candidate.lowercased()
        guard c.count > b.count, c.hasPrefix(b) else { return false }
        return c[c.index(c.startIndex, offsetBy: b.count)] == " "
    }

    /// The one route that is the plain form of the request when several share its words:
    /// `File ▸ New Tab` beside `File ▸ New Tab at End`. Chosen only when one runnable route's
    /// command name is a strict prefix of every other's, so "the shorter name" can never pick
    /// between two different things.
    static func plainestRoute(_ routes: [ChatRoute]) -> ChatRoute? {
        let runnable = routes.filter {
            $0.kind == .menuCommand || $0.kind == .adapterAction
        }
        func leaf(_ route: ChatRoute) -> String {
            (route.title.components(separatedBy: " ▸ ").last ?? route.title).lowercased()
        }
        guard runnable.count > 1,
            let shortest = runnable.min(by: { leaf($0).count < leaf($1).count })
        else { return runnable.first }
        let base = leaf(shortest)
        let others = runnable.filter { $0.id != shortest.id }
        return others.allSatisfy({ leaf($0).hasPrefix(base + " ") }) ? shortest : nil
    }

    /// The route to try when `failed` did not run: the next runnable one under the grants
    /// that already filtered `routes`.
    ///
    /// A gated or broken MCP tool is the one top-ranked route that can fail for reasons that
    /// say nothing about the request — the server is not connected, the call errored — while a
    /// granted lower-rank route (the app's own menu command) would just work. Stopping on its
    /// error is a dead end, not caution. Three things still stop the chain:
    /// - the user said no, at the tool's own card (`MCPRuntime.userDeclinedPrefix`) or the
    ///   executor's (`wasCancelled`): that is a decision, not a fault;
    /// - the next route would do more than the request asked (a read falling back to a write);
    /// - the next route is not one `run` carries out (a skill, the model, Computer Use).
    ///
    /// The fallback keeps its own consent: `run` still applies `executionApproval`, so a menu
    /// press asks at the point of acting exactly as it would have as the primary.
    static func fallbackRoute(
        after failed: ChatRoute, output: String, wasCancelled: Bool = false,
        in routes: [ChatRoute]
    ) -> ChatRoute? {
        guard failed.kind == .mcpTool, !wasCancelled,
            !output.contains(MCPRuntime.userDeclinedPrefix)
        else { return nil }
        return routes.first { candidate in
            switch candidate.kind {
            case .adapterAction, .menuCommand, .cli, .mcpTool: break
            case .skill, .model, .computerUse: return false
            }
            return candidate.id != failed.id
                && candidate.title.lowercased() != failed.title.lowercased()
                && (candidate.isReadOnly || !failed.isReadOnly)
                && candidate.kind.rank > failed.kind.rank
        }
    }

    /// True when the user should be asked which route to take.
    ///
    /// Act by default: several routes existing is not a question. We ask only when at least
    /// one route changes something or takes the screen, the user has not already answered
    /// this for the app, AND the ranking names no clear primary — the top two routes are
    /// genuinely tied (same rank, same risk). A request with an obvious default route
    /// ("open a new tab") runs rather than over-asking "which should I use?".
    static func shouldAsk(routes: [ChatRoute], bundleId: String, query: String) -> Bool {
        guard isActionRequest(query) else { return false }
        guard routes.count > 1 else { return false }
        guard ChatRoutePreferenceStore.preferredKind(bundleId: bundleId, query: query) == nil
        else { return false }
        guard routes.contains(where: { !$0.isReadOnly }) else { return false }
        return clearPrimaryRoute(routes) == nil
    }

    /// Runs a route and returns what it produced, verbatim, for the Console and for the
    /// model to phrase.
    ///
    /// `wasCancelled` is the user saying no to the executor's own approval card — a decision,
    /// not a fault, so `fallbackRoute` must not route around it.
    static func run(
        _ route: ChatRoute, query: String
    ) async -> (success: Bool, output: String, wasCancelled: Bool) {
        // Authority is checked when routes are resolved, and again here, when one is run.
        // Not belt-and-braces: resolution filters a list, execution acts, and the two are
        // separated by everything in between — a plan being drafted by the model, a recipe
        // being re-bound, a user revoking access in Settings while the answer streams.
        // `.granted(.accessPolicy)` below is a claim about the moment of execution, and
        // this is what makes it true rather than hopeful.
        //
        // A CLI route names a tool rather than an app — its bundleId is a `cli://`
        // placeholder — so there is no app authority to consult.
        if let mechanism = route.kind.executionRoute, !route.bundleId.hasPrefix("cli://") {
            let level = AppAccessPolicy.level(for: route.bundleId)
            guard AppAccessPolicy.allows(mechanism, at: level) else {
                return (false, AppAccessPolicy.explanation(
                    for: route.appName, level: level, wantedRead: route.isReadOnly), false)
            }
        }

        switch route.kind {
        case .cli:
            // A tool that draws its own screen cannot be run with its output captured:
            // with no tty it hangs or emits escape codes, which is how a working
            // terminal-browser became a two-and-a-half minute timeout. Type it into the
            // thread's own terminal instead, where it has somewhere to draw.
            let command = route.payload.split(separator: " ").first.map(String.init) ?? ""
            if ChatThreadTerminalManager.needsTerminal(command: command) {
                let scope = GeneralChatScope.cli(command: command)
                ChatThreadTerminalManager.shared.run(route.payload, scope: scope)
                // It runs in the TOOL's thread, which is the only one with a terminal —
                // not in whichever thread asked. Saying "this thread's terminal" from a
                // General chat sent the user to a panel that reads "nothing has run in
                // this thread yet", so the message names where to actually look.
                return (
                    true,
                    "Started `\(route.payload)` in the \(command) thread's terminal — that "
                        + "tool draws its own screen, so it cannot report back here. Open "
                        + "\(command) in the sidebar to watch it.",
                    false
                )
            }
            let result = await TerminalCommandExecutor.shared.run(
                route.payload, purpose: query, modelRequiresApproval: !route.isReadOnly)
            return (result.success, result.output, false)

        case .adapterAction, .mcpTool, .menuCommand:
            // Gate A's last row: these run through the one executor General AI uses, so
            // they get its audit line and its task-run receipt instead of a private
            // implementation that produced neither.
            //
            // `.accessPolicy` is the truthful grant source — the caller checked
            // AppAccessPolicy in AppScopedChatService and showed the user no card. The
            // executor reads that and leaves the adapter's own consent prompt in place,
            // which is the only thing asking on this surface.
            guard var candidate = route.asCandidate() else {
                return (false, "That route can no longer be run.", false)
            }
            // The user's own words, for an adapter script that interpolates {query}.
            candidate.inputValues["query"] = query
            // Menu routes take the screen. AppAccessPolicy authorizes DoraX to offer the
            // route; it is not the user's approval to launch an app and click it now.
            let outcome = await GeneralAIActionExecutor.shared.execute(
                candidate, approval: executionApproval(for: route))
            return (outcome.success, outcome.message, outcome.wasCancelled)

        case .skill, .model:
            // Neither runs anything: the caller answers with the skill's instructions in
            // the prompt. Returning "nothing happened" here is the honest result.
            return (true, "", false)

        case .computerUse:
            // Not run from here, deliberately. `ComputerUseTool` owns the press: it reads
            // the live UI rather than this route's payload, resolves the phrase with typed
            // refusals, checks per-app operate consent, and takes before-and-after evidence.
            // Reimplementing any of that here would be the second execution path the whole
            // capability layer exists to avoid.
            return (
                false,
                "This route is carried out by operate_app, which asks for permission to "
                    + "drive \(route.appName) and records what the screen did. It is not run "
                    + "from the route executor.",
                false)
        }
    }
}

/// Which route the user picked last time, per app and kind of request.
///
/// Asked once, then remembered: a picker that asks the same question every day is a worse
/// bargain than the guessing it replaced.
enum ChatRoutePreferenceStore {
    private static let key = "dorax.chat.routePreference.v1"

    /// The request's shape, not its wording — "show all cache files" and "list cache
    /// files" are the same decision.
    static func intentKey(_ query: String) -> String {
        query.lowercased()
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
            .filter { $0.count > 3 }
            .sorted()
            .prefix(3)
            .joined(separator: "-")
    }

    private static func storageKey(bundleId: String, query: String) -> String {
        "\(bundleId)|\(intentKey(query))"
    }

    static func preferredKind(bundleId: String, query: String) -> ChatRoute.Kind? {
        let all = UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
        guard let raw = all[storageKey(bundleId: bundleId, query: query)] else { return nil }
        return ChatRoute.Kind(rawValue: raw)
    }

    static func remember(_ kind: ChatRoute.Kind, bundleId: String, query: String) {
        var all = UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
        all[storageKey(bundleId: bundleId, query: query)] = kind.rawValue
        UserDefaults.standard.set(all, forKey: key)
    }

    /// Everything remembered for an app, as (request shape, route kind). Shown in the
    /// side panel: a preference the user cannot see is one they cannot undo.
    static func remembered(bundleId: String) -> [(intent: String, kind: ChatRoute.Kind)] {
        let all = UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
        return all.compactMap { entry in
            guard entry.key.hasPrefix("\(bundleId)|"),
                let kind = ChatRoute.Kind(rawValue: entry.value)
            else { return nil }
            let intent = String(entry.key.dropFirst(bundleId.count + 1))
                .replacingOccurrences(of: "-", with: " ")
            return (intent, kind)
        }
        .sorted { $0.intent < $1.intent }
    }

    static func forget(bundleId: String) {
        var all = UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
        all = all.filter { !$0.key.hasPrefix("\(bundleId)|") }
        UserDefaults.standard.set(all, forKey: key)
    }
}
