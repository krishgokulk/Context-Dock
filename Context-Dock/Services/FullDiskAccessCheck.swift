// FullDiskAccessCheck.swift
// Context-Dock
//
// Truthful, prompt-free check for macOS TCC Full Disk Access (`Privacy_AllFiles`).
// FileManager.isReadableFile can return true from POSIX bits even when TCC blocks reading
// ~/Library/Safari or ~/Library/Messages, so we attempt a read-only open(O_RDONLY).

import Foundation

enum FullDiskAccessCheck {
    /// Protected TCC paths on macOS whose readability requires Full Disk Access.
    nonisolated static func probePaths(home: String = NSHomeDirectory()) -> [String] {
        [
            home + "/Library/Safari/Bookmarks.plist",
            home + "/Library/Safari/History.db",
            home + "/Library/Messages/chat.db",
        ]
    }

    /// True when `path` can actually be opened for reading under TCC (never triggers a prompt).
    nonisolated static func isReadable(path: String) -> Bool {
        let fd = Foundation.open(path, O_RDONLY)
        if fd >= 0 {
            Foundation.close(fd)
            return true
        }
        return false
    }

    /// True if at least one existing protected file on disk opens for reading.
    nonisolated static func isGranted(
        paths: [String] = probePaths(),
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
        canOpen: (String) -> Bool = isReadable(path:)
    ) -> Bool {
        for path in paths where fileExists(path) {
            if canOpen(path) { return true }
        }
        return false
    }
}
