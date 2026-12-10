import SwiftUI
import SwiftData

struct ScriptEditorView: View {
    @Environment(\.modelContext) private var context
    @Bindable var script: Script
    @State private var showPrompter = false
    @State private var showHistory = false

    private var isEmpty: Bool {
        script.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            TextField("Title", text: $script.title)
                .font(.title2.bold())
                .padding(.horizontal)
                .padding(.top, 8)
            TagEditor(tags: $script.tags)
                .padding(.vertical, 6)
            TextEditor(text: $script.body)
                .font(.body)
                .padding(.horizontal, 12)
                .overlay(alignment: .topLeading) {
                    if script.body.isEmpty {
                        Text("Paste or type your script here…")
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 17)
                            .padding(.top, 8)
                            .allowsHitTesting(false)
                    }
                }
        }
        .onDisappear {
            // No empty records: drop a script with no text, and give a
            // script with no title one from its first words.
            if script.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                context.delete(script)
            } else if script.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                script.title = Script.autoTitle(from: script.body)
            }
        }
        .onChange(of: script.body) { script.updatedAt = Date() }
        .onChange(of: script.title) { script.updatedAt = Date() }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showHistory = true } label: { Image(systemName: "clock.arrow.circlepath") }
                    .accessibilityLabel("History")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showPrompter = true
                } label: {
                    Label("Prompt", systemImage: "play.fill")
                        .labelStyle(.titleAndIcon)
                }
                .bold()
                .disabled(isEmpty)
            }
        }
        .sheet(isPresented: $showHistory) { HistoryView(script: script) }
        .fullScreenCover(isPresented: $showPrompter) {
            PrompterView(script: script)
        }
    }
}
