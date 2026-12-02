// Context-DockTests/PrivateContextPolicyTests.swift
// Context-Dock
//
// Task #37 part 2a: private context stays on this Mac for a cloud model unless the user
// allowed it. A turn is never refused for this; the private parts are left out.

import Foundation
import Testing

@testable import Context_Dock

@MainActor
@Suite(.serialized)
struct PrivateContextPolicyTests {

    private static let secret = "TOP-SECRET-SELECTION-9431"
    private static let pageText = "TOP-SECRET-PAGE-TEXT-7782"

    /// Runs `body` with the cloud-sharing switch set, then puts the user's value back.
    private func withSharing<T>(_ on: Bool, _ body: () async throws -> T) async rethrows -> T {
        let settings = AppSettings.shared
        let saved = settings.allowSelectedTextCloudSharing
        settings.allowSelectedTextCloudSharing = on
        defer { settings.allowSelectedTextCloudSharing = saved }
        return try await body()
    }

    private func snapshot() -> ContextSnapshot {
        ContextSnapshot(
            frontmostApp: "Notes", bundleIdentifier: "com.apple.Notes",
            windowTitle: "Groceries", selectedText: Self.secret, selectedTextSource: "AX",
            selectedTextCharacterCount: Self.secret.count,
            selectedFiles: ["/Users/me/secret-file.txt"], currentDirectory: nil,
            browserContext: BrowserContextSnapshot(
                url: "https://example.com", title: "Example", cleanMarkdown: Self.pageText,
                headings: ["A heading"]),
            connectedBrowserContexts: [
                BrowserContextSnapshot(
                    url: "https://other.example", title: "Other", cleanMarkdown: Self.pageText)
            ],
            menuCapabilities: [], registeredCapabilities: [])
    }

    // MARK: - mayShare

    @Test func mayShareTruthTable() async {
        let cloud: [AIProvider] = [.anthropic, .openAI, .googleGemini, .claudeCode]
        let local: [AIProvider] = [.onDevice, .ollama]
        for on in [true, false] {
            await withSharing(on) {
                for provider in local {
                    #expect(PrivateContextPolicy.mayShare(with: provider), "\(provider) is local")
                }
                for provider in cloud {
                    #expect(
                        PrivateContextPolicy.mayShare(with: provider) == on,
                        "\(provider) with the switch \(on)")
                }
            }
        }
    }

    // MARK: - Gate 1: router

    @Test func routerRedactsLiveContextBeforeRenderingForCloudWhenOff() async {
        await withSharing(false) {
            var request = AIRequest(text: "summarise this", context: .none)
            request.liveContext = snapshot()
            let redacted = AIProviderRouter.redacting(request, for: .anthropic)
            let prompt = AIContextBuilder.shared.build(request: redacted)
            #expect(!prompt.contains(Self.secret))
            #expect(!prompt.contains(Self.pageText))
            #expect(!prompt.contains("secret-file.txt"))
            #expect(!prompt.contains("example.com"))
            #expect(!prompt.contains("A heading"))
            #expect(prompt.contains("Groceries"), "the window title is not private")
            #expect(redacted.liveContext?.selectedTextCharacterCount == 0)
        }
    }

    @Test func routerLeavesLiveContextForLocalAndForCloudWhenOn() async {
        var request = AIRequest(text: "summarise this", context: .none)
        request.liveContext = snapshot()
        await withSharing(false) {
            let local = AIProviderRouter.redacting(request, for: .ollama)
            #expect(AIContextBuilder.shared.build(request: local).contains(Self.secret))
        }
        await withSharing(true) {
            let cloud = AIProviderRouter.redacting(request, for: .anthropic)
            let prompt = AIContextBuilder.shared.build(request: cloud)
            #expect(prompt.contains(Self.secret))
            #expect(prompt.contains(Self.pageText))
        }
    }

    @Test func redactionMarksTheTurnWithheld() async {
        await withSharing(false) {
            let ((), withheld) = await PrivateContextPolicy.track {
                _ = PrivateContextPolicy.redact(snapshot(), for: .anthropic)
            }
            #expect(withheld)
            let ((), kept) = await PrivateContextPolicy.track {
                _ = PrivateContextPolicy.redact(snapshot(), for: .ollama)
            }
            #expect(!kept)
        }
    }

    // MARK: - Gate 2: buildContextPrompt

    @Test func buildContextPromptSkipsSelectedTextWhenNotShared() async {
        let service = AIProviderService.shared
        let ((withheldPrompt), withheld) = await PrivateContextPolicy.track {
            await service.buildContextPrompt(
                for: .textSelected(Self.secret), includePrivateContext: false)
        }
        #expect(!withheldPrompt.contains(Self.secret))
        #expect(withheld)
        let shared = await service.buildContextPrompt(
            for: .textSelected(Self.secret), includePrivateContext: true)
        #expect(shared.contains(Self.secret))
    }

    @Test func buildContextPromptSkipsSelectedFilesWhenNotShared() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("private-ctx-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("diary-entry.txt")
        try Self.secret.write(to: file, atomically: true, encoding: .utf8)
        let service = AIProviderService.shared
        let (prompt, withheld) = await PrivateContextPolicy.track {
            await service.buildContextPrompt(
                for: .filesSelected([file]), includePrivateContext: false)
        }
        #expect(!prompt.contains(Self.secret))
        #expect(!prompt.contains("diary-entry"))
        #expect(withheld)
        let shared = await service.buildContextPrompt(
            for: .filesSelected([file]), includePrivateContext: true)
        #expect(shared.contains("diary-entry"))
    }

    @Test func buildContextPromptKeepsTheURLButNotThePageText() async {
        let service = AIProviderService.shared
        let (prompt, withheld) = await PrivateContextPolicy.track {
            await service.buildContextPrompt(
                for: .url("https://example.com/a"), includePrivateContext: false)
        }
        #expect(prompt.contains("https://example.com/a"))
        #expect(!prompt.contains("Page Content"))
        #expect(withheld)
    }

    @Test func aURLContextCountsAsPrivateForTheApprovalPrompt() async {
        let assessment = AISafetyPolicy.shared.assess(
            message: "hi", context: .url("https://example.com"), provider: .anthropic)
        #expect(assessment.containsPrivateCloudData)
    }

    // MARK: - Gate 3: assembler and ResolvedContext

    private func assembler() -> ScopedPromptAssembler {
        var prompt = ScopedPromptAssembler()
        prompt.set(.sourceRule, "SOURCE-RULE")
        prompt.set(.selection, "SEL-\(Self.secret)")
        prompt.set(.browserPage, "PAGE-\(Self.pageText)")
        prompt.set(.folder, "FOLDER-LISTING")
        prompt.set(.liveAppData, "CALENDAR-EVENTS")
        prompt.set(.workspace, "MENU-FACTS")
        prompt.set(.attachments, "ATTACHED-BY-USER")
        return prompt
    }

    @Test func assemblerDropsPrivateSectionsForCloudWhenOff() async {
        await withSharing(false) {
            let (text, withheld) = await PrivateContextPolicy.track {
                assembler().assemble(for: .anthropic)
            }
            #expect(!text.contains(Self.secret))
            #expect(!text.contains(Self.pageText))
            #expect(!text.contains("FOLDER-LISTING"))
            #expect(!text.contains("CALENDAR-EVENTS"))
            #expect(text.contains("MENU-FACTS"), "menu structure is not private")
            #expect(text.contains("ATTACHED-BY-USER"), "attaching is consent")
            #expect(withheld)
        }
    }

    @Test func assemblerKeepsPrivateSectionsForLocalAndForCloudWhenOn() async {
        await withSharing(false) {
            let (text, withheld) = await PrivateContextPolicy.track {
                assembler().assemble(for: .ollama)
            }
            #expect(text.contains(Self.secret))
            #expect(text.contains("CALENDAR-EVENTS"))
            #expect(!withheld)
        }
        await withSharing(true) {
            let text = assembler().assemble(for: .anthropic)
            #expect(text.contains(Self.secret))
            #expect(text.contains(Self.pageText))
        }
    }

    @Test func resolvedContextWithoutPrivateSlotsKeepsTheAppFacts() async {
        var context = ResolvedContext(scope: .app(bundleId: "com.apple.Notes"), appName: "Notes", bundleId: "com.apple.Notes")
        context.slots = [
            .init(name: "window", value: "Groceries", source: "AX"),
            .init(name: "selection", value: Self.secret, source: "AX snapshot"),
            .init(name: "page", value: Self.pageText, source: "browser"),
            .init(name: "selected files", value: "/a/b.txt", source: "AX snapshot"),
            .init(name: "folder items", value: "3 items: a, b, c", source: "Finder scan"),
        ]
        context.gaps = [.init(name: "selection", reason: "nothing selected")]
        context.readability = ReadabilityFacts(
            appName: "Notes", bundleId: "com.apple.Notes", windowTitle: "Groceries",
            axTextCharacterCount: 50, missingPermissions: [])
        let (stripped, withheld) = await PrivateContextPolicy.track {
            context.withoutPrivateSlots()
        }
        let block = stripped.promptBlock()
        #expect(block.contains("Groceries"))
        #expect(!block.contains(Self.secret))
        #expect(!block.contains(Self.pageText))
        #expect(!block.contains("b.txt"))
        #expect(!block.contains("folder items"))
        #expect(stripped.readability?.axTextCharacterCount == 0)
        #expect(withheld)
    }

    // MARK: - Gate 4: Dock selection routing

    @Test func theDockRoutesALiveSelectionToTheSelectionSlotNotAttachments() async {
        let block = DockCore.liveSelectionPromptBlock(Self.secret)
        #expect(block?.contains(Self.secret) == true)
        #expect(DockCore.liveSelectionPromptBlock("   ") == nil)
        #expect(DockCore.liveSelectionPromptBlock(nil) == nil)

        var prompt = ScopedPromptAssembler()
        prompt.set(.selection, block)
        prompt.set(.attachments, "CAPTURED ON-SCREEN TEXT: explicit")
        await withSharing(false) {
            let cloud = prompt.assemble(for: .anthropic)
            #expect(!cloud.contains(Self.secret))
            #expect(cloud.contains("CAPTURED ON-SCREEN TEXT: explicit"), "explicit captures stay")
            let local = prompt.assemble(for: .ollama)
            #expect(local.contains(Self.secret))
        }
    }

    @Test func withheldNoteIsTheOwnersWording() {
        #expect(PrivateContextPolicy.withheldNote
            == "Your selection stayed on this Mac — turn on in Settings ▸ Privacy to share it.")
    }
}
