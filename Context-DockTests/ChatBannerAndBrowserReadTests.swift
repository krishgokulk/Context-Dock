import Foundation
import Testing

@testable import Context_Dock

@MainActor
@Suite("ChatBannerAndBrowserReadTests")
struct ChatBannerAndBrowserReadTests {

    @Test func sanitizerStripsClaudeMemHeadsUpBannerWhileKeepingRealAnswer() {
        let dirty = """
        > Heads up (claude-mem): Memory saving is currently unavailable — "Your organization has disabled Claude subscription access for Claude Code". Set ANTHROPIC_API_KEY in ~/.claude-mem/.env or ask your organization admin to enable subscription access.

        You have 5 tabs open in Safari:

        - GitHub
        """
        let cleaned = ChatAnswerSanitizer.clean(dirty)
        #expect(!cleaned.contains("claude-mem"))
        #expect(!cleaned.contains("ANTHROPIC_API_KEY"))
        #expect(cleaned.hasPrefix("You have 5 tabs open in Safari:"))
        #expect(cleaned.contains("- GitHub"))
    }

    @Test func antigravitySubscriptionAnswerStripsClaudeMemBanner() throws {
        let lines = [
            #"{"event":"step_update","step_update":{"step_type":"agent_response","text_delta":"> Heads up (claude-mem): Memory saving is currently unavailable.\n\nHello!"}}"#,
            #"{"event":"result","result":{"status":"SUCCESS","response":"> Heads up (claude-mem): Memory saving is currently unavailable — Set ANTHROPIC_API_KEY in ~/.claude-mem/.env.\n\nHello!"}}"#,
        ].joined(separator: "\n")
        let answer = try AntigravityCLIService.subscriptionAnswer(transcript: lines, status: 0)
        #expect(answer == "Hello!")
    }

    @Test func mentionedFilesExcludesDotfilesAndClaudeMemEnv() throws {
        let fm = FileManager.default
        let claudeMemDir = fm.homeDirectoryForCurrentUser.appendingPathComponent(".claude-mem", isDirectory: true)
        let fakeEnv = claudeMemDir.appendingPathComponent(".env")
        // Verify URL filter directly regardless of whether ~/.claude-mem/.env exists on this host.
        #expect(!AppScopedChatService.shouldSurfaceMentionedFile(fakeEnv))
        #expect(!AppScopedChatService.shouldSurfaceMentionedFile(URL(fileURLWithPath: "/tmp/.env.local")))
        #expect(!AppScopedChatService.shouldSurfaceMentionedFile(URL(fileURLWithPath: "/Users/test/.ssh/id_ed25519")))
        #expect(AppScopedChatService.shouldSurfaceMentionedFile(URL(fileURLWithPath: "/Users/test/Documents/report.pdf")))

        let cachesDir = fm.urls(for: .cachesDirectory, in: .userDomainMask).first!
            .appendingPathComponent("context-dock-mention-test-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: cachesDir, withIntermediateDirectories: true)
        let tempDoc = cachesDir.appendingPathComponent("report.txt")
        let tempEnv = cachesDir.appendingPathComponent(".env")
        try "ok".write(to: tempDoc, atomically: true, encoding: .utf8)
        try "SECRET=1".write(to: tempEnv, atomically: true, encoding: .utf8)
        defer { try? fm.removeItem(at: cachesDir) }
        let text = "Check \(tempEnv.path) and \(tempDoc.path)."
        let extracted = AppScopedChatService.mentionedFiles(in: text)
        #expect(extracted == [tempDoc])
    }

    @Test func safariTabCountPhrasesMatchLocalBrowserLibraryFastPath() {
        #expect(DockCore.isBrowserLibraryReadPhrase("how many tabs are opened in safari?"))
        #expect(DockCore.isBrowserLibraryReadPhrase("how many tabs are open in safari?"))
        #expect(DockCore.isBrowserLibraryReadPhrase("show my browser history"))
        #expect(!DockCore.isBrowserLibraryReadPhrase("what does the browser_console_messages tool return?"))
    }
}
