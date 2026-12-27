// UIBugPacket.swift
// Context-Dock
//
// Second capture kind alongside DoraXDiagnosticReport: packages visual/layout evidence
// from Developer Inspect Mode (P2) into a repairable markdown packet for DiagnosticsPanel.
//
// In memory only, assembled on explicit [Capture Bug] click (never on hover).
// Deliberately excludes git blame / recent-commit evidence: multiple agent sessions edit
// this tree concurrently, so commit recency records unrelated edits rather than causation.

import AppKit
import CoreGraphics
import Foundation

struct UIBugPacket: Identifiable, Sendable {
    struct LogSlice: Equatable, Sendable {
        let entries: [String]
        let windowSeconds: TimeInterval
        let note: String

        static let defaultPartialNote =
            "Partial log: OSLogStore captures OSLog entries from this process only; print() call sites are not captured."

        init(
            entries: [String],
            windowSeconds: TimeInterval = 10,
            note: String = LogSlice.defaultPartialNote
        ) {
            self.entries = entries
            self.windowSeconds = windowSeconds
            self.note = note
        }
    }

    let id: UUID
    let inspectID: String
    let ordinal: Int?
    let sourceFile: String
    let sourceLine: Int
    let enclosingType: String
    /// Ranked candidate files. Named `sourceCandidates` rather than `relatedFiles` so
    /// the ranking's uncertainty stays visible at every call site.
    let sourceCandidates: [String]
    let measuredBounds: CGRect
    let expectedBounds: String?
    let isExactRegion: Bool
    let windowID: Int
    let stateSnapshot: [String: String]
    let logSlice: LogSlice
    let note: String
    let croppedPNG: Data?
    let fullWindowPNG: Data?
    let buildVersion: String
    let branch: String?
    let commit: String?
    let capturedAt: Date

    init(
        id: UUID = UUID(),
        inspectID: String,
        ordinal: Int? = nil,
        sourceFile: String,
        sourceLine: Int,
        enclosingType: String,
        sourceCandidates: [String]? = nil,
        measuredBounds: CGRect,
        expectedBounds: String? = nil,
        isExactRegion: Bool = true,
        windowID: Int,
        stateSnapshot: [String: String] = [:],
        logSlice: LogSlice = LogSlice(entries: []),
        note: String = "",
        croppedPNG: Data? = nil,
        fullWindowPNG: Data? = nil,
        buildVersion: String = UIBugPacket.currentBuildVersion(),
        branch: String? = nil,
        commit: String? = nil,
        capturedAt: Date = Date()
    ) {
        self.id = id
        self.inspectID = inspectID
        self.ordinal = ordinal
        self.sourceFile = sourceFile
        self.sourceLine = sourceLine
        self.enclosingType = enclosingType
        self.sourceCandidates = Self.normalizedCandidates(
            primaryFile: sourceFile,
            candidates: sourceCandidates ?? [sourceFile]
        )
        self.measuredBounds = measuredBounds
        let trimmedExpected = expectedBounds?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.expectedBounds = (trimmedExpected?.isEmpty == false) ? trimmedExpected : nil
        self.isExactRegion = isExactRegion
        self.windowID = windowID
        self.stateSnapshot = stateSnapshot
        self.logSlice = logSlice
        self.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        self.croppedPNG = croppedPNG
        self.fullWindowPNG = fullWindowPNG
        self.buildVersion = buildVersion
        self.branch = branch
        self.commit = commit
        self.capturedAt = capturedAt
    }

    var displayIdentifier: String {
        ordinal.map { "\(inspectID) #\($0)" } ?? inspectID
    }

    // MARK: - Candidate ranking

    /// Ensures the primary `#fileID` is first, deduplicated, preserving caller rank order.
    static func normalizedCandidates(primaryFile: String, candidates: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for candidate in [primaryFile] + candidates {
            let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { continue }
            result.append(trimmed)
        }
        return result
    }

    // MARK: - Rendering

    func markdown() -> String {
        var out = ["# DoraX UI bug packet", ""]
        out.append("**Component:** `\(displayIdentifier)`")
        out.append("**Captured:** \(Self.timestamp(capturedAt))")
        out.append("**Source:** `\(sourceFile):\(sourceLine)` (`\(enclosingType)`)")
        out.append("**Precision:** \(isExactRegion ? "Exact instrumented region" : "Nearest instrumented ancestor")")
        out.append("**Window:** `\(windowID)`")
        if !note.isEmpty {
            out.append("**Note:** \(note)")
        }
        out.append("")

        out.append(contentsOf: section("Bounds", boundsLines()))
        out.append(contentsOf: section("Source candidates", sourceCandidates.map { "`\($0)`" }))
        out.append(contentsOf: section("Screenshots", screenshotLines()))
        if !stateSnapshot.isEmpty {
            let stateLines = stateSnapshot.keys.sorted().map { key in
                "`\(key)`: \(stateSnapshot[key] ?? "")"
            }
            out.append(contentsOf: section("State snapshot", stateLines))
        }
        out.append(contentsOf: logSection())
        out.append(contentsOf: section("Build", buildLines()))
        return out.joined(separator: "\n")
    }

    private func boundsLines() -> [String] {
        let measured = String(
            format: "Measured: x=%.0f, y=%.0f, w=%.0f, h=%.0f (window-root)",
            measuredBounds.minX, measuredBounds.minY, measuredBounds.width, measuredBounds.height
        )
        var lines = [measured]
        if let expectedBounds {
            lines.append("Expected: \(expectedBounds)")
        } else {
            lines.append("Expected: (not stated)")
        }
        return lines
    }

    private func screenshotLines() -> [String] {
        let cropped = croppedPNG.map { "Captured (\($0.count) bytes PNG)" } ?? "Not captured"
        let full = fullWindowPNG.map { "Captured (\($0.count) bytes PNG)" } ?? "Not captured"
        return [
            "Cropped component: \(cropped)",
            "Full window: \(full)",
        ]
    }

    private func logSection() -> [String] {
        var lines = [
            "## Recent log (last \(Int(logSlice.windowSeconds))s — partial)",
            "",
            "> \(logSlice.note)",
            "",
        ]
        if logSlice.entries.isEmpty {
            lines.append("- No OSLog entries captured in this window.")
        } else {
            for entry in logSlice.entries {
                lines.append("- `\(entry)`")
            }
        }
        lines.append("")
        return lines
    }

    private func buildLines() -> [String] {
        var lines = [
            "Version: \(buildVersion)",
            "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)",
        ]
        if let branch, !branch.isEmpty {
            lines.append("Branch: `\(branch)`")
        }
        if let commit, !commit.isEmpty {
            lines.append("Commit: `\(commit)`")
        }
        return lines
    }

    private func section(_ title: String, _ lines: [String]) -> [String] {
        guard !lines.isEmpty else { return [] }
        return ["## \(title)", ""] + lines.map { "- \($0)" } + [""]
    }

    private static func timestamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.string(from: date)
    }

    static func currentBuildVersion() -> String {
        let info = Bundle.main.infoDictionary ?? [:]
        let short = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? "?"
        return "\(short) (build \(build))"
    }

    // MARK: - Destinations

    @MainActor
    @discardableResult
    func copyToPasteboard() -> String {
        let text = markdown()
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        return text
    }

    func repairPrompt() -> String {
        """
        A DoraX developer captured the UI bug packet below with Inspect Mode.
        Find the cause in this repository and fix it.

        \(markdown())

        Work from the evidence above (bounds, state snapshot, and ranked source candidates)
        rather than guessing, and note that the log slice is partial by construction.
        """
    }
}
