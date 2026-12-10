import SwiftUI
import SwiftData

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query private var scripts: [Script]

    // Same keys the prompter uses, so changes here are the defaults there.
    @AppStorage("fontSize") private var fontSize: Double = 110
    @AppStorage("mirror") private var mirror = false
    @AppStorage("autoScroll") private var autoScroll = false
    @AppStorage("speed") private var speed: Double = 70

    @AppStorage("highlight") private var highlight = HighlightColor.yellow.rawValue
    @AppStorage("font") private var font = PrompterFont.standard.rawValue
    @State private var confirmReset = false

    private var totalRead: Int { scripts.reduce(0) { $0 + $1.wordsRead } }
    private var totalRepeated: Int { scripts.reduce(0) { $0 + $1.wordsRepeated } }
    private var totalSessions: Int { scripts.reduce(0) { $0 + $1.sessions } }

    var body: some View {
        NavigationStack {
            Form {
                Section("Your reading") {
                    stat("Words read", totalRead)
                    stat("Words repeated", totalRepeated)
                    stat("Prompting sessions", totalSessions)
                    stat("Scripts", scripts.count)
                    LabeledContent("Time reading", value: "about \(totalRead / 150) min")
                    if totalRead + totalRepeated > 0 {
                        let pct = Double(totalRepeated) / Double(totalRead + totalRepeated) * 100
                        LabeledContent("Repeat rate", value: String(format: "%.0f%%", pct))
                    }
                }

                Section {
                    Picker("Scroll", selection: $autoScroll) {
                        Text("Follow my voice").tag(false)
                        Text("Fixed speed").tag(true)
                    }
                    if autoScroll {
                        LabeledContent("Speed") { Slider(value: $speed, in: 20...220) }
                    }
                    LabeledContent("Text size") { Slider(value: $fontSize, in: 60...180) }
                    Toggle("Mirror text (for glass rigs)", isOn: $mirror)
                } header: {
                    Text("Prompter")
                } footer: {
                    Text("Repeated words are words you read again after going back, for example after tapping an earlier word or Line up for a retake.")
                }

                Section("Look") {
                    Picker("Highlight colour", selection: $highlight) {
                        ForEach(HighlightColor.allCases) { c in
                            Label { Text(c.label) } icon: {
                                Image(systemName: "circle.fill").foregroundStyle(c.color)
                            }
                            .tag(c.rawValue)
                        }
                    }
                    Picker("Font", selection: $font) {
                        ForEach(PrompterFont.allCases) { f in
                            Text(f.label).tag(f.rawValue)
                        }
                    }
                    Text("The quick brown fox")
                        .font(Font((PrompterFont(rawValue: font) ?? .standard).uiFont(size: 24) as CTFont))
                        .padding(.vertical, 4)
                        .padding(.horizontal, 6)
                        .background((HighlightColor(rawValue: highlight) ?? .yellow).color, in: RoundedRectangle(cornerRadius: 6))
                        .foregroundStyle(.black)
                }

                Section {
                    NavigationLink("Diagnostics log") { LogView() }
                    Button("Reset reading stats", role: .destructive) { confirmReset = true }
                }

                Section {
                    LabeledContent("Version", value: appVersion)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .confirmationDialog("Reset words read and repeated for all scripts?",
                                isPresented: $confirmReset, titleVisibility: .visible) {
                Button("Reset stats", role: .destructive) {
                    for s in scripts {
                        s.wordsRead = 0
                        s.wordsRepeated = 0
                        s.sessions = 0
                    }
                }
            }
        }
    }

    private func stat(_ label: String, _ value: Int) -> some View {
        LabeledContent(label, value: value.formatted())
    }

    private var appVersion: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(v) (\(b))"
    }
}
