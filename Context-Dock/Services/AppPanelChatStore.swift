// AppPanelChatStore.swift
// ILauncher
//
// Persistent chat history — one JSON file per app panel key.
// Storage: ~/Library/Application Support/ILauncher/Chats/{appKey}.json
// Keeps the last 200 messages per panel. Automatically created on first save.

import Foundation

// MARK: - Codable message (subset of AIChatMessage — skips interactive roles)

struct StoredChatMessage: Codable {
    let role: String          // "user" | "assistant" | "tool"
    let content: String
    let timestamp: Date
    let isError: Bool

    // Rich cards, chips, and receipts persisted across thread switches (Task U8d).
    // All optional so previously stored JSON files decode cleanly.
    let structuredData: String?
    let hasInstallButton: Bool?
    let attachments: [String]?
    let appLaunches: [AppLaunchAction]?
    let recentFiles: [RecentFileAction]?
    let noteResults: [NoteSearchAction]?
    let noteTasks: [NoteTaskAction]?
    let reminderResults: [ReminderResultAction]?
    let messageResults: [MessageSentAction]?
    let browserTabs: [BrowserTabAction]?
    let pageLinks: [PageLinkAction]?
    let mcpToolsRan: [String]?
    let evidenceReceipts: [DoraXActionReceipt]?
    let activeMode: String?
    let modeProvenance: String?
    let runOutput: String?
    /// Private context reached the model for this answer (#37). Optional so old files decode.
    let usedPrivateContext: Bool?

    init(from msg: AIChatMessage) {
        switch msg.role {
        case .user:       role = "user"
        case .tool:       role = "tool"
        case .approval:   role = "approval"   // persisted but rendered as assistant
        case .assistant:  role = "assistant"
        }
        content          = msg.content
        timestamp        = msg.timestamp
        isError          = msg.isError
        structuredData   = msg.structuredData
        hasInstallButton = msg.hasInstallButton ? true : nil
        attachments      = msg.attachments.isEmpty ? nil : msg.attachments.map(\.path)
        appLaunches      = msg.appLaunches.isEmpty ? nil : msg.appLaunches
        recentFiles      = msg.recentFiles.isEmpty ? nil : msg.recentFiles
        noteResults      = msg.noteResults.isEmpty ? nil : msg.noteResults
        noteTasks        = msg.noteTasks.isEmpty ? nil : msg.noteTasks
        reminderResults  = msg.reminderResults.isEmpty ? nil : msg.reminderResults
        messageResults   = msg.messageResults.isEmpty ? nil : msg.messageResults
        browserTabs      = msg.browserTabs.isEmpty ? nil : msg.browserTabs
        pageLinks        = msg.pageLinks.isEmpty ? nil : msg.pageLinks
        mcpToolsRan      = msg.mcpToolsRan.isEmpty ? nil : msg.mcpToolsRan
        evidenceReceipts = msg.evidenceReceipts.isEmpty ? nil : msg.evidenceReceipts
        activeMode       = msg.activeMode
        modeProvenance   = msg.modeProvenance
        runOutput        = msg.runOutput
        usedPrivateContext = msg.usedPrivateContext ? true : nil
    }

    func toAIChatMessage() -> AIChatMessage {
        let chatRole: AIChatMessage.ChatRole = {
            switch role {
            case "user":    return .user
            case "tool":    return .tool
            default:        return .assistant
            }
        }()
        var message = AIChatMessage(
            role: chatRole,
            content: content,
            isError: isError,
            structuredData: structuredData,
            hasInstallButton: hasInstallButton ?? false,
            attachments: (attachments ?? []).map(URL.init(fileURLWithPath:)),
            appLaunches: appLaunches ?? [],
            recentFiles: recentFiles ?? [],
            noteResults: noteResults ?? [],
            noteTasks: noteTasks ?? [],
            reminderResults: reminderResults ?? [],
            messageResults: messageResults ?? [],
            browserTabs: browserTabs ?? [],
            pageLinks: pageLinks ?? [],
            mcpToolsRan: mcpToolsRan ?? [],
            evidenceReceipts: evidenceReceipts ?? [],
            activeMode: activeMode,
            modeProvenance: modeProvenance,
            runOutput: runOutput,
            timestamp: timestamp
        )
        message.usedPrivateContext = usedPrivateContext ?? false
        return message
    }
}

// MARK: - Store

final class AppPanelChatStore {
    static let shared = AppPanelChatStore()

    private let baseDir: URL
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private let maxMessages = 200   // cap per panel

    private init() {
        if let testDir = TestHostIsolation.appPanelChatsDirectory {
            try? FileManager.default.removeItem(at: testDir)
            baseDir = testDir
        } else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory,
                                                   in: .userDomainMask).first!
            baseDir = support.appendingPathComponent("ILauncher/Chats", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)
        encoder.dateEncodingStrategy = .iso8601
        decoder.dateDecodingStrategy = .iso8601
    }

    // MARK: Load

    func load(for appKey: String) -> [AIChatMessage] {
        let file = chatFile(for: appKey)
        guard let data = try? Data(contentsOf: file),
              let stored = try? decoder.decode([StoredChatMessage].self, from: data)
        else { return [] }
        return stored.map { $0.toAIChatMessage() }
    }

    // MARK: Save

    func save(_ messages: [AIChatMessage], for appKey: String) {
        let stored = messages.suffix(maxMessages).map { StoredChatMessage(from: $0) }
        guard let data = try? encoder.encode(stored) else { return }
        try? data.write(to: chatFile(for: appKey), options: .atomic)
    }

    // MARK: Append single message (faster than full rewrite for live chats)

    func append(_ message: AIChatMessage, to appKey: String, existing: [AIChatMessage]) {
        var all = existing
        all.append(message)
        save(all, for: appKey)
    }

    // MARK: Clear

    // MARK: Session window

    /// When the dock's current visit to this app began. The dock is a transient surface —
    /// it shows the session you are in, not everything ever said — while the chat window
    /// keeps the whole history. One conversation, two spans of it.
    private func sessionStartKey(_ appKey: String) -> String {
        "dorax.dockChat.sessionStart.\(appKey)"
    }

    func sessionStart(for appKey: String) -> Date? {
        let value = TestHostIsolation.userDefaults.double(forKey: sessionStartKey(appKey))
        return value > 0 ? Date(timeIntervalSince1970: value) : nil
    }

    /// Called when the dock enters a scope: everything already stored becomes history,
    /// and the sheet starts empty instead of replaying weeks of conversation.
    func beginSession(for appKey: String, at date: Date = Date()) {
        TestHostIsolation.userDefaults.set(date.timeIntervalSince1970, forKey: sessionStartKey(appKey))
    }

    /// Messages from the current session only — what the dock sheet shows.
    func loadSession(for appKey: String) -> [AIChatMessage] {
        let all = load(for: appKey)
        guard let start = sessionStart(for: appKey) else { return all }
        return all.filter { $0.timestamp >= start }
    }

    /// Replaces the current session's messages, keeping everything older. The dock saving
    /// its sheet must not truncate the history the window is showing.
    func saveSession(_ messages: [AIChatMessage], for appKey: String) {
        guard let start = sessionStart(for: appKey) else {
            save(messages, for: appKey)
            return
        }
        let history = load(for: appKey).filter { $0.timestamp < start }
        save(history + messages, for: appKey)
    }

    /// Clear in the dock ends this session only: the conversation before it stays, and
    /// the window still has it. Erasing months of history because someone cleared a sheet
    /// would not be a clear, it would be a delete.
    func clearSession(for appKey: String) {
        guard let start = sessionStart(for: appKey) else {
            clear(for: appKey)
            return
        }
        save(load(for: appKey).filter { $0.timestamp < start }, for: appKey)
        beginSession(for: appKey)
    }

    func clear(for appKey: String) {
        try? FileManager.default.removeItem(at: chatFile(for: appKey))
    }

    func clearAll() {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: baseDir, includingPropertiesForKeys: nil) else { return }
        for f in files where f.pathExtension == "json" {
            try? FileManager.default.removeItem(at: f)
        }
    }

    // MARK: List all panels that have saved chats

    func allPanelKeys() -> [String] {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: baseDir, includingPropertiesForKeys: nil) else { return [] }
        return files
            .filter { $0.pathExtension == "json" }
            .map { $0.deletingPathExtension().lastPathComponent }
            .sorted()
    }

    // MARK: Helpers

    /// The on-disk name for a key. Exposed because the file list cannot be reversed back
    /// into keys — dots and slashes are all replaced by underscores — so a caller that
    /// wants to know whether a conversation exists has to sanitise its candidate and look
    /// for that instead.
    nonisolated static func sanitizedKey(_ appKey: String) -> String {
        appKey
            .components(
                separatedBy: CharacterSet.alphanumerics
                    .union(CharacterSet(charactersIn: "-_")).inverted)
            .joined(separator: "_")
    }

    private func chatFile(for appKey: String) -> URL {
        baseDir.appendingPathComponent("\(Self.sanitizedKey(appKey)).json")
    }
}

// MARK: - Notification for tool removal

