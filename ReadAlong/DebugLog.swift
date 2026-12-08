import Foundation
import Observation

/// In app event log so we can see what iOS does to the floating window and
/// the mic while another app (like Camera) is open. Open it with the
/// "Log" button on the prompter screen and tap Copy.
@Observable
final class DebugLog {
    static let shared = DebugLog()

    private(set) var lines: [String] = []

    @ObservationIgnored private let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    func add(_ message: String) {
        let line = "\(formatter.string(from: Date())) \(message)"
        if Thread.isMainThread {
            append(line)
        } else {
            DispatchQueue.main.async { self.append(line) }
        }
    }

    var text: String { lines.joined(separator: "\n") }

    func clear() { lines.removeAll() }

    private func append(_ line: String) {
        lines.append(line)
        if lines.count > 500 { lines.removeFirst(lines.count - 500) }
    }
}

func dlog(_ message: String) {
    DebugLog.shared.add(message)
}
