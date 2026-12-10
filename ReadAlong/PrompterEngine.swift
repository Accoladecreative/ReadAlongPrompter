import Foundation
import Observation

/// Holds the script as words and decides where you are in it from what the
/// speech recognizer hears. The matching is forgiving: it handles misheard
/// words, skipped words, filler ("um") and ad libs.
@Observable
final class PrompterEngine {
    /// The script laid out for display: words joined by spaces, one paragraph per line.
    private(set) var displayText = ""
    /// Range of every word inside `displayText` (UTF16, ready for TextKit).
    private(set) var wordRanges: [NSRange] = []
    /// Bumped every time a new script is loaded.
    private(set) var version = 0

    /// Index of the next word to say. Equal to word count once finished.
    var current = 0 {
        didSet { trackProgress(from: oldValue) }
    }

    /// Session stats: words read for the first time, and words read again
    /// after going back. Jumps (taps, line buttons) don't count as reading.
    private(set) var wordsRead = 0
    private(set) var wordsRepeated = 0
    /// Recent reading steps (time, words) for the live pace.
    private(set) var recentSteps: [(Date, Int)] = []
    @ObservationIgnored private var firstReadAt: Date?
    @ObservationIgnored private var lastReadAt: Date?
    @ObservationIgnored private var furthest = 0
    @ObservationIgnored private var isJumping = false
    var isPaused = false
    /// False in fixed speed mode: speech is still captured (it keeps the app
    /// alive in the background) but is not used to move the text.
    var followVoice = true

    @ObservationIgnored private var norm: [String] = []

    var wordCount: Int { wordRanges.count }

    func load(_ text: String) {
        var out = ""
        var location = 0
        var ranges: [NSRange] = []
        var norms: [String] = []

        let paragraphs = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        for (pi, paragraph) in paragraphs.enumerated() {
            let words = paragraph.split(whereSeparator: { $0.isWhitespace })
            for (wi, w) in words.enumerated() {
                if wi > 0 { out += " "; location += 1 }
                let word = String(w)
                let length = word.utf16.count
                out += word
                ranges.append(NSRange(location: location, length: length))
                norms.append(Self.normalize(word))
                location += length
            }
            if pi < paragraphs.count - 1 { out += "\n"; location += 1 }
        }

        displayText = out
        wordRanges = ranges
        norm = norms
        isJumping = true
        current = 0
        isJumping = false
        furthest = 0
        wordsRead = 0
        wordsRepeated = 0
        recentSteps = []
        firstReadAt = nil
        lastReadAt = nil
        version += 1
    }

    func jump(to index: Int) {
        isJumping = true
        current = min(max(index, 0), wordRanges.count)
        isJumping = false
    }

    /// Words per minute over the last 20 seconds; nil when you're not talking.
    var liveWPM: Int? {
        guard let last = recentSteps.last, Date().timeIntervalSince(last.0) < 6 else { return nil }
        let words = recentSteps.reduce(0) { $0 + $1.1 }
        let span = max(5, last.0.timeIntervalSince(recentSteps[0].0))
        return Int(Double(words) / span * 60)
    }

    /// Returns this session's stats and resets them, so they're saved once.
    func takeStats() -> (read: Int, repeated: Int, duration: Double) {
        let duration = (firstReadAt.flatMap { first in lastReadAt.map { $0.timeIntervalSince(first) } }) ?? 0
        defer {
            wordsRead = 0; wordsRepeated = 0
            recentSteps = []; firstReadAt = nil; lastReadAt = nil
        }
        return (wordsRead, wordsRepeated, duration)
    }

    private func trackProgress(from old: Int) {
        guard !isJumping else {
            // Skipping ahead isn't reading; just remember how far we've been.
            furthest = max(furthest, current)
            return
        }
        guard current > old else { return }
        let fresh = max(0, current - max(old, furthest))
        wordsRead += fresh
        wordsRepeated += (current - old) - fresh
        furthest = max(furthest, current)

        let now = Date()
        if firstReadAt == nil { firstReadAt = now }
        lastReadAt = now
        recentSteps.append((now, current - old))
        recentSteps.removeAll { now.timeIntervalSince($0.0) > 20 }
    }

    /// Called with the full transcript of the current recognition task.
    func handleHeard(_ raw: [String]) {
        guard followVoice, !isPaused, !norm.isEmpty else { return }
        let heard = raw
            .flatMap { $0.split(whereSeparator: { $0.isWhitespace }) }
            .map { Self.normalize(String($0)) }
            .filter { !$0.isEmpty }
        align(heard)
    }

    // MARK: Matching

    /// Looks at the last few words heard and finds the spot in the script
    /// (near where we are) that best explains them. Only moves forward.
    @ObservationIgnored private var lastHeardLog = Date.distantPast

    private func align(_ heard: [String]) {
        let tail = Array(heard.suffix(8))
        guard let lastWord = tail.last else { return }

        if Date().timeIntervalSince(lastHeardLog) > 2 {
            lastHeardLog = Date()
            let expected = norm[min(current, norm.count - 1)..<min(current + 5, norm.count)].joined(separator: " ")
            dlog("HEARD: \(tail.suffix(6).joined(separator: " "))  |  EXPECT: \(expected)")
        }

        let lo = max(0, current - 3)
        let hi = min(norm.count - 1, current + 40)
        guard lo <= hi else { return }

        var best = -1
        var bestScore = -Double.infinity
        for j in lo...hi {
            // The newest word heard has to land on this script word.
            guard Self.similar(lastWord, norm[j]) else { continue }
            // Walk back from the end. Stop at the first two misses in a row,
            // so old misheard words can't cancel a good match.
            var matches = 1.0
            var misses = 0
            var si = j - 1
            var t = tail.count - 2
            while t >= 0 && si >= 0 && misses < 2 {
                if Self.similar(tail[t], norm[si]) {
                    matches += 1; si -= 1; misses = 0
                } else if si > 0 && Self.similar(tail[t], norm[si - 1]) {
                    matches += 0.7; si -= 2; misses = 0      // speaker skipped a word
                } else {
                    misses += 1                              // misheard word or filler
                }
                t -= 1
            }
            let score = matches - Double(abs(j + 1 - current)) * 0.02   // prefer staying close
            if score > bestScore { bestScore = score; best = j }
        }

        guard best >= 0 else { return }
        let jump = best + 1 - current
        guard jump > 0 else { return }
        // Small steps need one word; bigger jumps need a run of matching words.
        let needed: Double = jump <= 3 ? 0.9 : (jump <= 8 ? 1.6 : 2.5)
        if bestScore >= needed {
            current = best + 1
        }
    }

    static func normalize(_ word: String) -> String {
        var out = ""
        for ch in word.lowercased() where ch.isLetter || ch.isNumber {
            out.append(ch)
        }
        return numberWords[out] ?? out
    }

    static func similar(_ a: String, _ b: String) -> Bool {
        if a.isEmpty || b.isEmpty { return false }
        if a == b { return true }
        let m = min(a.count, b.count)
        guard m >= 4 else { return false }
        if a.hasPrefix(b) || b.hasPrefix(a) { return true }
        if abs(a.count - b.count) > 2 { return false }
        return distance(Array(a), Array(b)) <= (m >= 7 ? 2 : 1)
    }

    private static func distance(_ a: [Character], _ b: [Character]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var prev = Array(0...b.count)
        for i in 1...a.count {
            var row = [i] + Array(repeating: 0, count: b.count)
            for j in 1...b.count {
                row[j] = min(prev[j] + 1, row[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            prev = row
        }
        return prev[b.count]
    }

    private static let numberWords: [String: String] = [
        "zero": "0", "one": "1", "two": "2", "three": "3", "four": "4",
        "five": "5", "six": "6", "seven": "7", "eight": "8", "nine": "9",
        "ten": "10", "eleven": "11", "twelve": "12", "thirteen": "13",
        "fourteen": "14", "fifteen": "15", "sixteen": "16", "seventeen": "17",
        "eighteen": "18", "nineteen": "19", "twenty": "20", "thirty": "30",
        "forty": "40", "fifty": "50", "hundred": "100"
    ]
}
