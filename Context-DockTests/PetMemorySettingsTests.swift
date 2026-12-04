// PetMemorySettingsTests.swift
// Context-DockTests
//
// Acceptance tests for Issue #509: Pet memory Settings list, workspace fact
// per-record edit/delete, MarkdownMemoryStore fact deletion, and prompt +
// cached prefix invalidation after deletion.

import Foundation
import Testing

@testable import Context_Dock

@Suite("Issue #509 — Pet Memory Settings & Prompt Invalidation", .serialized)
struct PetMemorySettingsTests {

    private func makeIsolatedVault() -> (URL, AppPetMemoryController, MarkdownMemoryStore) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("PetMemorySettingsTest-\(UUID().uuidString)", isDirectory: true)
        let memoryStore = MarkdownMemoryStore(rootOverride: root)
        let petController = AppPetMemoryController(rootOverride: root)
        return (root, petController, memoryStore)
    }

    @Test("Combined Chat workspace memory supports per-record editWorkspaceFact and deleteWorkspaceFact")
    func workspaceFactEditAndDelete() {
        let (root, controller, _) = makeIsolatedVault()
        defer { try? FileManager.default.removeItem(at: root) }

        let finderPet = AppPetID.app(bundleID: "com.apple.finder")
        let mailPet = AppPetID.app(bundleID: "com.apple.mail")
        let workspaceID = "combined-finder-mail"

        let fact1 = PetMemoryRecord(
            id: "ws-fact-1",
            fact: "Invoices live in ~/Documents/Invoices",
            petID: finderPet,
            provenance: .combinedChatWriteback(workspaceID: workspaceID, receiptID: "rcpt-1")
        )
        let fact2 = PetMemoryRecord(
            id: "ws-fact-2",
            fact: "Send weekly summary to finance@example.com",
            petID: mailPet,
            provenance: .combinedChatWriteback(workspaceID: workspaceID, receiptID: "rcpt-2")
        )

        let memory = CombinedWorkspaceMemory(
            workspaceID: workspaceID,
            participantPetIDs: [finderPet, mailPet],
            taskSummary: "Monthly invoice reconciliation",
            verifiedFacts: [fact1, fact2]
        )
        controller.saveWorkspaceMemory(memory)

        // Edit fact1
        let edited = controller.editWorkspaceFact(
            id: "ws-fact-1",
            workspaceID: workspaceID,
            newFact: "Invoices live in ~/Documents/2026-Invoices"
        )
        #expect(edited)
        #expect(!controller.editWorkspaceFact(id: "ws-fact-1", workspaceID: workspaceID, newFact: "   "))
        #expect(!controller.editWorkspaceFact(id: "missing", workspaceID: workspaceID, newFact: "Anything"))

        let afterEdit = controller.loadWorkspaceMemory(workspaceID: workspaceID)
        #expect(afterEdit?.verifiedFacts.first(where: { $0.id == "ws-fact-1" })?.fact == "Invoices live in ~/Documents/2026-Invoices")

        // Delete fact2
        let deleted = controller.deleteWorkspaceFact(id: "ws-fact-2", workspaceID: workspaceID)
        #expect(deleted)
        #expect(!controller.deleteWorkspaceFact(id: "ws-fact-2", workspaceID: workspaceID))

        let afterDelete = controller.loadWorkspaceMemory(workspaceID: workspaceID)
        #expect(afterDelete?.verifiedFacts.count == 1)
        #expect(afterDelete?.verifiedFacts.first?.id == "ws-fact-1")
    }

    @Test("Deleted PetMemoryRecord is absent from the next built prompt and invalidates the cached prefix/blocks")
    func deletedPetMemoryAbsentFromNextPrompt() {
        let (root, controller, _) = makeIsolatedVault()
        defer { try? FileManager.default.removeItem(at: root) }

        let mailPet = AppPetID.app(bundleID: "com.apple.mail")
        let keptFact = "Always BCC archive@example.com"
        let deletedFact = "Use legacy signature v1"

        controller.saveRecord(
            PetMemoryRecord(id: "keep-1", fact: keptFact, petID: mailPet, provenance: .userExplicit(sourceApp: "Mail")),
            conversationKind: .appPet(mailPet)
        )
        controller.saveRecord(
            PetMemoryRecord(id: "del-1", fact: deletedFact, petID: mailPet, provenance: .userExplicit(sourceApp: "Mail")),
            conversationKind: .appPet(mailPet)
        )

        func buildAnthropicPromptAndBlocks() -> (prompt: String, blocks: [[String: Any]]) {
            let (memoryBlock, _) = controller.promptContextBlock(
                query: "draft email",
                scope: .app(bundleId: "com.apple.mail"),
                participants: .empty
            )
            var assembler = ScopedPromptAssembler()
            assembler.set(.sourceRule, "Answer using live context when available.")
            assembler.set(.identity, "You are the Mail App Pet.")
            assembler.set(.memory, memoryBlock)
            let prompt = assembler.assemble(for: .anthropic)
            let blocks = AnthropicPromptCache.systemBlocks(prompt) ?? []
            return (prompt, blocks)
        }

        let before = buildAnthropicPromptAndBlocks()
        #expect(before.prompt.contains(keptFact))
        #expect(before.prompt.contains(deletedFact))
        #expect(before.blocks.count == 2)
        let beforeCachedMemoryText = before.blocks.last?["text"] as? String ?? ""
        #expect(beforeCachedMemoryText.contains(deletedFact))

        // Delete the memory
        let removed = controller.deleteRecord(id: "del-1", for: mailPet)
        #expect(removed)

        let after = buildAnthropicPromptAndBlocks()
        #expect(after.prompt.contains(keptFact))
        #expect(!after.prompt.contains(deletedFact))
        let afterCachedMemoryText = after.blocks.last?["text"] as? String ?? ""
        #expect(!afterCachedMemoryText.contains(deletedFact))
        #expect(before.prompt != after.prompt)
        #expect(beforeCachedMemoryText != afterCachedMemoryText)
    }

    @Test("Deleted global MarkdownMemoryStore fact is absent from the next built prompt")
    func deletedMarkdownFactAbsentFromNextPrompt() {
        let (root, _, store) = makeIsolatedVault()
        defer { try? FileManager.default.removeItem(at: root) }

        let saved = store.remember(
            "Remember that I prefer concise bulleted answers",
            appBundleID: nil,
            conversationKind: .general
        )
        #expect(saved != nil)

        let factsBefore = store.loadGlobalFacts()
        #expect(factsBefore.count == 1)
        let target = factsBefore[0]
        #expect(target.fact.contains("concise bulleted answers"))

        var assemblerBefore = ScopedPromptAssembler()
        assemblerBefore.set(.identity, "You are Dora.")
        assemblerBefore.set(.memory, store.contextBlock(query: "concise bulleted answers", appBundleID: nil))
        let promptBefore = assemblerBefore.assemble(for: .anthropic)
        #expect(promptBefore.contains("concise bulleted answers"))

        let deleted = store.deleteFact(target)
        #expect(deleted)
        #expect(store.loadGlobalFacts().isEmpty)

        var assemblerAfter = ScopedPromptAssembler()
        assemblerAfter.set(.identity, "You are Dora.")
        assemblerAfter.set(.memory, store.contextBlock(query: "concise bulleted answers", appBundleID: nil))
        let promptAfter = assemblerAfter.assemble(for: .anthropic)
        #expect(!promptAfter.contains("concise bulleted answers"))
        #expect(promptBefore != promptAfter)
    }

    @Test("Group clear methods remove all records for a Pet, workspace, or global Markdown memory")
    func clearGroupMethodsRemoveAllFacts() {
        let (root, controller, store) = makeIsolatedVault()
        defer { try? FileManager.default.removeItem(at: root) }

        let mailPet = AppPetID.app(bundleID: "com.apple.mail")
        controller.saveRecord(
            PetMemoryRecord(id: "m1", fact: "Fact one", petID: mailPet, provenance: .userExplicit(sourceApp: "Mail")),
            conversationKind: .appPet(mailPet)
        )
        controller.saveRecord(
            PetMemoryRecord(id: "m2", fact: "Fact two", petID: mailPet, provenance: .userExplicit(sourceApp: "Mail")),
            conversationKind: .appPet(mailPet)
        )
        #expect(controller.loadRecords(for: mailPet).count == 2)
        #expect(controller.clearRecords(for: mailPet))
        #expect(controller.loadRecords(for: mailPet).isEmpty)

        let ws = CombinedWorkspaceMemory(
            workspaceID: "ws-clear",
            participantPetIDs: [mailPet],
            verifiedFacts: [
                PetMemoryRecord(id: "w1", fact: "WS fact", petID: mailPet, provenance: .combinedChatWriteback(workspaceID: "ws-clear", receiptID: nil))
            ]
        )
        controller.saveWorkspaceMemory(ws)
        #expect(controller.clearWorkspaceFacts(workspaceID: "ws-clear"))
        #expect(controller.loadWorkspaceMemory(workspaceID: "ws-clear")?.verifiedFacts.isEmpty == true)

        _ = store.remember("Remember that global fact one", appBundleID: nil, conversationKind: .general)
        _ = store.remember("Remember that global fact two", appBundleID: nil, conversationKind: .general)
        #expect(store.loadGlobalFacts().count == 2)
        #expect(store.clearGlobalFacts())
        #expect(store.loadGlobalFacts().isEmpty)
    }
}
