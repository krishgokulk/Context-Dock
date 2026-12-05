// TurnDriverReplayTests.swift
// Context-DockTests
//
// #508 — regression cases that run today's harness through `TurnDriver`, so a prompt,
// routing or dispatch change that brings a fixed bug back fails here. Each case names the
// bug it guards. Rule from now on: every routing or tool bug gets a case here that fails on
// the commit before its fix.
//
// Spec: docs/superpowers/specs/2026-12-01-agent-harness-hardening.md §4.5.

import Foundation
import Testing

@testable import Context_Dock

@MainActor
@Suite("TurnDriverReplayTests")
struct TurnDriverReplayTests {

    // MARK: - #357: a read-only question must not press a menu

    /// The tab count is answered by the local tab reader before any provider sees the
    /// question, so no menu tool can be reached at all.
    @Test func tabCountQuestionIsReadLocallyBeforeAnyModel() async {
        let outcome = await TurnDriver().run(query: "how many tabs are opened?", rounds: [[]])
        #expect(outcome.preModelRoute == .browserLibrary)
    }

    /// #357's own question where it reaches the provider: an App Pet that is not a browser,
    /// or a browser turn with a selection or attachment, skips the local tab answer.
    @Test func tabCountQuestionThatReachesTheModelIsOfferedNoMenuPress() async {
        let outcome = await TurnDriver().run(
            query: "how many tabs are opened?", checksPreModelRoutes: false, rounds: [[]])
        #expect(outcome.focusByRound == [.answer])
        #expect(outcome.offered.isEmpty)
        #expect(!outcome.listed.contains("run_menu_command"))
        #expect(!outcome.listed.contains("operate_app"))
    }

    /// A question that does reach the provider (the shape #357 took on the CLI path).
    private let windowQuestion = "how many windows are open in Safari?"

    @Test func aQuestionThatReachesTheModelIsOfferedNoActionTool() async {
        let outcome = await TurnDriver().run(query: windowQuestion, rounds: [[]])
        #expect(outcome.preModelRoute == nil)
        #expect(outcome.focusByRound == [.answer], "a pure question starts in the answer round")
        #expect(outcome.offered.isEmpty)
        for action in ["run_menu_command", "operate_app", "run_command", "send_keys", "window_control"] {
            #expect(!outcome.listed.contains(action), "\(action) listed for a question")
        }
    }

    /// #504: a question turn refuses any change-making tool when called in `dispatch`,
    /// not only when building the listed schema set.
    @Test func aQuestionRefusesAMenuPressThatIsCalledAnyway() async {
        let outcome = await TurnDriver().run(
            query: windowQuestion,
            rounds: [[DriverCall(name: "run_menu_command", arguments: ["path": "Window ▸ Merge All Windows"])]])
        #expect(outcome.preModelRoute == nil, "the call must reach dispatch for this check to mean anything")
        #expect(outcome.refused == ["run_menu_command"])
        #expect(outcome.ran.isEmpty)
    }

    // MARK: - #235: a question about a tool name is not a browser-history read

    @Test func toolNameQuestionGoesToTheModelNotBrowserHistory() async {
        let outcome = await TurnDriver().run(
            query: "what does the browser_console_messages tool return?", rounds: [[]])
        #expect(outcome.preModelRoute == nil)
    }

    @Test func browsingHistoryQuestionStillReadsLocalHistory() async {
        let outcome = await TurnDriver().run(query: "show my browsing history", rounds: [[]])
        #expect(outcome.preModelRoute == .browserLibrary)
    }

    // MARK: - #188: "run curl" is a shell command, not a chat-history lookup

    @Test func onDeviceRunCurlIsRefusedBeforeTheModel() async {
        let outcome = await TurnDriver().run(
            query: "run curl https://httpbin.org/get", provider: .onDevice, rounds: [[]])
        #expect(outcome.preModelRoute == .onDeviceShellRefusal)
    }

    /// The spec's "no app_chat_history" check can't be made from the tool list:
    /// `app_chat_history` is a prose-protocol directive (`AIOrchestrationModels.swift`), not a
    /// registered tool. What the harness controls is that the turn is an action and is
    /// offered the shell tool, so a model has the right route.
    @Test func apiRunCurlIsAnActionTurnWithTheShellTool() async {
        let outcome = await TurnDriver().run(
            query: "run curl https://httpbin.org/get", rounds: [[]])
        #expect(outcome.preModelRoute == nil)
        #expect(outcome.focusByRound == [.inspect], "an action starts by looking, not answering")
        #expect(outcome.listed.contains("run_command"))
    }

    // MARK: - Window verbs keep their tools (the reason toolsAvailable consults isActionRequest)

    @Test func windowVerbIsAnActionAndKeepsItsTools() async {
        let outcome = await TurnDriver().run(query: "minimise the current window", rounds: [[]])
        #expect(outcome.focusByRound == [.inspect])
        #expect(outcome.listed.contains("window_control"))
    }

    // MARK: - #506: whole-word intent checks and route_source in the trace

    @Test func browsertabsToolQuestionDoesNotTripBrowserLibraryOrActionIntent() async {
        let outcome = await TurnDriver().run(
            query: "what is the browsertabs tool", rounds: [[]])
        #expect(outcome.preModelRoute == nil)
        #expect(outcome.focusByRound == [.answer])
        #expect(outcome.offered.isEmpty)
        #expect(!outcome.listed.contains("run_menu_command"))
    }

    @Test func singleWordIntentChecksMatchWholeWordsOnly() {
        #expect(DataLane.words(in: "to \"Mom\" dm is do") == ["to", "mom", "dm", "is", "do"])

        #expect(!ChatRouteResolver.isActionRequest("what is the browsertabs tool"))
        #expect(!ChatRouteResolver.isActionRequest("opening hours"))
        #expect(!ChatRouteResolver.isActionRequest("running late"))
        #expect(!ChatRouteResolver.isActionRequest("closed captions"))
        #expect(ChatRouteResolver.isActionRequest("minimise the current window"))
        #expect(ChatRouteResolver.isActionRequest("to \"Mom\" \"hi\""))
        #expect(ChatRouteResolver.isActionRequest("turn on dark mode"))

        #expect(GeneralAIActionResolver.shared.asksOnly("what is the browsertabs tool"))
        #expect(!GeneralAIActionResolver.shared.looksReadOnly("whatever happened"))
        #expect(!GeneralAIActionResolver.shared.looksExecutable("opening hours"))
    }

    @Test func turnTraceRecordsRouteSourceRuleAndModel() throws {
        let recorder = TurnRecorder(provider: "anthropic", sink: DoraXTurnLog.standard)
        recorder.noteRouteSource(.rule)
        let ruleLine = try #require(TurnRecorder.line(for: recorder.trace))
        #expect(ruleLine.contains("\"dorax.route_source\":\"rule\""))
        #expect(TurnTraceReport.traces(inLog: ruleLine).first?.routeSource == .rule)

        recorder.noteRouteSource(.model)
        let modelLine = try #require(TurnRecorder.line(for: recorder.trace))
        #expect(modelLine.contains("\"dorax.route_source\":\"model\""))
        #expect(TurnTraceReport.traces(inLog: modelLine).first?.routeSource == .model)
    }

    // MARK: - The driver itself

    @Test func anActionTurnRunsAnOfferedReadThenMovesToTheActRound() async {
        let outcome = await TurnDriver().run(
            query: "minimise the current window",
            rounds: [[DriverCall(name: "find_capability", arguments: ["query": "minimise"])], []])
        #expect(outcome.ran == ["find_capability"])
        #expect(outcome.focusByRound == [.inspect, .act])
    }

    // MARK: - #504: TurnEffect.decide and dispatch enforcement across shapes

    @Test func minimiseWindowIsWriteAndDispatchAllowsAction() async {
        #expect(TurnEffect.decide("minimise the current window") == .write)
        let outcome = await TurnDriver().run(
            query: "minimise the current window",
            rounds: [[DriverCall(name: "window_control", arguments: ["action": "minimize"])]])
        #expect(outcome.listed.contains("window_control"))
        #expect(outcome.ran == ["window_control"])
        #expect(outcome.refused.isEmpty)
    }

    @Test func bareConfirmationIsWriteAndDispatchAllowsAction() async {
        #expect(TurnEffect.decide("yes, do it") == .write)
        let outcome = await TurnDriver().run(
            query: "yes, do it",
            rounds: [[DriverCall(name: "run_menu_command", arguments: ["app": "Safari", "path": "Window ▸ Minimize"])]])
        #expect(outcome.listed.contains("run_menu_command"))
        #expect(outcome.ran == ["run_menu_command"])
        #expect(outcome.refused.isEmpty)
    }

    @Test func questionAboutFileIsReadAndRefusesChangeToolsInDispatch() async {
        #expect(TurnEffect.decide("what is in report.docx") == .read)
        let outcome = await TurnDriver().run(
            query: "what is in report.docx",
            rounds: [[
                DriverCall(name: "read_file", arguments: ["path": "report.docx"]),
                DriverCall(name: "write_output_file", arguments: ["name": "out", "format": "txt", "content": "x"]),
                DriverCall(name: "run_menu_command", arguments: ["path": "File ▸ Save"]),
            ]])
        #expect(outcome.ran == ["read_file"])
        #expect(outcome.refused == ["write_output_file", "run_menu_command"])
    }

    @Test func readOnlySurfaceRefusesWriteEvenForActionCommand() async {
        let outcome = await TurnDriver().run(
            query: "minimise the current window",
            surfaceReadsOnly: true,
            rounds: [[DriverCall(name: "window_control", arguments: ["action": "minimize"])]])
        #expect(!outcome.listed.contains("window_control"))
        #expect(outcome.refused == ["window_control"])
        #expect(outcome.ran.isEmpty)
    }

    // MARK: - Substring-trap classifiers (#506 follow-up)

    @Test func substringTrapsDoNotMisfireIntoDataRouterTimerOrTaskPlan() {
        #expect(ReadOnlyDataRouter.domain(for: "academy notes") == nil)
        #expect(ReadOnlyDataRouter.domain(for: "target email") == nil)
        #expect(DockCore.parseOnDeviceTimerSeconds("what does alarmist mean in 5 seconds?") == nil)

        let curlPlan = FrontmostAppTaskPlan.make(
            query: "what is curl?", bundleId: "com.apple.Safari", appName: "Safari")
        #expect(!curlPlan.allowedToolNames.contains("read_page"))
        #expect(!curlPlan.allowedToolNames.contains("read_url"))
    }

    @Test func substringTrapQuestionRunsWithAnswerFocusAndRefusesWrites() async {
        let outcome = await TurnDriver().run(
            query: "what does alarmist mean in 5 seconds?",
            rounds: [[DriverCall(name: "window_control", arguments: ["action": "minimize"])]])
        #expect(outcome.preModelRoute == nil)
        #expect(outcome.focusByRound == [.answer])
        #expect(!outcome.listed.contains("window_control"))
        #expect(outcome.refused == ["window_control"])
    }
}
