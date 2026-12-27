#if DEBUG
import AppKit
import Foundation
import OSLog

/// Assembles a `UIBugPacket` on explicit `[Capture Bug]` click (never on hover).
@MainActor
enum UIBugPacketBuilder {
    static func capture(
        registration: InspectRegistration,
        ordinal: Int?,
        isExactRegion: Bool,
        note: String,
        expectedBounds: String?,
        window: NSWindow?,
        rootView: NSView?,
        logWindowSeconds: TimeInterval = 10,
        maxLogEntries: Int = 40
    ) -> UIBugPacket {
        let (fullPNG, croppedPNG) = captureScreenshots(
            window: window,
            rootView: rootView,
            frameInWindowRoot: registration.frameInWindowRoot
        )
        let logSlice = collectRecentOSLog(
            windowSeconds: logWindowSeconds,
            maxEntries: maxLogEntries
        )
        let info = Bundle.main.infoDictionary ?? [:]
        let stateSnapshot = buildStateSnapshot(registration: registration, window: window)

        return UIBugPacket(
            inspectID: registration.key.id.rawValue,
            ordinal: ordinal,
            sourceFile: registration.source.file,
            sourceLine: registration.source.line,
            enclosingType: registration.source.type,
            sourceCandidates: [registration.source.file],
            measuredBounds: registration.frameInWindowRoot,
            expectedBounds: expectedBounds,
            isExactRegion: isExactRegion,
            windowID: registration.key.windowID.rawValue,
            stateSnapshot: stateSnapshot,
            logSlice: logSlice,
            note: note,
            croppedPNG: croppedPNG,
            fullWindowPNG: fullPNG,
            buildVersion: UIBugPacket.currentBuildVersion(),
            branch: info["DoraXBuildBranch"] as? String,
            commit: info["DoraXBuildCommit"] as? String
        )
    }

    private static func buildStateSnapshot(
        registration: InspectRegistration,
        window: NSWindow?
    ) -> [String: String] {
        var snapshot: [String: String] = [
            "depth": "\(registration.depth)",
            "instanceToken": String(registration.key.instanceToken.uuidString.prefix(8)),
        ]
        if let window {
            snapshot["windowVisible"] = "\(window.isVisible)"
            snapshot["windowKey"] = "\(window.isKeyWindow)"
            snapshot["windowFrame"] = String(
                format: "x=%.0f y=%.0f w=%.0f h=%.0f",
                window.frame.minX, window.frame.minY, window.frame.width, window.frame.height
            )
            snapshot["backingScaleFactor"] = String(format: "%.1f", window.backingScaleFactor)
        }
        return snapshot
    }

    private static func captureScreenshots(
        window: NSWindow?,
        rootView: NSView?,
        frameInWindowRoot: CGRect
    ) -> (fullWindow: Data?, cropped: Data?) {
        guard let rootView = rootView ?? window?.contentView else { return (nil, nil) }
        let bounds = rootView.bounds
        guard bounds.width > 0, bounds.height > 0,
              let fullRep = rootView.bitmapImageRepForCachingDisplay(in: bounds) else {
            return (nil, nil)
        }
        rootView.cacheDisplay(in: bounds, to: fullRep)
        let fullPNG = fullRep.representation(using: .png, properties: [:])

        let clampedCrop = frameInWindowRoot.intersection(bounds).integral
        var croppedPNG: Data?
        if !clampedCrop.isNull, clampedCrop.width > 0, clampedCrop.height > 0,
           let cropRep = rootView.bitmapImageRepForCachingDisplay(in: clampedCrop) {
            rootView.cacheDisplay(in: clampedCrop, to: cropRep)
            croppedPNG = cropRep.representation(using: .png, properties: [:])
        }
        return (fullPNG, croppedPNG)
    }

    static func collectRecentOSLog(
        windowSeconds: TimeInterval = 10,
        maxEntries: Int = 40
    ) -> UIBugPacket.LogSlice {
        do {
            let store = try OSLogStore(scope: .currentProcessIdentifier)
            let start = Date().addingTimeInterval(-windowSeconds)
            let position = store.position(date: start)
            let predicate = NSPredicate(format: "date >= %@", start as NSDate)
            let rawEntries = try store.getEntries(at: position, matching: predicate)
            let formatter = DateFormatter()
            formatter.dateFormat = "HH:mm:ss.SSS"

            var lines: [String] = []
            for entry in rawEntries {
                guard let log = entry as? OSLogEntryLog, log.date >= start else { continue }
                let ts = formatter.string(from: log.date)
                let message = log.composedMessage.replacingOccurrences(of: "\n", with: " ")
                lines.append("[\(ts)] \(log.subsystem): \(message)")
            }
            if lines.count > maxEntries {
                lines = Array(lines.suffix(maxEntries))
            }
            return UIBugPacket.LogSlice(entries: lines, windowSeconds: windowSeconds)
        } catch {
            return UIBugPacket.LogSlice(
                entries: [],
                windowSeconds: windowSeconds,
                note: "\(UIBugPacket.LogSlice.defaultPartialNote) (OSLogStore unavailable: \(error.localizedDescription))"
            )
        }
    }
}
#endif
