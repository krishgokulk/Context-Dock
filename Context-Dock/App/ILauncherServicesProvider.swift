//
//  ServicesProvider.swift
//  ILauncher
//
//  Created by ILauncher on 23/12/2025.
//

import AppKit
import Foundation

/// Validated result of extracting Finder file selections for a macOS Service invocation.
struct FinderServiceSelectionResult: Equatable {
    let validURLs: [URL]
    let nonFileCount: Int
    let missingURLs: [URL]
    let unreadableURLs: [URL]

    var errorMessage: String? {
        guard validURLs.isEmpty else { return nil }
        if !unreadableURLs.isEmpty && missingURLs.isEmpty && nonFileCount == 0 {
            return unreadableURLs.count == 1
                ? "Permission denied reading \"\(unreadableURLs[0].lastPathComponent)\"."
                : "Permission denied reading \(unreadableURLs.count) selected items."
        }
        if !missingURLs.isEmpty && unreadableURLs.isEmpty && nonFileCount == 0 {
            return missingURLs.count == 1
                ? "\"\(missingURLs[0].lastPathComponent)\" could not be found."
                : "\(missingURLs.count) selected items could not be found."
        }
        if nonFileCount > 0 && missingURLs.isEmpty && unreadableURLs.isEmpty {
            return "Only local Finder files and folders are supported."
        }
        return "No readable Finder files were selected."
    }

    var partialWarningMessage: String? {
        guard !validURLs.isEmpty else { return nil }
        var parts: [String] = []
        if !unreadableURLs.isEmpty {
            parts.append("\(unreadableURLs.count) unreadable")
        }
        if !missingURLs.isEmpty {
            parts.append("\(missingURLs.count) missing")
        }
        if nonFileCount > 0 {
            parts.append("\(nonFileCount) unsupported")
        }
        guard !parts.isEmpty else { return nil }
        return "Opened \(validURLs.count) item(s); skipped \(parts.joined(separator: ", "))."
    }
}

/// Provides macOS Services menu integration for ILauncher
/// This allows shortcuts to appear in the Services menu of all apps
@objc class ServicesProvider: NSObject {
    
    static let shared = ServicesProvider()

    var notifyUser: (String, String) -> Void = { message, icon in
        AppToast.show(message, icon: icon)
    }

    var postOpenWithFiles: ([URL]) -> Void = { urls in
        NSApp.activate(ignoringOtherApps: true)
        NotificationCenter.default.post(
            name: .servicesOpenWithFiles,
            object: nil,
            userInfo: ["urls": urls]
        )
    }
    
    private override init() {
        super.init()
    }
    
    // MARK: - Service Methods

    /// Validate and deduplicate Finder file URLs before opening Selection Scope.
    static func validateFinderSelection(
        _ rawURLs: [URL],
        fileManager: FileManager = .default
    ) -> FinderServiceSelectionResult {
        var valid: [URL] = []
        var missing: [URL] = []
        var unreadable: [URL] = []
        var nonFileCount = 0
        var seen = Set<String>()

        for url in rawURLs {
            guard url.isFileURL else {
                nonFileCount += 1
                continue
            }
            let standardized = url.standardizedFileURL
            let path = standardized.path
            guard seen.insert(path).inserted else { continue }
            guard fileManager.fileExists(atPath: path) else {
                missing.append(standardized)
                continue
            }
            guard fileManager.isReadableFile(atPath: path) else {
                unreadable.append(standardized)
                continue
            }
            valid.append(standardized)
        }

        return FinderServiceSelectionResult(
            validURLs: valid,
            nonFileCount: nonFileCount,
            missingURLs: missing,
            unreadableURLs: unreadable
        )
    }

    /// Read Finder file URLs from a Service pasteboard (handles single and multi-file selections
    /// across modern file-URL, pasteboard-item, and legacy NSFilenamesPboardType flavors).
    static func readFinderFileURLs(from pasteboard: NSPasteboard) -> [URL] {
        if let urls = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL], !urls.isEmpty {
            return urls
        }

        let filenamesType = NSPasteboard.PasteboardType("NSFilenamesPboardType")
        if let paths = pasteboard.propertyList(forType: filenamesType) as? [String], !paths.isEmpty {
            return decodeLegacyFinderPaths(paths)
        }

        if let items = pasteboard.pasteboardItems, !items.isEmpty {
            let itemURLs: [URL] = items.compactMap { item in
                if let raw = item.string(forType: .fileURL), let url = URL(string: raw) {
                    return url
                }
                if let raw = item.string(forType: .URL), let url = URL(string: raw) {
                    return url
                }
                return nil
            }
            if !itemURLs.isEmpty {
                return itemURLs
            }
        }

        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL], !urls.isEmpty {
            return urls
        }

        return []
    }

    /// Ignore blank pasteboard entries without changing valid filename characters.
    static func decodeLegacyFinderPaths(_ paths: [String]) -> [URL] {
        paths.compactMap { path in
            guard !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return URL(fileURLWithPath: path)
        }
    }

    /// Finder Services/context-menu entry: opens selected Finder item(s) in DoraX Selection Scope.
    @objc func openFinderSelectionInScope(
        _ pasteboard: NSPasteboard,
        userData: String,
        error: AutoreleasingUnsafeMutablePointer<NSString>
    ) {
        let rawURLs = Self.readFinderFileURLs(from: pasteboard)
        let result = Self.validateFinderSelection(rawURLs)

        if let errorMessage = result.errorMessage {
            error.pointee = errorMessage as NSString
            DispatchQueue.main.async {
                self.notifyUser(errorMessage, "exclamationmark.triangle")
            }
            return
        }

        let validURLs = result.validURLs
        let warning = result.partialWarningMessage
        DispatchQueue.main.async {
            self.postOpenWithFiles(validURLs)
            if let warning {
                self.notifyUser(warning, "exclamationmark.triangle")
            }
        }
    }
    
    /// Handle files sent via Services menu
    @objc func handleFiles(_ pasteboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        #if DEBUG
        print("🔧 [Services] handleFiles called")
        #endif
        #if DEBUG
        print("🔧 [Services] Pasteboard types: \(pasteboard.types ?? [])")
        #endif
        
        // Try multiple methods to get file URLs
        var fileURLs: [URL] = []
        
        // Method 1: Read as file URLs
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL] {
            fileURLs = urls
            #if DEBUG
            print("✅ [Services] Got \(urls.count) URLs via readObjects")
            #endif
        }
        
        // Method 2: Try getting file paths as strings
        if fileURLs.isEmpty, let paths = pasteboard.propertyList(forType: .string) as? String {
            let pathComponents = paths.components(separatedBy: "\n")
            fileURLs = pathComponents.compactMap { path in
                let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return nil }
                return URL(fileURLWithPath: trimmed)
            }
            #if DEBUG
            print("✅ [Services] Got \(fileURLs.count) URLs via string paths")
            #endif
        }
        
        guard !fileURLs.isEmpty else {
            #if DEBUG
            print("⚠️ [Services] No file URLs found in pasteboard")
            #endif
            error.pointee = "No files found in pasteboard" as NSString
            return
        }
        
        #if DEBUG
        print("📁 [Services] Received \(fileURLs.count) file(s):")
        #endif
        for (index, url) in fileURLs.enumerated() {
            #if DEBUG
            print("   \(index + 1). \(url.lastPathComponent) (\(url.path))")
            #endif
        }
        
        // Post notification with file URLs
        DispatchQueue.main.async {
            NotificationCenter.default.post(
                name: .servicesFilesReceived,
                object: nil,
                userInfo: ["urls": fileURLs]
            )
            
            // Also trigger the launcher to open
            NotificationCenter.default.post(
                name: .servicesOpenWithFiles,
                object: nil,
                userInfo: ["urls": fileURLs]
            )
        }
    }
    
    /// Handle text sent via Services menu
    @objc func handleText(_ pasteboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        #if DEBUG
        print("🔧 [Services] handleText called")
        #endif
        #if DEBUG
        print("🔧 [Services] Pasteboard types: \(pasteboard.types ?? [])")
        #endif
        
        guard let text = pasteboard.string(forType: .string) else {
            #if DEBUG
            print("⚠️ [Services] No text in pasteboard")
            #endif
            error.pointee = "No text found in pasteboard" as NSString
            return
        }
        
        let preview = text.prefix(100)
        #if DEBUG
        print("📝 [Services] Received text (\(text.count) chars): \"\(preview)\(text.count > 100 ? "..." : "")\"")
        #endif
        
        // Post notification with text
        DispatchQueue.main.async {
            NotificationCenter.default.post(
                name: .servicesTextReceived,
                object: nil,
                userInfo: ["text": text]
            )
            
            // Also trigger the launcher to open
            NotificationCenter.default.post(
                name: .servicesOpenWithText,
                object: nil,
                userInfo: ["text": text]
            )
        }
    }
    
    /// Handle URLs sent via Services menu
    @objc func handleURL(_ pasteboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        #if DEBUG
        print("🔧 [Services] handleURL called")
        #endif
        
        guard let urlString = pasteboard.string(forType: .string),
              let url = URL(string: urlString) else {
            #if DEBUG
            print("⚠️ [Services] No valid URL in pasteboard")
            #endif
            return
        }
        
        #if DEBUG
        print("🌐 [Services] Received URL: \(urlString)")
        #endif
        
        // Post notification with URL
        DispatchQueue.main.async {
            NotificationCenter.default.post(
                name: .servicesURLReceived,
                object: nil,
                userInfo: ["url": url, "urlString": urlString]
            )
        }
    }
    
    /// Open ILauncher with the current selection
    @objc func openWithSelection(_ pasteboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        #if DEBUG
        print("🔧 [Services] openWithSelection called")
        #endif
        #if DEBUG
        print("🔧 [Services] Pasteboard types: \(pasteboard.types ?? [])")
        #endif
        
        var contextDetected = false
        
        // Try to get files first (highest priority)
        if let fileURLs = pasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL], !fileURLs.isEmpty {
            #if DEBUG
            print("📁 [Services] Got \(fileURLs.count) file(s) from selection")
            #endif
            DispatchQueue.main.async {
                // Activate app and show launcher
                NSApp.activate(ignoringOtherApps: true)
                
                // Post notification to open with files
                NotificationCenter.default.post(
                    name: .servicesOpenWithFiles,
                    object: nil,
                    userInfo: ["urls": fileURLs]
                )
            }
            contextDetected = true
        }
        
        // Try to get text (if no files)
        if !contextDetected, let text = pasteboard.string(forType: .string), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            #if DEBUG
            print("📝 [Services] Got text from selection: \(text.prefix(100))...")
            #endif
            DispatchQueue.main.async {
                // Activate app and show launcher
                NSApp.activate(ignoringOtherApps: true)
                
                // Post notification to open with text
                NotificationCenter.default.post(
                    name: .servicesOpenWithText,
                    object: nil,
                    userInfo: ["text": text]
                )
            }
            contextDetected = true
        }
        
        if !contextDetected {
            #if DEBUG
            print("⚠️ [Services] No valid data in pasteboard")
            #endif
            error.pointee = "No files or text found in selection" as NSString
            
            // Still open launcher, but without context
            DispatchQueue.main.async {
                NSApp.activate(ignoringOtherApps: true)
            }
        }
    }
}

// MARK: - Notification Names
