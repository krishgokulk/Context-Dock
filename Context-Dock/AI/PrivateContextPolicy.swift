// PrivateContextPolicy.swift
// Context-Dock
//
// Private context stays on this Mac unless the model is local or the user turned on
// Settings > Privacy > "Send private context to cloud models".
//
// Private: selected text, selected files, browser page text, other tabs' text, live app data
// (Calendar / Contacts / ...). Not private: the typed message, explicitly attached files,
// app name, window title, menu structure.
//
// A turn that would carry private context is still sent, with those parts left out, and the
// answer carries `withheldNote`. It is never refused for this.

import Foundation

/// Set when a gate dropped private context during one turn.
final class WithheldRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    private var carriedFlag = false

    var withheld: Bool {
        get { lock.lock(); defer { lock.unlock() }; return flag }
        set { lock.lock(); flag = newValue; lock.unlock() }
    }

    /// Private context actually reached the model during the turn.
    var carried: Bool {
        get { lock.lock(); defer { lock.unlock() }; return carriedFlag }
        set { lock.lock(); carriedFlag = newValue; lock.unlock() }
    }
}

enum PrivateContextPolicy {

    static let withheldNote =
        "Your selection stayed on this Mac — turn on in Settings ▸ Privacy to share it."

    /// The turn's recorder, visible to every gate the turn passes through.
    @TaskLocal static var recorder: WithheldRecorder?

    static func mayShare(with provider: AIProvider) -> Bool {
        AISafetyPolicy.shared.isLocal(provider) || AppSettings.shared.allowSelectedTextCloudSharing
    }

    /// Tells the surface that something private was left out of this turn.
    static func markWithheld() {
        recorder?.withheld = true
    }

    /// Tells the surface that private context was handed to the model this turn, so the turn
    /// must not be replayed as history to a model that may not see it.
    static func markCarried() {
        recorder?.carried = true
    }

    /// Like `track`, and also reports whether private context was carried to the model.
    static func trackTurn<T>(_ body: () async throws -> T) async rethrows
        -> (value: T, withheld: Bool, carried: Bool)
    {
        let recorder = WithheldRecorder()
        let value = try await $recorder.withValue(recorder) { try await body() }
        return (value, recorder.withheld, recorder.carried)
    }

    /// Runs one turn and reports whether any gate withheld private context during it.
    static func track<T>(_ body: () async throws -> T) async rethrows -> (T, Bool) {
        let recorder = WithheldRecorder()
        let value = try await $recorder.withValue(recorder) { try await body() }
        return (value, recorder.withheld)
    }

    /// The snapshot with its private parts removed. Marks the turn withheld when something
    /// was removed.
    static func redact(_ context: ContextSnapshot, for provider: AIProvider) -> ContextSnapshot {
        guard !mayShare(with: provider) else {
            if context.selectedText?.isEmpty == false || !context.selectedFiles.isEmpty
                || context.browserContext != nil || !context.connectedBrowserContexts.isEmpty
            {
                markCarried()
            }
            return context
        }
        return redacted(context)
    }

    /// Pure: what `redact` produces when sharing is not allowed.
    static func redacted(_ context: ContextSnapshot) -> ContextSnapshot {
        var out = context
        let hadPrivate = out.selectedText?.isEmpty == false
            || !out.selectedFiles.isEmpty
            || out.browserContext != nil
            || !out.connectedBrowserContexts.isEmpty
        out.selectedText = nil
        out.selectedTextSource = nil
        out.selectedTextCharacterCount = 0
        out.selectedFiles = []
        out.browserContext = nil
        out.connectedBrowserContexts = []
        if hadPrivate { markWithheld() }
        return out
    }

    // MARK: - Tool results

    static let withheldToolResult =
        "Withheld — private context stays on this Mac (Settings ▸ Privacy)"

    /// Tools whose result is what the user is looking at or keeps in an app.
    static let privateReadTools: Set<String> = [
        "read_selection", "read_page", "clipboard.read", "calendar.list", "get_today_events",
        "get_rex_pane_output",
        "run_mcp_tool",
    ]

    /// Capability families whose results are private; the ones below only write.
    private static let privateCapabilityPrefixes = [
        "mail.", "contacts.", "calendar.", "notes.", "reminders.", "messages.", "browser.",
        "rex.read_pane", "get_rex_pane_output",
    ]
    private static let writeOnlyCapabilities: Set<String> = [
        "mail.send", "mail.createDraft", "contacts.create",
        "calendar.create", "calendar.update", "calendar.delete",
        "notes.append", "notes.create", "notes.delete", "notes.update",
        "reminders.complete", "reminders.create", "reminders.delete",
        "messages.send", "messages.compose", "browser.openURL",
    ]
    /// Clipboard capabilities that hand clipboard contents back.
    private static let clipboardReads: Set<String> = [
        "clipboard.read", "clipboard.history", "clipboard.glance", "clipboard.quickLook",
        "clipboard.filterKind",
    ]

    /// Whether a call returns private data to the model: a named read tool, or
    /// `run_capability` on a private capability.
    static func isPrivateRead(toolName: String, arguments: [String: Any]) -> Bool {
        if privateReadTools.contains(toolName) { return true }
        guard toolName == "run_capability", let id = arguments["capability_id"] as? String
        else { return false }
        if clipboardReads.contains(id) { return true }
        return !writeOnlyCapabilities.contains(id)
            && privateCapabilityPrefixes.contains { id.hasPrefix($0) }
    }

    /// What to return to the model instead of the data, or nil when the call may run. A cloud
    /// model with the switch off gets the withheld line; a call that does run marks the turn as
    /// having carried private context.
    static func toolGate(
        toolName: String, arguments: [String: Any], provider: AIProvider?
    ) -> String? {
        guard let provider, isPrivateRead(toolName: toolName, arguments: arguments) else {
            return nil
        }
        guard mayShare(with: provider) else {
            markWithheld()
            return withheldToolResult
        }
        markCarried()
        return nil
    }

    // MARK: - Free text and typed context

    /// Text read from the user's Mac (live app data, page text, attached-app readings) as
    /// the model may see it: unchanged for a model that may share, empty otherwise.
    static func gated(_ text: String, for provider: AIProvider) -> String {
        guard !text.isEmpty else { return text }
        guard mayShare(with: provider) else {
            markWithheld()
            return ""
        }
        markCarried()
        return text
    }

    /// The typed context with its private cases removed: selected text, selected files and a
    /// selected contact. A URL or the focused app is not private.
    static func redact(_ context: UserContext, for provider: AIProvider) -> UserContext {
        switch context {
        case .filesSelected, .textSelected, .contactSelected:
            guard !mayShare(with: provider) else {
                markCarried()
                return context
            }
            markWithheld()
            return .none
        default:
            return context
        }
    }

    /// Apps whose readings are the user's own data or a web page: Calendar, Contacts,
    /// Reminders, Notes, Mail, Messages and the browsers.
    static func isPrivateApp(bundleId: String) -> Bool {
        let id = bundleId.lowercased()
        let exact: Set<String> = [
            "com.apple.ical", "com.apple.addressbook", "com.apple.reminders", "com.apple.notes",
            "com.apple.mail", "com.apple.mobilesms", "com.apple.safari",
            "com.google.chrome", "company.thebrowser.browser", "org.mozilla.firefox",
            "com.brave.browser", "com.microsoft.edgemac",
        ]
        return exact.contains(id)
    }

    /// Whether the result of a typed invocation (the text tool-call loop) is private data.
    /// A capability or MCP call follows the same rule as the native tool path.
    @MainActor
    static func isPrivateInvocation(kind: AITypedInvocationKind, capabilityID: String) -> Bool {
        switch kind {
        case .capability, .mcp:
            let registered = CapabilityRegistry.shared.capability(id: capabilityID) != nil
            if kind == .mcp, !registered { return true }
            return isPrivateRead(
                toolName: "run_capability", arguments: ["capability_id": capabilityID])
        case .axSnapshot:
            return true
        default:
            return false
        }
    }

    /// What a typed invocation's output becomes for the model: itself, or the withheld line.
    @MainActor
    static func gatedInvocationOutput(
        _ output: String, kind: AITypedInvocationKind, capabilityID: String, provider: AIProvider
    ) -> String {
        guard isPrivateInvocation(kind: kind, capabilityID: capabilityID) else { return output }
        guard mayShare(with: provider) else {
            markWithheld()
            return withheldToolResult
        }
        markCarried()
        return output
    }
}
