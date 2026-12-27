import CoreGraphics
import Foundation
import Testing
@testable import Context_Dock

struct UIBugPacketTests {
    @Test func normalizedCandidatesPutsPrimaryFirstAndDeduplicates() {
        let candidates = UIBugPacket.normalizedCandidates(
            primaryFile: "Context-Dock/UI/Foo.swift",
            candidates: [
                "  Context-Dock/UI/Bar.swift  ",
                "Context-Dock/UI/Foo.swift",
                "",
                "Context-Dock/UI/Bar.swift",
                "Context-Dock/UI/Baz.swift",
            ]
        )

        #expect(candidates == [
            "Context-Dock/UI/Foo.swift",
            "Context-Dock/UI/Bar.swift",
            "Context-Dock/UI/Baz.swift",
        ])
    }

    @Test func markdownIncludesRequiredSectionsAndPartialLogDisclaimer() {
        let packet = UIBugPacket(
            inspectID: "generalChat.thread",
            ordinal: 2,
            sourceFile: "Context-Dock/UI/ChatView.swift",
            sourceLine: 42,
            enclosingType: "ChatView",
            sourceCandidates: [
                "Context-Dock/UI/ChatView.swift",
                "Context-Dock/UI/AIMessageViews.swift",
            ],
            measuredBounds: CGRect(x: 10, y: 20, width: 320, height: 180),
            expectedBounds: "height >= 240",
            isExactRegion: false,
            windowID: 7,
            stateSnapshot: [
                "windowVisible": "true",
                "depth": "3",
            ],
            logSlice: UIBugPacket.LogSlice(
                entries: ["[12:00:01.000] com.dorax: test entry"],
                windowSeconds: 10
            ),
            note: "Bottom message clipped",
            croppedPNG: Data([0x89, 0x50, 0x4E, 0x47]),
            fullWindowPNG: Data([0x89, 0x50, 0x4E, 0x47, 0x0D]),
            buildVersion: "1.0 (build 42)",
            branch: "feat/63-ui-bug-packet",
            commit: "7be68982",
            capturedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )

        let md = packet.markdown()
        #expect(md.contains("# DoraX UI bug packet"))
        #expect(md.contains("`generalChat.thread #2`"))
        #expect(md.contains("`Context-Dock/UI/ChatView.swift:42` (`ChatView`)"))
        #expect(md.contains("Nearest instrumented ancestor"))
        #expect(md.contains("Bottom message clipped"))
        #expect(md.contains("Measured: x=10, y=20, w=320, h=180 (window-root)"))
        #expect(md.contains("Expected: height >= 240"))
        #expect(md.contains("## Source candidates"))
        #expect(md.contains("`Context-Dock/UI/AIMessageViews.swift`"))
        #expect(md.contains("Cropped component: Captured (4 bytes PNG)"))
        #expect(md.contains("Full window: Captured (5 bytes PNG)"))
        #expect(md.contains("`depth`: 3"))
        #expect(md.contains("`windowVisible`: true"))
        #expect(md.contains("Recent log (last 10s — partial)"))
        #expect(md.contains("print() call sites are not captured"))
        #expect(md.contains("[12:00:01.000] com.dorax: test entry"))
        #expect(md.contains("Branch: `feat/63-ui-bug-packet`"))
        #expect(md.contains("Commit: `7be68982`"))
        #expect(!md.lowercased().contains("git blame"))

        let prompt = packet.repairPrompt()
        #expect(prompt.contains("UIBugPacket") == false)
        #expect(prompt.contains("partial by construction"))
        #expect(prompt.contains(md))
    }

    @Test func markdownHandlesMissingOptionalFieldsCleanly() {
        let packet = UIBugPacket(
            inspectID: "generalChat.input",
            sourceFile: "Context-Dock/UI/Input.swift",
            sourceLine: 10,
            enclosingType: "Input",
            measuredBounds: CGRect(x: 0, y: 0, width: 100, height: 40),
            windowID: 1
        )

        let md = packet.markdown()
        #expect(md.contains("`generalChat.input`"))
        #expect(md.contains("Expected: (not stated)"))
        #expect(md.contains("Cropped component: Not captured"))
        #expect(md.contains("Full window: Not captured"))
        #expect(md.contains("No OSLog entries captured in this window."))
        #expect(!md.contains("**Note:**"))
        #expect(!md.contains("Branch:"))
        #expect(!md.contains("Commit:"))
    }

    @MainActor
    @Test func diagnosticCaptureRecordsCapsAndClearsBugPackets() {
        let capture = DoraXDiagnosticCapture.shared
        capture.clear()
        defer { capture.clear() }

        #expect(!capture.hasCaptures)
        #expect(capture.latestBugPacket == nil)

        for i in 0..<12 {
            capture.recordBugPacket(
                UIBugPacket(
                    inspectID: "item.\(i)",
                    sourceFile: "Context-Dock/UI/Item.swift",
                    sourceLine: i,
                    enclosingType: "Item",
                    measuredBounds: .zero,
                    windowID: 1
                )
            )
        }

        #expect(capture.hasCaptures)
        #expect(capture.recentBugPackets.count == 10)
        #expect(capture.recentBugPackets.first?.inspectID == "item.2")
        #expect(capture.latestBugPacket?.inspectID == "item.11")

        capture.record(symptom: "Test failure", query: nil, scope: nil)
        #expect(capture.latest != nil)

        capture.clear()
        #expect(!capture.hasCaptures)
        #expect(capture.latest == nil)
        #expect(capture.latestBugPacket == nil)
    }
}
