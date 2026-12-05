// ReadOnlyDataRouter.swift
// Context-Dock
//
// Whether a message is asking to read one of the user's personal data sources.
//
// Pure string work, and it used to sit on DockCore — a view with four hundred @State
// properties, which meant the one decision that routes a request between "read this" and
// "do this" could not be exercised without standing up the whole surface. It decided wrong
// for `create a reminder "call mum" today at 5pm`, answering "You have no open reminders",
// and nothing could have caught that but a person typing it.
//
// The view still asks the same question through the same method name. It just no longer
// owns the answer.

import Foundation

enum ReadOnlyDataDomain: String, Equatable {
    case messages, mail, calendar, reminders, contacts, notes, photos, screenshots
    var displayName: String {
        switch self {
        case .messages: return "Messages"
        case .mail: return "Mail"
        case .calendar: return "Calendar"
        case .reminders: return "Reminders"
        case .contacts: return "Contacts"
        case .notes: return "Notes"
        case .photos: return "Photos"
        case .screenshots: return "Screenshots"
        }
    }
    /// Whether macOS already gates access via TCC or Automation privacy, making the
    /// "Enable [App]?" prompt in General Chat redundant for read-only queries.
    var isOSPrimitive: Bool {
        switch self {
        case .calendar, .reminders, .contacts, .notes, .screenshots: return true
        case .messages, .mail, .photos: return false
        }
    }
    /// macOS-style one-line justification shown under the approval prompt.
    var approvalSubtitle: String {
        switch self {
        case .messages: return "DoraX will read your unread messages to answer this request."
        case .mail: return "DoraX will read your Mail to answer this request."
        case .calendar: return "DoraX will read your upcoming events."
        case .reminders: return "DoraX will read your reminders."
        case .contacts: return "DoraX will read your contacts to answer this request."
        case .notes: return "DoraX will read your notes to answer this request."
        case .photos: return "DoraX will read photo metadata to answer your request."
        case .screenshots: return "DoraX will search your screenshots using Spotlight."
        }
    }
}

extension ReadOnlyDataDomain {
    /// The record set an app *is*. Scoped chat asks questions that never name their object
    /// — "what do I need to finish today?" with Reminders in front — because the app in
    /// front already said it. Only apps whose whole content is a record set belong here;
    /// Safari is frontmost constantly and owns nothing a reader could return.
    init?(scopeBundleId: String) {
        switch scopeBundleId.lowercased() {
        case "com.apple.reminders": self = .reminders
        case "com.apple.notes": self = .notes
        case "com.apple.mail": self = .mail
        case "com.apple.ical", "com.apple.calendar": self = .calendar
        case "com.apple.mobilesms", "com.apple.messages": self = .messages
        case "com.apple.addressbook", "com.apple.contacts": self = .contacts
        case "com.apple.photos": self = .photos
        default: return nil
        }
    }
}

@MainActor
enum ReadOnlyDataRouter {

    /// Classify a message as a read-only request against one personal-data source, or nil.
    /// Requires BOTH a data-source keyword AND a read/possessive signal so plain questions
    /// ("what is email?") don't trip it. Never runs AX or the provider — pure string match.
    static func domain(for query: String) -> ReadOnlyDataDomain? {
        let q = query.lowercased()
        let words = DataLane.words(in: query)
        let wordSet = Set(words)
        let readSignalWords: Set<String> = [
            "my", "any", "unread", "recent", "upcoming", "show", "find", "lookup",
            "get", "list", "check", "today", "yesterday", "tomorrow", "latest",
        ]
        let readSignalPhrases: [[String]] = [
            ["do", "i", "have"], ["did", "i"], ["show", "me"], ["look", "up"],
            ["what", "s", "on"], ["whats", "on"], ["how", "many"], ["this", "week"],
        ]
        guard !wordSet.isDisjoint(with: readSignalWords)
            || readSignalPhrases.contains(where: { DataLane.containsPhrase($0, in: words) })
        else { return nil }
        // A read signal is not proof of a read. `create a reminder "call sujith" today at
        // 5pm` carries "today", names the reminders domain, and was answered "You have no
        // open reminders" — the write never ran, and the reply was about the wrong thing
        // entirely. Anything that also asks for a change belongs to executable routing.
        guard !GeneralAIActionResolver.shared.requestsChange(q) else { return nil }
        if looksLikeContactInfoLookup(words: words, wordSet: wordSet) {
            return .contacts
        }
        let map: [(ReadOnlyDataDomain, [String])] = [
            (.messages, ["message", "imessage", "text from", "text me", "texted me", "texts", "unread text"]),
            (.contacts, ["contact", "phone number", "email address of"]),
            (.mail, ["email", "mail", "inbox"]),
            (.calendar, ["calendar", "event", "meeting", "schedule", "appointment"]),
            (.reminders, ["reminder", "to-do", "todo", "task"]),
            (.notes, ["note about", "notes about", "my note", "my notes", "note", "notes"]),
            (.photos, ["photo", "picture", "image of mine"]),
            (.screenshots, ["screenshot"]),
        ]
        // The head noun decides, and in English it comes last: "my bookmarks note" is a
        // note about bookmarks, and "my notes reminder" is a reminder. Taking the first
        // domain in this list instead answered "find my bookmarks note and summarise that"
        // from browser bookmarks — the sentence's subject lost to the order of a literal.
        // Specificity first, then position — the same order app-name matches use.
        //
        // A phrase like "note about" states the subject outright and beats a later bare
        // word: "find my note about the meeting" is a note, even though "meeting" comes
        // last. Among bare words the later one wins, because an English noun phrase is
        // head-final: "my bookmarks note" is a note, and reading it as a bookmark is what
        // answered "find my bookmarks note and summarise that" from the browser.
        var best: (domain: ReadOnlyDataDomain, isPhrase: Bool, position: String.Index)?
        for (domain, keywords) in map {
            for keyword in keywords {
                guard let range = lastWordRange(of: keyword, in: q) else { continue }
                let isPhrase = keyword.contains(" ")
                guard let current = best else {
                    best = (domain, isPhrase, range.lowerBound)
                    continue
                }
                if isPhrase != current.isPhrase {
                    if isPhrase { best = (domain, isPhrase, range.lowerBound) }
                } else if range.lowerBound > current.position {
                    best = (domain, isPhrase, range.lowerBound)
                }
            }
        }
        return best?.domain
    }

    /// The last whole-word occurrence of `keyword`. Whole-word because "notebook" is not
    /// "note", and a substring match would make a notebook charger a note.
    private static func lastWordRange(of keyword: String, in text: String) -> Range<String.Index>? {
        var found: Range<String.Index>?
        var searchStart = text.startIndex
        while let range = text.range(of: keyword, range: searchStart..<text.endIndex) {
            let beforeOK = range.lowerBound == text.startIndex
                || !text[text.index(before: range.lowerBound)].isLetter
            // A trailing plural still names the same thing: "messages" is "message", and
            // rejecting it made every plural query resolve to nothing. Anything longer than
            // one letter is a different word — "notebook" is not "note".
            var afterIndex = range.upperBound
            if afterIndex < text.endIndex, text[afterIndex] == "s" {
                afterIndex = text.index(after: afterIndex)
            }
            let afterOK = afterIndex == text.endIndex || !text[afterIndex].isLetter
            if beforeOK && afterOK { found = range }
            searchStart = text.index(after: range.lowerBound)
            if searchStart >= text.endIndex { break }
        }
        return found
    }

    private static func looksLikeContactInfoLookup(words: [String], wordSet: Set<String>) -> Bool {
        let contactFieldWords: Set<String> = [
            "contact", "contacts", "phone", "number", "mobile", "email",
        ]
        let contactFieldPhrases: [[String]] = [
            ["mail", "id"], ["email", "id"], ["address", "book"],
        ]
        let wantsContactField = !wordSet.isDisjoint(with: contactFieldWords)
            || contactFieldPhrases.contains(where: { DataLane.containsPhrase($0, in: words) })
        guard wantsContactField else { return false }

        // Mailbox queries should stay in Mail. A person-info query like
        // "show salmankhan email" has no mailbox noun/action, so route to Contacts.
        let mailboxWords: Set<String> = [
            "inbox", "unread", "subject", "attachment", "attachments", "newsletter", "newsletters",
        ]
        let mailboxPhrases: [[String]] = [
            ["latest", "email"], ["recent", "email"], ["emails", "from"],
            ["mail", "from"], ["message", "from"],
        ]
        if !wordSet.isDisjoint(with: mailboxWords)
            || mailboxPhrases.contains(where: { DataLane.containsPhrase($0, in: words) })
        {
            return false
        }

        let personLookupWords: Set<String> = ["show", "find", "lookup", "get", "whats"]
        let personLookupPhrases: [[String]] = [
            ["look", "up"], ["what", "is"], ["what", "s"], ["who", "is"],
            ["contact", "info"], ["email", "of"], ["phone", "of"],
        ]
        return !wordSet.isDisjoint(with: personLookupWords)
            || personLookupPhrases.contains(where: { DataLane.containsPhrase($0, in: words) })
    }
}
