// ScopedTurnRunner.swift
// Context-Dock
//
// One agent turn, run the same way wherever it was asked from.
//
// The dock and the chat window each had their own copy of this stage: build an executor,
// pick how many tool rounds the request is worth, run the loop, then check the answer against
// what actually ran. Two copies is how they drifted — the dock verified its answers and the
// window did not, the window understood only shell commands and the dock understood the whole
// typed-invocation protocol. A user asking the same question of the same app got different
// behaviour depending on which window they happened to be in.
//
// What stays surface-specific is the prompt: the dock knows what is frontmost right now, the
// window knows what a thread is scoped to. What must not be surface-specific is what happens
// to the answer, and that is what lives here.

import AppKit
import Foundation
import OSLog

@MainActor
enum ScopedTurnRunner {

    private static let log = Logger(
        subsystem: "com.krishgokul.ContextDock", category: "ScopedTurn")

    struct Outcome {
        /// The answer, after any correction or verification pass has had its say.
        var text: String
        /// Everything that actually ran, with its real output. The receipts, not the story.
        var executed: [AIProviderService.ExecutedCommand]
        /// MCP tools reached through the executor, for the chips.
        var mcpToolsRan: [String]
        /// A second model's read of whether the answer actually satisfies the request.
        /// Only produced for the subjective work where it means anything — drafting,
        /// summarising, planning — never for "did this command run".
        var subjectiveEvaluation: SubjectiveEvaluation?
    }

    /// What the turn is being run against. Assembled by the surface, because only the
    /// surface knows whether "this app" means the frontmost one or a thread's own.
    struct Scope {
        var chatScope: GeneralChatScope
        var bundleId: String
        var appName: String
        /// Set for a `cli://` scope: the one executable this chat may run.
        var cliTool: String?
        /// Explicit ownership prevents an async approval from jumping to another surface.
        var approvalOrigin: TerminalAIBridge.ApprovalOrigin
        /// What the model is answering about, for the provider's own context builder.
        var userContext: UserContext
        /// Interpreted before optional readers run; constrains sources and provider tools.
        var taskPlan: FrontmostAppTaskPlan
    }

    static func run(
        query: String,
        systemPrompt: String,
        scope: Scope,
        provider: AIProvider,
        apiKey: String?,
        history: [ChatMessage],
        /// Apps this conversation may reach, by lowercased name and bundle id.
        grantedApps: [String: String] = [:],
        imageAttachments: [URL] = [],
        /// Characters per section of `systemPrompt`, for the turn record. The surface
        /// assembled the prompt, so only the surface knows its parts.
        promptSections: [String: Int] = [:],
        onStream: (@Sendable (AIProviderStreamEvent) -> Void)? = nil,
        onStatus: ((String) -> Void)? = nil
    ) async throws -> Outcome {
        // The whole stage is one turn in the turn log: the first pass, and every retry and
        // verifier pass below, land in one record with the checks that fired.
        // The chat is bound so a Claude Code CLI pass knows whether it may hold its own
        // network and shell (E1c); see ClaudeCodeCLIService+Privacy.swift.
        try await TurnRecorder.run(provider: provider.rawValue) {
            TurnRecorder.current?.notePromptSections(promptSections)
            ProviderContextUsageStore.shared.startTurn(scope: scope.chatScope, provider: provider)
            return try await TurnEffect.$current.withValue(TurnEffect.decide(query)) {
                try await ClaudeCodeChat.$scope.withValue(scope.chatScope) {
                    try await runUntraced(
                        query: query, systemPrompt: systemPrompt, scope: scope, provider: provider,
                        apiKey: apiKey, history: history, grantedApps: grantedApps,
                        imageAttachments: imageAttachments, onStream: onStream, onStatus: onStatus)
                }
            }
        }
    }

    private static func runUntraced(
        query: String,
        systemPrompt: String,
        scope: Scope,
        provider: AIProvider,
        apiKey: String?,
        history: [ChatMessage],
        grantedApps: [String: String],
        imageAttachments: [URL],
        onStream: (@Sendable (AIProviderStreamEvent) -> Void)?,
        onStatus: ((String) -> Void)?
    ) async throws -> Outcome {
        let recorder = TurnRecorder.current

        let executorBuilder = ScopedCommandExecutor(
            configuration: .init(
                scope: scope.chatScope,
                bundleId: scope.bundleId,
                appName: scope.appName,
                cliTool: scope.cliTool,
                approvalOrigin: scope.approvalOrigin),
            onStatus: onStatus)
        let executor = executorBuilder()

        // How many rounds this request is worth. A one-line question does not need nine tool
        // iterations, and a chained request cut off at five reports half a job as a finished
        // one.
        let complexity = scope.taskPlan.complexity
        log.notice("turn \(complexity.rawValue, privacy: .public) scope=\(scope.chatScope.storageKey, privacy: .public)")
        scope.taskPlan.initialProgress.forEach { onStatus?($0) }
        let appIsRunning = !scope.bundleId.isEmpty && NSWorkspace.shared.runningApplications
            .contains { $0.bundleIdentifier == scope.bundleId }
        if !scope.bundleId.isEmpty,
            let line = AgentToolNarration.appState(name: scope.appName, isRunning: appIsRunning)
        {
            onStatus?(line)
        }

        // The prompt goes in the system slot and the question goes in the message slot.
        // The dock used to send the whole assembled prompt in *both*, which paid for every
        // menu path, every help page and every context block twice per turn.
        let pageAnswerOnly = BrowserPageUnderstandingIntent.matches(query)
            && systemPrompt.contains("CURRENT PAGE")
        var text: String
        var executed: [AIProviderService.ExecutedCommand]
        if pageAnswerOnly {
            // The page has already been freshly read into the system prompt. Supplying the
            // global tool catalogue here let a model choose app.menu.click, even though no
            // menu can improve the snapshot, then repeat tools until the step limit. This
            // path intentionally has zero tools: page understanding cannot operate Safari.
            onStatus?("Understanding the extracted page content…")
            text = try await AIProviderService.shared.sendMessage(
                query,
                context: scope.userContext,
                provider: provider,
                apiKey: apiKey,
                conversationHistory: history,
                additionalContextPrompt: [systemPrompt, complexity.instruction,
                    "Answer only from the supplied current-page evidence. Do not navigate, "
                        + "click menus, activate extensions, or request a tool."].joined(separator: "\n\n"),
                surfaceScoped: true)
            executed = []
        } else {
            (text, executed) = try await AIProviderService.shared.sendWithTools(
                query,
                context: scope.userContext,
                provider: provider,
                apiKey: apiKey,
                conversationHistory: history,
                commandExecutor: executor,
                maxIterations: complexity.maxToolIterations,
                additionalSystemPrompt: [scope.taskPlan.promptRule, systemPrompt, complexity.instruction]
                    .filter { !$0.isEmpty }.joined(separator: "\n\n"),
                imageAttachments: imageAttachments,
                chatScope: scope.chatScope,
                grantedApps: grantedApps,
                allowedToolNames: scope.taskPlan.allowedToolNames,
                onStream: onStream,
                onStatus: onStatus
            )
        }

        // A shell command written out as text instead of called — `[TERMINAL_COMMAND: …]` or
        // `{"terminal_call": …}`. A provider without native tools (Claude Code, Apple
        // Intelligence) can only ask this way, and nothing on the turn's path ran it: the
        // Finder Dock answered "list the files in Downloads" with the directive itself.
        // It goes through this turn's executor, so the scope boundary and the approval
        // policy are the same ones a real tool call meets.
        if !pageAnswerOnly, !Task.isCancelled,
            let call = ChatAnswerSanitizer.terminalCall(in: text)
        {
            let blocksWrites = TurnEffect.decide(query) == .read
                || (TurnToolBudget.current?.surfaceReadsOnly ?? false)
            if blocksWrites,
               AgentToolRegistry.shared.effect(
                of: "run_command", arguments: ["command": call.command]
               ).changesSomething
            {
                text = (TurnToolBudget.current?.surfaceReadsOnly ?? false)
                    ? AgentToolRegistry.surfaceReadsOnlyRefusal
                    : AgentToolRegistry.questionTurnRefusal
            } else {
                log.notice("recovering a terminal call written as text")
                recorder?.noteVerifier("prose_terminal_call")
                let (ok, output, _) = await executor(call.command, call.purpose, false)
                executed.append(.init(command: call.command, output: output, success: ok))
                if ok {
                    onStatus?("Reading the command output…")
                    let followUp = try await AIProviderService.shared.sendMessage(
                        "Command output of `\(call.command)`:\n\n\(output.prefix(6_000))\n\n"
                            + "Answer the original question from this output, in plain language: "
                            + query,
                        context: scope.userContext,
                        provider: provider,
                        apiKey: apiKey,
                        conversationHistory: history,
                        surfaceScoped: true)
                    // One recovery round: a second directive here is stripped, not chased.
                    text = ChatAnswerSanitizer.clean(followUp)
                } else {
                    let said = ChatAnswerSanitizer.clean(text)
                    let reason = "`\(call.command)` didn't run — \(output.isEmpty ? "no reason given" : output)"
                    text = said.isEmpty ? reason : said + "\n\n" + reason
                }
            }
        }

        // U2e: A capability call written as text — `{"capability_call": {…}}` or
        // `{"finder.copyFiles": {…}}`. Non-tool providers can only request capabilities
        // this way. Recovered through the same executor and approval path a real tool
        // call uses.
        if !pageAnswerOnly, !Task.isCancelled {
            let capCall: (id: String, arguments: [String: Any])? = {
                if let kc = ChatAnswerSanitizer.knownCall(in: text), kc.kind == "capability_call" {
                    let id = kc.arguments["capability_id"] as? String ?? ""
                    return (id, kc.arguments)
                }
                if let ic = ChatAnswerSanitizer.capabilityIDCall(in: text) {
                    return (ic.id, ic.arguments)
                }
                return nil
            }()
            if let capCall, !capCall.id.isEmpty {
                let blocksWrites = TurnEffect.decide(query) == .read
                    || (TurnToolBudget.current?.surfaceReadsOnly ?? false)
                if blocksWrites, AgentToolRegistry.capabilityEffect(id: capCall.id).changesSomething {
                    text = (TurnToolBudget.current?.surfaceReadsOnly ?? false)
                        ? AgentToolRegistry.surfaceReadsOnlyRefusal
                        : AgentToolRegistry.questionTurnRefusal
                } else {
                    log.notice("recovering a capability call written as text: \(capCall.id, privacy: .public)")
                    recorder?.noteVerifier("prose_capability_call")
                    onStatus?("Running \(capCall.id)…")
                    var input: [String: String] = [:]
                    for (key, value) in capCall.arguments where key != "capability_id" {
                        input[key] = String(describing: value)
                    }
                    let authorisation: AIConversationScope
                    if !scope.bundleId.isEmpty {
                        authorisation = .contextDock(bundleID: scope.bundleId, appName: scope.appName)
                    } else {
                        authorisation = .general
                    }
                    let outcome = await ChatCapabilityCallRecovery.run(
                        capabilityID: capCall.id, arguments: input, query: query,
                        context: scope.userContext, scope: authorisation, chatScope: scope.chatScope)
                    text = outcome.text
                    if outcome.succeeded {
                        executed.append(.init(command: capCall.id, output: outcome.output, success: true))
                    }
                    ChatConsoleLog.shared.append(
                        .tool, title: capCall.id,
                        output: outcome.output.isEmpty ? "(no output)" : outcome.output,
                        success: outcome.succeeded, scope: scope.chatScope)
                }
            }
        }

        onStatus?(executed.isEmpty ? "Preparing the response…" : "Reading the tool results…")

        // "I can't tell from what I have" is a request for another round.
        //
        // The loop runs while the model keeps calling tools and ends the moment it writes
        // prose — so a model that gives up on its first look is never argued with, and the
        // turn ends with rounds unspent and sources untried. Pushed back exactly once: twice
        // is nagging, and a model that has genuinely run out of sources says so again.
        if !pageAnswerOnly, !Task.isCancelled, recorder?.isBudgetStop != true,
            EvidenceSufficiency.shouldRetry(
                answer: text, executed: executed, roundsAllowed: complexity.maxToolIterations)
        {
            onStatus?("Looking again — that wasn't an answer…")
            recorder?.noteVerifier("evidence_sufficiency")
            log.notice("evidence insufficient; retrying with \(executed.count, privacy: .public) receipts")
            // The retry prompt carries the model's own words and the tools it ran; only what the
            // user typed may name a host the outbound gate lets through (see TurnUserText).
            //
            // Write tools that already ran successfully are stripped from the retry's allowed set:
            // the retry is for reading new evidence, not re-executing side-effectful actions.
            // Without this guard a model that says "cannot confirm paste happened" triggers
            // evidence_sufficiency and runs the same menu command a second time.
            let alreadyRanWrites = Set(executed.filter(\.success).map(\.command))
                .intersection(OutboundGate.outboundTools)
            let retryAllowedTools = alreadyRanWrites.isEmpty
                ? scope.taskPlan.allowedToolNames
                : scope.taskPlan.allowedToolNames.subtracting(alreadyRanWrites)
            if let (retried, extra) = try? await TurnUserText.bind(history: history, query: query, {
                try await AIProviderService.shared.sendWithTools(
                    EvidenceSufficiency.retryPrompt(
                        query: query, answer: text, executed: executed),
                    context: scope.userContext, provider: provider, apiKey: apiKey,
                    conversationHistory: history, commandExecutor: executor,
                    maxIterations: complexity.maxToolIterations,
                    additionalSystemPrompt: systemPrompt.isEmpty ? nil : systemPrompt,
                    chatScope: scope.chatScope, grantedApps: grantedApps,
                    allowedToolNames: retryAllowedTools,
                    onStream: onStream)
            }) {
                // Kept only if the second look actually did something. A retry that also
                // found nothing must not overwrite the first answer with a worse-worded
                // version of the same admission.
                if !extra.isEmpty || !EvidenceSufficiency.admitsDefeat(retried) {
                    text = retried
                    executed += extra
                }
            }
        }

        // Did it do what it says it did?
        //
        // An answer reporting an action nobody performed is the most damaging thing a chat
        // on someone's Mac can produce. These passes deliberately do not stream: their text
        // replaces the answer rather than continuing it.
        //
        // Exception: when the conversation history already contains evidence of a prior
        // capability write (a "[Capability writes this turn: ...]" marker) and no tools
        // ran this turn, the model is answering a history question ("what did you just
        // create?") rather than asserting new unperformed work. Firing the correction
        // prompt in that case causes the model to retract a write that genuinely happened.
        let suppressUnperformedWorkCheck = executed.isEmpty
            && AgentAnswerVerifier.historyContainsPriorCapabilityWrites(history)
        if !pageAnswerOnly, !Task.isCancelled, recorder?.isBudgetStop != true, !suppressUnperformedWorkCheck,
            AgentAnswerVerifier.claimsUnperformedWork(
                answer: text,
                executed: executed + (provider.isSubscriptionCLI
                    ? AgentAnswerVerifier.performedActions(in: ActivityRecorder.active?.steps ?? [])
                    : []))
        {
            onStatus?("Checking that actually happened…")
            recorder?.noteVerifier("answer_verifier.unperformed_work")
            if let (corrected, extra) = try? await TurnUserText.bind(history: history, query: query, {
                try await AIProviderService.shared.sendWithTools(
                    AgentAnswerVerifier.correctionPrompt(
                        originalQuery: query, answer: text, executed: executed),
                    context: scope.userContext, provider: provider, apiKey: apiKey,
                    conversationHistory: history, commandExecutor: executor,
                    additionalSystemPrompt: systemPrompt.isEmpty ? nil : systemPrompt,
                    chatScope: scope.chatScope,
                    allowedToolNames: scope.taskPlan.allowedToolNames)
            }) {
                text = corrected
                executed += extra
            }
        }

        if !pageAnswerOnly, !Task.isCancelled, recorder?.isBudgetStop != true,
            AgentAnswerVerifier.claimsUnverifiedWork(answer: text, executed: executed)
        {
            onStatus?("Verifying the result…")
            recorder?.noteVerifier("answer_verifier.unverified_work")
            if let (verified, extra) = try? await TurnUserText.bind(history: history, query: query, {
                try await AIProviderService.shared.sendWithTools(
                    AgentAnswerVerifier.verificationPrompt(originalQuery: query, answer: text),
                    context: scope.userContext, provider: provider, apiKey: apiKey,
                    conversationHistory: history, commandExecutor: executor,
                    additionalSystemPrompt: systemPrompt.isEmpty ? nil : systemPrompt,
                    chatScope: scope.chatScope,
                    allowedToolNames: scope.taskPlan.allowedToolNames)
            }) {
                text = verified
                executed += extra
            }
        }

        // The user named the check themselves ("…and confirm it is gone"). Running it is not
        // optional politeness; it is the request.
        if !pageAnswerOnly, !Task.isCancelled, recorder?.isBudgetStop != true,
            AgentAnswerVerifier.explicitVerificationIsMissingOrMismatched(
                query: query, executed: executed)
        {
            onStatus?("Checking the requested criterion…")
            recorder?.noteVerifier("answer_verifier.explicit_verification")
            if let verification = await AgentAnswerVerifier.executeRequiredVerification(
                query: query, commandExecutor: executor)
            {
                text = verification.answer
                executed.append(verification.receipt)
            }
        }

        if !pageAnswerOnly, !Task.isCancelled, recorder?.isBudgetStop != true,
            AgentAnswerVerifier.explicitExecutionIsMissing(query: query, executed: executed)
        {
            onStatus?("Running the requested command…")
            recorder?.noteVerifier("answer_verifier.explicit_execution")
            if let repair = await AgentAnswerVerifier.executeMissingExplicitContract(
                query: query, executed: executed, commandExecutor: executor)
            {
                text = repair.answer
                executed += repair.additions
            }
        }

        // A separate reader, with no tools and no stake in the answer, asked whether the
        // answer is any good. Self-review by the model that wrote it is worth little; this
        // gate costs a call only on the requests where judgement is the deliverable.
        var evaluation: SubjectiveEvaluation?
        if !Task.isCancelled, FreshResultEvaluator.shouldEvaluate(query) {
            onStatus?("Reviewing result independently…")
            recorder?.noteVerifier("fresh_result_evaluator")
            evaluation = await FreshResultEvaluator.evaluate(
                request: query, result: text, evidence: executed,
                provider: provider, apiKey: apiKey)
        }

        return Outcome(
            text: text, executed: executed, mcpToolsRan: executorBuilder.mcpToolsRan,
            subjectiveEvaluation: evaluation)
    }
}
