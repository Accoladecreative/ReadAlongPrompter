import SwiftUI
import SwiftData

struct ScriptListView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Script.updatedAt, order: .reverse) private var scripts: [Script]
    @State private var path: [Script] = []
    @State private var showNew = false
    @State private var showSettings = false

    var body: some View {
        NavigationStack(path: $path) {
            List {
                ForEach(scripts) { script in
                    NavigationLink(value: script) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(script.displayTitle)
                                .font(.headline)
                                .lineLimit(1)
                            Text(script.body)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                            Text(rowStats(script))
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 4)
                    }
                }
                .onDelete { offsets in
                    for i in offsets { context.delete(scripts[i]) }
                }
            }
            .overlay {
                if scripts.isEmpty {
                    ContentUnavailableView(
                        "No scripts yet",
                        systemImage: "text.alignleft",
                        description: Text("Tap + to write your first script.")
                    )
                }
            }
            .navigationTitle("Scripts")
            .navigationDestination(for: Script.self) { script in
                ScriptEditorView(script: script)
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("Settings")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showNew = true } label: { Image(systemName: "plus") }
                        .accessibilityLabel("New script")
                }
            }
            .sheet(isPresented: $showNew) {
                NewScriptView { script in path.append(script) }
            }
            .sheet(isPresented: $showSettings) { SettingsView() }
            .task { cleanUpEmptyScripts() }
        }
    }

    private func rowStats(_ s: Script) -> String {
        var parts = ["\(s.wordCount) words", "about \(max(1, s.wordCount / 150)) min"]
        if s.sessions > 0 { parts.append("read \(s.wordsRead) · repeated \(s.wordsRepeated)") }
        return parts.joined(separator: " · ")
    }

    /// Removes empty scripts left by older versions, and titles untitled ones.
    private func cleanUpEmptyScripts() {
        for s in scripts {
            if s.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                context.delete(s)
            } else if s.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                s.title = Script.autoTitle(from: s.body)
            }
        }
    }
}

/// Writes a new script. Nothing is saved until it has both a title and text.
struct NewScriptView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var text = ""
    var onCreate: (Script) -> Void

    private var canSave: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                TextField("Title", text: $title)
                    .font(.title2.bold())
                    .padding(.horizontal)
                    .padding(.top, 8)
                TextEditor(text: $text)
                    .padding(.horizontal, 12)
                    .overlay(alignment: .topLeading) {
                        if text.isEmpty {
                            Text("Paste or type your script here…")
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 17)
                                .padding(.top, 8)
                                .allowsHitTesting(false)
                        }
                    }
                if text.isEmpty {
                    // PasteButton doesn't trigger iOS's "Allow Paste" prompt.
                    PasteButton(payloadType: String.self) { strings in
                        text = strings.first ?? ""
                    }
                    .padding()
                }
            }
            .navigationTitle("New script")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let script = Script(
                            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                            body: text
                        )
                        context.insert(script)
                        dismiss()
                        onCreate(script)
                    }
                    .bold()
                    .disabled(!canSave)
                }
            }
        }
    }
}
