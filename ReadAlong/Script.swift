import Foundation
import SwiftData

/// A saved script. Every property has a default value and nothing is marked unique,
/// which keeps the model compatible with iCloud (CloudKit) sync.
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

    init(title: String = "", body: String = "") {
        self.title = title
        self.body = body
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
        let words = body.split(whereSeparator: { $0.isWhitespace }).prefix(6)
        return words.joined(separator: " ")
    }

    var wordCount: Int {
        body.split(whereSeparator: { $0.isWhitespace }).count
    }
}
