import Foundation
import SwiftData

/// A saved script. Every property has a default value, relationships are
/// optional and nothing is marked unique, which keeps the model compatible
/// with iCloud (CloudKit) sync and lets SwiftData migrate older data.
@Model
final class Script {
    var title: String = ""
    var body: String = ""
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    /// Words you read through for the first time, across all sessions.
    var wordsRead: Int = 0
    /// Words you read again after going back (retakes).
    var wordsRepeated: Int = 0
    var sessions: Int = 0
    var lastPromptedAt: Date?
    var tags: [String] = []

    @Relationship(deleteRule: .cascade, inverse: \PromptSession.script)
    var history: [PromptSession]? = []

    init(title: String = "", body: String = "", tags: [String] = []) {
        self.title = title
        self.body = body
        self.tags = tags
        self.createdAt = Date()
        self.updatedAt = Date()
    }

    var displayTitle: String {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty { return t }
        let firstLine = body
            .split(whereSeparator: \.isNewline)
            .first
            .map { String($0).trimmingCharacters(in: .whitespaces) } ?? ""
        return firstLine.isEmpty ? "Untitled script" : String(firstLine.prefix(40))
    }

    /// A title from the first few words of the body, for scripts saved without one.
    static func autoTitle(from body: String) -> String {
        body.split(whereSeparator: { $0.isWhitespace }).prefix(6).joined(separator: " ")
    }

    var wordCount: Int {
        body.split(whereSeparator: { $0.isWhitespace }).count
    }

    var sortedHistory: [PromptSession] {
        (history ?? []).sorted { $0.date > $1.date }
    }

    /// Average pace over sessions that recorded one.
    var averageWPM: Int? {
        let paces = (history ?? []).map(\.wpm).filter { $0 > 0 }
        guard !paces.isEmpty else { return nil }
        return paces.reduce(0, +) / paces.count
    }
}

/// One time you used the prompter on a script.
@Model
final class PromptSession {
    var date: Date = Date()
    /// Seconds from your first word to your last.
    var duration: Double = 0
    var wordsRead: Int = 0
    var wordsRepeated: Int = 0
    /// Words per minute, counting both new and repeated words.
    var wpm: Int = 0
    var script: Script?

    init(date: Date = Date(), duration: Double, wordsRead: Int, wordsRepeated: Int, wpm: Int) {
        self.date = date
        self.duration = duration
        self.wordsRead = wordsRead
        self.wordsRepeated = wordsRepeated
        self.wpm = wpm
    }
}
