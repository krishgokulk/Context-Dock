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

    var withheld: Bool {
        get { lock.lock(); defer { lock.unlock() }; return flag }
        set { lock.lock(); flag = newValue; lock.unlock() }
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

    /// Runs one turn and reports whether any gate withheld private context during it.
    static func track<T>(_ body: () async throws -> T) async rethrows -> (T, Bool) {
        let recorder = WithheldRecorder()
        let value = try await $recorder.withValue(recorder) { try await body() }
        return (value, recorder.withheld)
    }

    /// The snapshot with its private parts removed. Marks the turn withheld when something
    /// was removed.
    static func redact(_ context: ContextSnapshot, for provider: AIProvider) -> ContextSnapshot {
        guard !mayShare(with: provider) else { return context }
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
}
