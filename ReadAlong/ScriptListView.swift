import SwiftUI
import SwiftData

enum ScriptSort: String, CaseIterable, Identifiable {
    case modified, created, prompted, title, mostRead

    var id: String { rawValue }

    var label: String {
        switch self {
        case .modified: return "Last modified"
        case .created: return "Date created"
        case .prompted: return "Last prompted"
        case .title: return "Title A to Z"
        case .mostRead: return "Most read"
        }
    }
}

struct ScriptListView: View {
    @Environment(\.modelContext) private var context
    @Query private var allScripts: [Script]
    @State private var path: [Script] = []
    @State private var showNew = false
    @State private var showSettings = false
    @AppStorage("sortOrder") private var sortRaw = ScriptSort.modified.rawValue
    @AppStorage("tagFilter") private var tagFilter = ""

    private var sort: ScriptSort { ScriptSort(rawValue: sortRaw) ?? .modified }

    private var allTags: [String] {
        Array(Set(allScripts.flatMap(\.tags))).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    private var scripts: [Script] {
        let filtered = tagFilter.isEmpty ? allScripts : allScripts.filter { $0.tags.contains(tagFilter) }
        switch sort {
        case .modified: return filtered.sorted { $0.updatedAt > $1.updatedAt }
        case .created: return filtered.sorted { $0.createdAt > $1.createdAt }
        case .prompted: return filtered.sorted { ($0.lastPromptedAt ?? .distantPast) > ($1.lastPromptedAt ?? .distantPast) }
        case .title: return filtered.sorted { $0.displayTitle.localizedCaseInsensitiveCompare($1.displayTitle) == .orderedAscending }
        case .mostRead: return filtered.sorted { $0.wordsRead > $1.wordsRead }
        }
    }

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
            .safeAreaInset(edge: .top) {
                if !allTags.isEmpty { tagBar }
            }
            .overlay {
                if scripts.isEmpty {
                    if tagFilter.isEmpty {
                        ContentUnavailableView(
                            "No scripts yet",
                            systemImage: "text.alignleft",
                            description: Text("Tap the + button to write your first script.")
                        )
                    } else {
                        ContentUnavailableView("No scripts tagged \(tagFilter)", systemImage: "tag")
                    }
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
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Menu {
                        Picker("Sort by", selection: $sortRaw) {
                            ForEach(ScriptSort.allCases) { option in
                                Text(option.label).tag(option.rawValue)
                            }
                        }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                    }
                    .accessibilityLabel("Sort")
                }
            }
            .overlay(alignment: .bottomTrailing) {
                // Floating "new script" button.
                Button { showNew = true } label: {
                    Image(systemName: "plus")
                        .font(.title2.weight(.bold))
                        .foregroundStyle(.black)
                        .frame(width: 60, height: 60)
                        .background(Color.yellow, in: Circle())
                        .shadow(color: .black.opacity(0.4), radius: 8, y: 4)
                }
                .accessibilityLabel("New script")
                .padding(.trailing, 20)
                .padding(.bottom, 24)
            }
            .sheet(isPresented: $showNew) {
                NewScriptView(initialTags: tagFilter.isEmpty ? [] : [tagFilter]) { script in path.append(script) }
            }
            .sheet(isPresented: $showSettings) { SettingsView() }
            .task { cleanUpEmptyScripts() }
            .onChange(of: allTags) {
                if !tagFilter.isEmpty && !allTags.contains(tagFilter) { tagFilter = "" }
            }
        }
    }

    private var tagBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("All", selected: tagFilter.isEmpty) { tagFilter = "" }
                ForEach(allTags, id: \.self) { tag in
                    chip(tag, selected: tagFilter == tag) { tagFilter = (tagFilter == tag) ? "" : tag }
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
        .background(.bar)
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.subheadline.weight(selected ? .semibold : .regular))
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .tint(selected ? .yellow : .gray)
    }

    private func rowStats(_ s: Script) -> String {
        var parts = ["\(s.wordCount) words", "about \(max(1, s.wordCount / 150)) min"]
        if s.sessions > 0 { parts.append("read \(s.wordsRead) · repeated \(s.wordsRepeated)") }
        if !s.tags.isEmpty { parts.append(s.tags.map { "#\($0)" }.joined(separator: " ")) }
        return parts.joined(separator: " · ")
    }

    /// Removes empty scripts left by older versions, and titles untitled ones.
    private func cleanUpEmptyScripts() {
        for s in allScripts {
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
    @State private var tags: [String]
    var onCreate: (Script) -> Void

    init(initialTags: [String] = [], onCreate: @escaping (Script) -> Void) {
        _tags = State(initialValue: initialTags)
        self.onCreate = onCreate
    }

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
                TagEditor(tags: $tags)
                    .padding(.vertical, 6)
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
                            body: text,
                            tags: tags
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
