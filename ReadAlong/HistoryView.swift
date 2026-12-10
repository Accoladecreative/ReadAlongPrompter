import SwiftUI
import SwiftData

/// Past prompting sessions for one script.
struct HistoryView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let script: Script

    var body: some View {
        NavigationStack {
            List {
                let sessions = script.sortedHistory
                if !sessions.isEmpty {
                    Section("Summary") {
                        LabeledContent("Sessions", value: "\(sessions.count)")
                        if let avg = script.averageWPM {
                            LabeledContent("Average pace", value: "\(avg) wpm")
                        }
                        if let best = sessions.map(\.wpm).max(), best > 0 {
                            LabeledContent("Best pace", value: "\(best) wpm")
                        }
                        LabeledContent("Words read", value: script.wordsRead.formatted())
                        LabeledContent("Words repeated", value: script.wordsRepeated.formatted())
                    }
                }
                Section("Sessions") {
                    ForEach(sessions) { s in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(s.date.formatted(date: .abbreviated, time: .shortened))
                                .font(.headline)
                            Text("\(s.wordsRead) read · \(s.wordsRepeated) repeated · \(s.wpm) wpm · \(duration(s.duration))")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                    }
                    .onDelete { offsets in
                        for i in offsets { context.delete(sessions[i]) }
                    }
                }
            }
            .overlay {
                if script.sortedHistory.isEmpty {
                    ContentUnavailableView("No sessions yet",
                                           systemImage: "clock",
                                           description: Text("Use the prompter on this script and each session shows up here."))
                }
            }
            .navigationTitle("History")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func duration(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        return s < 60 ? "\(s)s" : "\(s / 60)m \(s % 60)s"
    }
}

/// Chips for a script's tags, with a field to add more.
struct TagEditor: View {
    @Binding var tags: [String]
    @State private var newTag = ""

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(tags, id: \.self) { tag in
                    Button {
                        tags.removeAll { $0 == tag }
                    } label: {
                        Label(tag, systemImage: "xmark")
                            .labelStyle(TrailingIconLabelStyle())
                            .font(.subheadline)
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .accessibilityLabel("Remove tag \(tag)")
                }
                TextField("Add tag", text: $newTag)
                    .font(.subheadline)
                    .frame(minWidth: 90)
                    .submitLabel(.done)
                    .onSubmit(add)
            }
            .padding(.horizontal)
        }
    }

    private func add() {
        let t = newTag.trimmingCharacters(in: .whitespacesAndNewlines)
        newTag = ""
        guard !t.isEmpty, !tags.contains(where: { $0.caseInsensitiveCompare(t) == .orderedSame }) else { return }
        tags.append(t)
    }
}

private struct TrailingIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.title
            configuration.icon.imageScale(.small)
        }
    }
}
