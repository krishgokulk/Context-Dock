import Foundation

/// "find notes with links." in an app that owns a record set (Notes, Mail, Reminders…) is a read
/// of those records, not a GUI command. One predicate, used by every pipeline that plans an
/// app-scoped turn (the Corner's task plan, the source authority, and `AppScopedChatService`
/// behind the MCP and CLI), so the rule cannot drift between them.
///
/// The lane is the one `RequestLane` decides: a sentence about the interface ("find the
/// sidebar") is UI and stays an action, as does any explicit action word ("open", "create"…).
enum ScopedRecordRead {
    /// Words and short phrases that ask the app to do something rather than to look something up.
    static let actionWords: [String] = [
        "create", "draft", "compose", "reply", "send", "delete", "move", "rename", "install",
        "open", "play", "save", "write", "add", "remove", "update", "run", "close",
        "quit", "enable", "disable", "export",
        // Switching a setting or pressing a control. "turn on the spelling option" had none of
        // the words above, planned as a read, and was handed no menu or window tool at all.
        "turn on", "turn off", "switch on", "switch off", "toggle", "uncheck", "untick", "click", "press",
        "tell", "text", "message", "msg", "dm",
    ]

    private static let actionWordSet: Set<String> = Set(actionWords.filter { !$0.contains(" ") })
    private static let actionPhrases: [[String]] = actionWords
        .filter { $0.contains(" ") }
        .map { DataLane.words(in: $0) }

    /// Verbs that ask for a look-up. "look for"/"look up" were only understood by Mail's retired
    /// Mailbox Search shortcut (issue #204); they are the same read in every record-set app.
    private static let lookupSingleWords: Set<String> = ["find", "search", "lookup"]
    private static let lookupPhrases: [[String]] = [["look", "for"], ["look", "up"]]
    private static let listNounPreceders: Set<String> = [
        "my", "the", "a", "an", "this", "that", "your", "our",
        "folder", "default", "new", "smart", "shared",
    ]

    static func matchesActionWord(in query: String) -> Bool {
        let words = DataLane.words(in: query)
        let wordSet = Set(words)
        if !wordSet.isDisjoint(with: actionWordSet) { return true }
        return actionPhrases.contains(where: { DataLane.containsPhrase($0, in: words) })
    }

    static func hasExplicitAction(_ query: String) -> Bool {
        let lower = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if (lower.hasPrefix("to \"") || lower.hasPrefix("to “") || lower.hasPrefix("to "))
            && !lower.hasPrefix("to whom") && !lower.hasPrefix("to what") && !lower.hasPrefix("to which")
        {
            return true
        }
        return matchesActionWord(in: query)
    }

    static func matches(query: String, bundleId: String) -> Bool {
        let words = DataLane.words(in: query)
        let wordSet = Set(words)
        let hasListVerb = words.indices.contains { i in
            words[i] == "list"
                && i + 1 < words.count
                && (i == 0 || !listNounPreceders.contains(words[i - 1]))
        }
        let hasLookup = !wordSet.isDisjoint(with: lookupSingleWords)
            || hasListVerb
            || lookupPhrases.contains(where: { DataLane.containsPhrase($0, in: words) })
        return ReadOnlyDataDomain(scopeBundleId: bundleId) != nil
            && RequestLane.decide(query) == .data
            && hasLookup
            && !hasExplicitAction(query)
    }
}

/// A deterministic contract for one app-scoped turn, decided before optional context reads.
struct FrontmostAppTaskPlan: Equatable {
    enum Intent: String { case answer = "answer a question", read = "read app data", act = "perform an app action", workflow = "complete a multi-step task" }
    enum Source: Hashable { case scopedApp, selection, attachments, browserPage, workspace, officialReference, memory }

    let goal: String
    let appName: String
    let bundleId: String
    let intent: Intent
    let sources: Set<Source>
    let allowedToolNames: Set<String>
    let complexity: TaskComplexityRoute
    let agentNeverRules: [String]

    init(goal: String, appName: String, bundleId: String, intent: Intent, sources: Set<Source>,
         allowedToolNames: Set<String>, complexity: TaskComplexityRoute, agentNeverRules: [String] = []) {
        self.goal = goal
        self.appName = appName
        self.bundleId = bundleId
        self.intent = intent
        self.sources = sources
        self.allowedToolNames = allowedToolNames
        self.complexity = complexity
        self.agentNeverRules = agentNeverRules
    }

    func allows(_ source: Source) -> Bool { sources.contains(source) }
    var permitsUIAutomation: Bool { intent == .act || intent == .workflow }

    var promptRule: String {
        let names = sources.map { source -> String in
            switch source {
            case .scopedApp: return "the scoped app and its adapters"
            case .selection: return "the user's selection"
            case .attachments: return "the supplied attachments"
            case .browserPage: return "the current browser page"
            case .workspace: return "the app workspace"
            case .officialReference: return "official app references"
            case .memory: return "relevant local memory"
            }
        }.sorted().joined(separator: ", ")
        var contract = """
            TASK CONTRACT
            Goal: \(goal)
            Target app: \(appName) (\(bundleId))
            Intent: \(intent.rawValue)
            Allowed evidence sources: \(names)
            Do not read, search, mention, or act through an unrelated app or source. Use the \
            minimum allowed tools, stop when evidence supports the goal, and report a missing \
            source plainly instead of substituting another source.
            """
        if !agentNeverRules.isEmpty {
            contract += "\n\nAPP SAFETY RULES (AGENT.md):\n"
                + agentNeverRules.map { "- \($0)" }.joined(separator: "\n")
        }
        return contract
    }

    var initialProgress: [String] {
        ["Understood: \(intent.rawValue)", "Target: \(appName)", "Planned the minimum evidence route"]
    }

    static func make(query: String, bundleId: String, appName: String,
                     hasSelection: Bool = false, hasAttachments: Bool = false,
                     priorConversation: String = "",
                     previousUserRequests: [String] = []) -> Self {
        // Agreeing to an action is not asking a question.
        //
        // Offered "Claude ▸ Check for Updates… Run it?" and answered "sure", the plan read
        // the word "sure", found no action verb in it, and withheld run_menu_command — so the
        // model reported, correctly, that it had no menu tool. The offer was disarmed by its
        // own acceptance. A bare agreement carries the intent of the request it agreed to.
        let intentQuery = ChatRouteRecovery.resolutionQuery(
            current: query, previousUserRequests: previousUserRequests)
        let lower = intentQuery.lowercased()
        let queryWords = DataLane.words(in: intentQuery)
        let queryWordSet = Set(queryWords)
        let subjectContext = lower + "\n" + priorConversation.lowercased()
        let subjectWords = DataLane.words(in: subjectContext)
        let subjectWordSet = Set(subjectWords)
        // A records read needs a tool round: the "direct" instruction ("answer without tools")
        // is why the model answered "find notes with links." from the window and told the user
        // to search themselves.
        let routed = TaskComplexityRouter.route(intentQuery)
        let complexity: TaskComplexityRoute =
            routed == .direct && ScopedRecordRead.matches(query: intentQuery, bundleId: bundleId)
            ? .bounded : routed
        let readSingleWords: Set<String> = [
            "find", "search", "list", "show", "read", "what", "which", "who", "when",
            "summarize", "summarise", "summary", "check",
        ]
        let readsScopeRecords = ScopedRecordRead.matches(query: intentQuery, bundleId: bundleId)
        let isReadTurn = TurnEffect.decide(intentQuery) == .read
        let hasAction = !isReadTurn
            && (ScopedRecordRead.matchesActionWord(in: intentQuery)
                || (!readsScopeRecords && ChatRouteResolver.isActionRequest(intentQuery)))
        let hasRead = readsScopeRecords
            || !queryWordSet.isDisjoint(with: readSingleWords)
            || DataLane.containsPhrase(["how", "many"], in: queryWords)
        let intent: Intent = isReadTurn
            ? (hasRead ? .read : .answer)
            : (complexity == .extended ? .workflow : (hasAction ? .act : (hasRead ? .read : .answer)))

        let isBrowser = ScopedAppPromptBuilder.isBrowserBundle(bundleId)
        let pageSingleWords: Set<String> = ["website", "webpage", "url", "urls"]
        let pagePhrases: [[String]] = [
            ["this", "page"], ["current", "page"], ["open", "page"], ["page", "is", "open"],
            ["active", "tab"], ["open", "tab"], ["this", "site"], ["link", "on"],
        ]
        // read_page reads the browser's *open* page, so it is browser-only and stays that way.
        let needsPage = isBrowser
            && (!subjectWordSet.isDisjoint(with: pageSingleWords)
                || pagePhrases.contains(where: { DataLane.containsPhrase($0, in: subjectWords) }))
        let linkSingleWords: Set<String> = ["website", "webpage", "homepage", "docs", "documentation"]
        let linkPhrases: [[String]] = [
            ["web", "site"], ["web", "page"], ["home", "page"], ["their", "site"], ["official", "site"],
        ]
        let linkURLMarkers = ["http://", "https://", "www.", ".com"]
        let needsLink = needsPage
            || !subjectWordSet.isDisjoint(with: linkSingleWords)
            || linkPhrases.contains(where: { DataLane.containsPhrase($0, in: subjectWords) })
            || linkURLMarkers.contains(where: subjectContext.contains)
        let workspaceSingleWords: Set<String> = ["project", "repository", "repo", "branch", "commit", "build"]
        let workspacePhrases: [[String]] = [["working", "tree"], ["source", "code"], ["extensions", "installed"]]
        let needsWorkspace = !subjectWordSet.isDisjoint(with: workspaceSingleWords)
            || workspacePhrases.contains(where: { DataLane.containsPhrase($0, in: subjectWords) })
            || subjectWordSet.contains("uncommitted")
        let referenceSingleWords: Set<String> = ["documentation", "docs", "feature", "version", "supports", "website", "webpage", "homepage"]
        let referencePhrases: [[String]] = [
            ["what", "is", "this", "app"], ["what", "does", "this", "app"], ["how", "do", "i", "use"],
            ["web", "site"], ["web", "page"], ["home", "page"], ["official", "site"],
        ]
        let needsReference = !subjectWordSet.isDisjoint(with: referenceSingleWords)
            || referencePhrases.contains(where: { DataLane.containsPhrase($0, in: subjectWords) })

        var sources: Set<Source> = [.scopedApp]
        if hasSelection { sources.insert(.selection) }
        if hasAttachments { sources.insert(.attachments) }
        if needsPage { sources.insert(.browserPage) }
        if needsWorkspace { sources.insert(.workspace) }
        if needsReference { sources.insert(.officialReference) }
        if !hasRead && !hasAction { sources.insert(.memory) }

        var tools: Set<String> = ["find_capability", "run_capability", "run_adapter_action", "run_mcp_tool", "verify_outcome"]
        let id = bundleId.lowercased()
        if needsPage { tools.insert("read_page") }
        if needsLink { tools.insert("read_url") }
        if hasSelection { tools.insert("read_selection") }
        // U2f: find_files uses capability-driven selection to avoid false positives
        // ("passport" and "screenshot" matched fileTerms but are not file requests).
        // Finder always gets find_files; other apps get it only when the registry says so.
        let capabilityTools = CapabilityRegistry.shared.impliedToolNames(for: bundleId.isEmpty ? nil : bundleId)
        tools.formUnion(capabilityTools)
        if id.contains("finder") { tools.insert("find_files") }
        // Output files and shortcuts stay keyword-gated — no false-positive history,
        // and no registry capability backs them.
        let outputSingleWords: Set<String> = ["csv", "markdown", "docx", "spreadsheet", "export"]
        let outputPhrases: [[String]] = [["word", "document"], ["text", "file"], ["save", "it", "as", "a", "file"], ["output", "file"]]
        if !queryWordSet.isDisjoint(with: outputSingleWords)
            || outputPhrases.contains(where: { DataLane.containsPhrase($0, in: queryWords) })
            || lower.contains(".md")
        {
            tools.insert("write_output_file")
        }
        let shortcutSingleWords: Set<String> = ["shortcut", "shortcuts", "automation", "siri"]
        if !queryWordSet.isDisjoint(with: shortcutSingleWords)
            || DataLane.containsPhrase(["run", "my"], in: queryWords)
        {
            tools.formUnion(["list_shortcuts", "run_shortcut"])
        }
        // read_attachment is retired (#413 H6): read_file reads an attachment by path, by
        // filename, or with no path when one file is attached.
        if hasAttachments { tools.insert("read_file") }

        // The UI lane is for action turns only (AGENTS.md: behaviour is decided by intent +
        // lane, never by scope; #357). 52c7a575 offered these on every app-scoped turn, so a
        // question such as "how many tabs are open?" was handed run_menu_command again.
        // operate_app is offered on action turns even when Computer Use is switched off for
        // this app, because its refusal *is* the offer: it tells the model to ask the user
        // for permission in one line.
        if hasAction {
            tools.formUnion([
                "find_menu_command", "run_menu_command", "send_keys", "window_control",
                "operate_app", "ax_snapshot", "ax_act", "read_app_dictionary", "run_synthesized_script",
            ])
        }

        var agentNeverRules: [String] = []
        if !bundleId.isEmpty {
            tools.formUnion(["read_app_dictionary", "run_synthesized_script"])
            if let profile = AppAgentProfileStore.shared.profile(forBundleID: bundleId, appName: appName) {
                agentNeverRules = profile.never
                if let caps = profile.tools.capabilities, !caps.isEmpty {
                    tools.formUnion(["find_capability", "run_capability"])
                }
                if let mcps = profile.tools.mcp, !mcps.isEmpty {
                    tools.insert("run_mcp_tool")
                }
                if let actions = profile.tools.actions, !actions.isEmpty {
                    tools.insert("run_adapter_action")
                }
                if let clis = profile.tools.cli, !clis.isEmpty {
                    tools.insert("run_command")
                }
            }
        }

        return Self(goal: intentQuery.trimmingCharacters(in: .whitespacesAndNewlines), appName: appName,
                    bundleId: bundleId, intent: intent, sources: sources,
                    allowedToolNames: tools, complexity: complexity, agentNeverRules: agentNeverRules)
    }
}
