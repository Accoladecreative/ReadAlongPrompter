import SwiftUI
import SwiftData

struct ScriptEditorView: View {
    @Bindable var script: Script
    @State private var showPrompter = false

    private var isEmpty: Bool {
        script.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            TextField("Title", text: $script.title)
                .font(.title2.bold())
                .padding(.horizontal)
                .padding(.top, 8)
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
        .onChange(of: script.body) { script.updatedAt = Date() }
        .onChange(of: script.title) { script.updatedAt = Date() }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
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
        .fullScreenCover(isPresented: $showPrompter) {
            PrompterView(text: script.body)
        }
    }
}
