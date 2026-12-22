import AppKit
import Foundation
import Testing
@testable import Context_Dock

@Suite("Finder Selection Scope Service", .serialized)
struct FinderSelectionServiceTests {

    private final class StubFileManager: FileManager, @unchecked Sendable {
        let existingPaths: Set<String>
        let readablePaths: Set<String>

        init(existingPaths: Set<String>, readablePaths: Set<String>) {
            self.existingPaths = existingPaths
            self.readablePaths = readablePaths
            super.init()
        }

        override func fileExists(atPath path: String) -> Bool {
            existingPaths.contains(path)
        }

        override func isReadableFile(atPath path: String) -> Bool {
            readablePaths.contains(path)
        }
    }

    @Test("Single valid file passes with no error or warning")
    func singleValidFile() {
        let url = URL(fileURLWithPath: "/tmp/doc.txt").standardizedFileURL
        let fm = StubFileManager(existingPaths: [url.path], readablePaths: [url.path])

        let result = ServicesProvider.validateFinderSelection([url], fileManager: fm)

        #expect(result.validURLs == [url])
        #expect(result.errorMessage == nil)
        #expect(result.partialWarningMessage == nil)
    }

    @Test("Multi-file selection deduplicates while preserving order")
    func multiFileDeduplicates() {
        let first = URL(fileURLWithPath: "/tmp/a.txt").standardizedFileURL
        let second = URL(fileURLWithPath: "/tmp/b.pdf").standardizedFileURL
        let dup = URL(fileURLWithPath: "/tmp/./a.txt")
        let fm = StubFileManager(
            existingPaths: [first.path, second.path],
            readablePaths: [first.path, second.path]
        )

        let result = ServicesProvider.validateFinderSelection([first, second, dup], fileManager: fm)

        #expect(result.validURLs == [first, second])
        #expect(result.errorMessage == nil)
        #expect(result.partialWarningMessage == nil)
    }

    @Test("Only non-file URLs produce an explicit unsupported error")
    func nonFileURLsRejected() {
        let web = URL(string: "https://example.com/file.pdf")!
        let fm = StubFileManager(existingPaths: [], readablePaths: [])

        let result = ServicesProvider.validateFinderSelection([web], fileManager: fm)

        #expect(result.validURLs.isEmpty)
        #expect(result.nonFileCount == 1)
        #expect(result.errorMessage == "Only local Finder files and folders are supported.")
    }

    @Test("Missing files produce an explicit not-found error")
    func missingFileRejected() {
        let missing = URL(fileURLWithPath: "/tmp/nope.txt").standardizedFileURL
        let fm = StubFileManager(existingPaths: [], readablePaths: [])

        let result = ServicesProvider.validateFinderSelection([missing], fileManager: fm)

        #expect(result.validURLs.isEmpty)
        #expect(result.errorMessage == "\"nope.txt\" could not be found.")
    }

    @Test("Unreadable files produce an explicit permission-denied error")
    func unreadableFileRejected() {
        let locked = URL(fileURLWithPath: "/tmp/secret.txt").standardizedFileURL
        let fm = StubFileManager(existingPaths: [locked.path], readablePaths: [])

        let result = ServicesProvider.validateFinderSelection([locked], fileManager: fm)

        #expect(result.validURLs.isEmpty)
        #expect(result.errorMessage == "Permission denied reading \"secret.txt\".")
    }

    @Test("Mixed selection opens valid files and reports skipped counts")
    func mixedSelectionWarns() {
        let ok = URL(fileURLWithPath: "/tmp/ok.txt").standardizedFileURL
        let missing = URL(fileURLWithPath: "/tmp/missing.txt").standardizedFileURL
        let locked = URL(fileURLWithPath: "/tmp/locked.txt").standardizedFileURL
        let web = URL(string: "https://example.com")!
        let fm = StubFileManager(
            existingPaths: [ok.path, locked.path],
            readablePaths: [ok.path]
        )

        let result = ServicesProvider.validateFinderSelection([ok, missing, locked, web], fileManager: fm)

        #expect(result.validURLs == [ok])
        #expect(result.errorMessage == nil)
        #expect(result.partialWarningMessage == "Opened 1 item(s); skipped 1 unreadable, 1 missing, 1 unsupported.")
    }

    @Test("Service handler rejects empty pasteboard without opening Selection Scope")
    func serviceHandlerRejectsEmptyPasteboard() {
        let pasteboard = NSPasteboard(name: .init("FinderSelectionServiceTests.empty.\(UUID().uuidString)"))
        pasteboard.clearContents()

        let provider = ServicesProvider.shared
        let oldNotify = provider.notifyUser
        let oldPost = provider.postOpenWithFiles
        defer {
            provider.notifyUser = oldNotify
            provider.postOpenWithFiles = oldPost
            pasteboard.releaseGlobally()
        }

        var posted = false
        var errorString: NSString = ""
        provider.postOpenWithFiles = { _ in posted = true }
        provider.notifyUser = { _, _ in }

        provider.openFinderSelectionInScope(pasteboard, userData: "", error: &errorString)

        #expect(!posted)
        #expect((errorString as String) == "No readable Finder files were selected.")
    }

    @Test("Service handler posts valid Finder file URLs from pasteboard")
    @MainActor
    func serviceHandlerPostsValidFile() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("FinderServiceTest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let tempFile = tempDir.appendingPathComponent("sample.txt")
        try "hello".write(to: tempFile, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let pasteboard = NSPasteboard(name: .init("FinderSelectionServiceTests.valid.\(UUID().uuidString)"))
        pasteboard.clearContents()
        pasteboard.writeObjects([tempFile as NSURL])

        let provider = ServicesProvider.shared
        let oldNotify = provider.notifyUser
        let oldPost = provider.postOpenWithFiles
        defer {
            provider.notifyUser = oldNotify
            provider.postOpenWithFiles = oldPost
            pasteboard.releaseGlobally()
        }

        var receivedURLs: [URL] = []
        var errorString: NSString = ""
        provider.postOpenWithFiles = { urls in receivedURLs = urls }
        provider.notifyUser = { _, _ in }

        provider.openFinderSelectionInScope(pasteboard, userData: "", error: &errorString)
        for _ in 0..<50 where receivedURLs.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }

        #expect((errorString as String).isEmpty)
        #expect(receivedURLs == [tempFile.standardizedFileURL])
    }

    @Test("readFinderFileURLs reads legacy NSFilenamesPboardType arrays")
    func readsFilenamesPasteboardType() {
        let pasteboard = NSPasteboard(name: .init("FinderSelectionServiceTests.filenames.\(UUID().uuidString)"))
        pasteboard.clearContents()
        let filenamesType = NSPasteboard.PasteboardType("NSFilenamesPboardType")
        pasteboard.declareTypes([filenamesType], owner: nil)
        pasteboard.setPropertyList(["/tmp/one.txt", "/tmp/two.pdf"], forType: filenamesType)
        defer { pasteboard.releaseGlobally() }

        let urls = ServicesProvider.readFinderFileURLs(from: pasteboard)

        #expect(urls.map(\.path) == ["/tmp/one.txt", "/tmp/two.pdf"])
    }

    @Test("Legacy Finder paths preserve significant whitespace and reject blank entries")
    func preservesLegacyFinderFilenameWhitespace() {
        let paths = ["/tmp/report.txt ", "/tmp/report.txt", "/tmp/report.txt\n", "", " \t\n"]

        let urls = ServicesProvider.decodeLegacyFinderPaths(paths)

        #expect(urls.map(\.path) == Array(paths.prefix(3)))
    }

    @Test("showCentredSelection ignores empty files and whitespace text")
    @MainActor
    func showCentredSelectionIgnoresEmptyInput() {
        let controller = CornerDockController.shared
        let wasVisible = controller.selection.phase.isVisible

        controller.showCentredSelection(files: [], text: "   \n  ")

        #expect(controller.selection.phase.isVisible == wasVisible)
    }
}
