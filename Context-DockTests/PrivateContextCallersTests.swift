// Context-DockTests/PrivateContextCallersTests.swift
// Context-Dock
//
// Task #37 part 2c: the remaining direct callers, the saved flag, and the default flipped off.

import Foundation
import Testing

@testable import Context_Dock

@MainActor
@Suite(.serialized)
struct PrivateContextCallersTests {

    private func withSharing<T>(_ on: Bool, _ body: () async throws -> T) async rethrows -> T {
        let settings = AppSettings.shared
        let saved = settings.allowSelectedTextCloudSharing
        settings.allowSelectedTextCloudSharing = on
        defer { settings.allowSelectedTextCloudSharing = saved }
        return try await body()
    }

    // MARK: - Default

    @Test func sharingIsOffByDefault() {
        let key = "allowSelectedTextCloudSharing"
        let saved = UserDefaults.standard.object(forKey: key)
        UserDefaults.standard.removeObject(forKey: key)
        defer {
            if let saved { UserDefaults.standard.set(saved, forKey: key) }
        }
        #expect(AppSettings().allowSelectedTextCloudSharing == false)
    }

    // MARK: - Saved chat flag

    @Test func usedPrivateContextRoundTrips() throws {
        var message = AIChatMessage(role: .assistant, content: "answer")
        message.usedPrivateContext = true
        let data = try JSONEncoder().encode(StoredChatMessage(from: message))
        let back = try JSONDecoder().decode(StoredChatMessage.self, from: data)
        #expect(back.usedPrivateContext == true)
        #expect(back.toAIChatMessage().usedPrivateContext)
    }

    @Test func oldSavedChatsDecodeWithoutTheFlag() throws {
        let json = """
            {"role":"assistant","content":"hi","timestamp":0,"isError":false}
            """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        let stored = try decoder.decode(StoredChatMessage.self, from: Data(json.utf8))
        #expect(stored.usedPrivateContext == nil)
        #expect(stored.toAIChatMessage().usedPrivateContext == false)
    }

    @Test func unflaggedMessagesStoreNoFlag() {
        let stored = StoredChatMessage(from: AIChatMessage(role: .assistant, content: "x"))
        #expect(stored.usedPrivateContext == nil)
    }

    @Test func sideThreadSnippetOfAPrivateTurnIsDroppedForCloud() async {
        await withSharing(false) {
            let snippet = ChatMessage(
                role: .assistant, content: "Context from main thread: SECRET",
                usedPrivateContext: true)
            let history = [snippet, ChatMessage(role: .user, content: "and then?")]
            let fitted = ChatHistoryBudget.fit(history, provider: .anthropic)
            #expect(!fitted.contains { $0.content.contains("SECRET") })
        }
    }

    // MARK: - Typed context and free text

    @Test func typedContextIsRedactedForCloudWhenOff() async {
        await withSharing(false) {
            let ((a, b, c), withheld) = await PrivateContextPolicy.track {
                (
                    PrivateContextPolicy.redact(.textSelected("S"), for: .anthropic),
                    PrivateContextPolicy.redact(
                        .filesSelected([URL(fileURLWithPath: "/tmp/x")]), for: .anthropic),
                    PrivateContextPolicy.redact(.contactSelected("C"), for: .anthropic)
                )
            }
            #expect(a == .none && b == .none && c == .none)
            #expect(withheld)
            #expect(
                PrivateContextPolicy.redact(.url("https://a.b"), for: .anthropic)
                    == .url("https://a.b"))
            #expect(PrivateContextPolicy.redact(.textSelected("S"), for: .ollama) == .textSelected("S"))
        }
    }

    @Test func routerRemovesTypedSelectionBeforeRendering() async {
        await withSharing(false) {
            let request = AIRequest(text: "q", context: .textSelected("SECRET-TEXT"))
            #expect(AIProviderRouter.redacting(request, for: .anthropic).context == .none)
            #expect(
                AIProviderRouter.redacting(request, for: .onDevice).context
                    == .textSelected("SECRET-TEXT"))
        }
        await withSharing(true) {
            let request = AIRequest(text: "q", context: .textSelected("SECRET-TEXT"))
            #expect(
                AIProviderRouter.redacting(request, for: .anthropic).context
                    == .textSelected("SECRET-TEXT"))
        }
    }

    @Test func gatedTextIsEmptyForCloudWhenOff() async {
        await withSharing(false) {
            let (text, withheld) = await PrivateContextPolicy.track {
                PrivateContextPolicy.gated("tabs and pages", for: .openAI)
            }
            #expect(text.isEmpty)
            #expect(withheld)
            #expect(PrivateContextPolicy.gated("tabs", for: .ollama) == "tabs")
        }
        await withSharing(true) {
            #expect(PrivateContextPolicy.gated("tabs", for: .openAI) == "tabs")
        }
    }

    // MARK: - Callers

    @Test func resultExplanationKeepsAPrivateResultOffACloudModel() async {
        await withSharing(false) {
            let plan = AIActionPlan(
                capability: "calendar.list", input: [:], explanation: "list")
            let result = AICapabilityExecutionResult(success: true, output: "Dentist 9am")
            let (text, withheld) = await PrivateContextPolicy.track {
                await AIResultExplanationService.shared.explain(
                    plan: plan, result: result, context: .none, provider: .anthropic)
            }
            #expect(text == "Dentist 9am")
            #expect(withheld)
        }
    }

    @Test func privateAppsAreCalendarNotesMailBrowsersNotFinder() {
        for id in ["com.apple.iCal", "com.apple.Notes", "com.apple.mail", "com.apple.Safari",
            "com.apple.reminders", "com.apple.AddressBook", "com.apple.MobileSMS"]
        {
            #expect(PrivateContextPolicy.isPrivateApp(bundleId: id), "\(id)")
        }
        #expect(!PrivateContextPolicy.isPrivateApp(bundleId: "com.apple.finder"))
        #expect(!PrivateContextPolicy.isPrivateApp(bundleId: "com.apple.systempreferences"))
    }

    @Test func notesRemindersMessagesBrowserReadsAreWithheldFromCloud() async {
        await withSharing(false) {
            for id in ["notes.read", "notes.search", "reminders.list", "messages.recent",
                "browser.tabs", "browser.history", "clipboard.history"]
            {
                let gate = PrivateContextPolicy.toolGate(
                    toolName: "run_capability", arguments: ["capability_id": id],
                    provider: .anthropic)
                #expect(gate == PrivateContextPolicy.withheldToolResult, "\(id)")
            }
            for id in ["notes.create", "reminders.create", "messages.send", "browser.openURL"] {
                #expect(
                    PrivateContextPolicy.toolGate(
                        toolName: "run_capability", arguments: ["capability_id": id],
                        provider: .anthropic) == nil, "\(id) only writes")
            }
        }
    }

    @Test func textToolLoopOutputIsWithheldFromCloudWhenOff() async {
        await withSharing(false) {
            let out = PrivateContextPolicy.gatedInvocationOutput(
                "Dentist 9am", kind: .capability, capabilityID: "calendar.today",
                provider: .anthropic)
            #expect(out == PrivateContextPolicy.withheldToolResult)
            let terminal = PrivateContextPolicy.gatedInvocationOutput(
                "ls output", kind: .terminal, capabilityID: "", provider: .anthropic)
            #expect(terminal == "ls output")
            let local = PrivateContextPolicy.gatedInvocationOutput(
                "Dentist 9am", kind: .capability, capabilityID: "calendar.today",
                provider: .ollama)
            #expect(local == "Dentist 9am")
        }
    }
}
