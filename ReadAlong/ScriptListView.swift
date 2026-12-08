import SwiftUI
import SwiftData

struct ScriptListView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Script.updatedAt, order: .reverse) private var scripts: [Script]
    @State private var path: [Script] = []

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
                            Text("\(script.wordCount) words · about \(max(1, script.wordCount / 150)) min")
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
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        let script = Script()
                        context.insert(script)
                        path.append(script)
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("New script")
                }
            }
        }
    }
}
