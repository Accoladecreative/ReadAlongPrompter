import SwiftUI
import UIKit

/// Owns everything one prompting session needs.
@Observable
final class PrompterSession {
    let engine = PrompterEngine()
    let renderer: PrompterRenderer
    let listener = SpeechListener()

    var status = "Starting…"
    var listening = false
    var pipPossible = false
    var pipActive = false
    var message: String?

    init(text: String) {
        engine.load(text)
        renderer = PrompterRenderer(engine: engine)
        renderer.onPossibleChange = { [weak self] possible in self?.pipPossible = possible }
        renderer.onActiveChange = { [weak self] active in self?.pipActive = active }
        renderer.onError = { [weak self] text in self?.message = text }
        listener.onWords = { [weak self] words in self?.engine.handleHeard(words) }
        listener.onState = { [weak self] state in self?.status = state }
    }

    @MainActor
    func begin() async {
        dlog("PROMPTER opened, \(engine.wordCount) words")
        renderer.start()
        let allowed = await SpeechListener.requestPermissions()
        guard allowed else {
            status = "Mic or speech permission is off"
            message = "Turn on Microphone and Speech Recognition for ReadAlong in the Settings app."
            return
        }
        do {
            try listener.start()
            listening = true
        } catch {
            status = "Mic failed to start"
            message = error.localizedDescription
        }
    }

    func end() {
        listener.stop()
        listening = false
        renderer.stop()
    }
}

struct PrompterView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var session: PrompterSession
    @State private var showLog = false
    @Environment(\.modelContext) private var context
    @AppStorage("highlight") private var highlight = HighlightColor.yellow.rawValue
    @AppStorage("font") private var font = PrompterFont.standard.rawValue
    let script: Script

    @AppStorage("fontSize") private var fontSize: Double = 110
    @AppStorage("mirror") private var mirror = false
    @AppStorage("autoScroll") private var autoScroll = false
    @AppStorage("speed") private var speed: Double = 70

    init(script: Script) {
        self.script = script
        _session = State(initialValue: PrompterSession(text: script.body))
    }

    /// Adds this session to the script's stats and history.
    private func saveStats() {
        let stats = session.engine.takeStats()
        guard stats.read + stats.repeated > 0 else { return }
        script.wordsRead += stats.read
        script.wordsRepeated += stats.repeated
        script.sessions += 1
        script.lastPromptedAt = Date()

        let minutes = stats.duration / 60
        let wpm = minutes > 0.1 ? Int(Double(stats.read + stats.repeated) / minutes) : 0
        let entry = PromptSession(duration: stats.duration,
                                  wordsRead: stats.read,
                                  wordsRepeated: stats.repeated,
                                  wpm: wpm)
        context.insert(entry)
        entry.script = script
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    surface
                    statusRow
                    mainButtons
                    lineButtons
                    settings
                    Text("Tap Float, then swipe up and open Camera, TikTok or Instagram. The floating window follows your voice while you record. Tap a word above to jump to it.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding()
            }
            .navigationTitle("Prompter")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") {
                        saveStats()
                        session.end()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Log") { showLog = true }
                }
            }
            .sheet(isPresented: $showLog) { LogView() }
        }
        .preferredColorScheme(.dark)
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear {
            saveStats()
            session.end()
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .task {
            applySettings()
            await session.begin()
        }
        .onChange(of: scenePhase) { dlog("SCENE \(String(describing: scenePhase))") }
        .onChange(of: fontSize) { applySettings() }
        .onChange(of: mirror) { applySettings() }
        .onChange(of: autoScroll) { applySettings() }
        .onChange(of: speed) { applySettings() }
        .onChange(of: highlight) { applySettings() }
        .onChange(of: font) { applySettings() }
        .alert("Heads up", isPresented: Binding(
            get: { session.message != nil },
            set: { if !$0 { session.message = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(session.message ?? "")
        }
    }

    // MARK: Pieces

    private var surface: some View {
        PrompterSurface(renderer: session.renderer)
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .overlay {
                GeometryReader { geo in
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { location in
                            if let i = session.renderer.wordIndex(at: location, viewSize: geo.size) {
                                session.engine.jump(to: i)
                            }
                        }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.15)))
    }

    private var statusRow: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(session.listening && !session.engine.isPaused ? Color.green : Color.gray)
                .frame(width: 8, height: 8)
            Text(session.engine.isPaused ? "Paused" : session.status)
                .font(.subheadline)
            Spacer()
            Text("Read \(session.engine.wordsRead) · rep \(session.engine.wordsRepeated) · \(session.engine.liveWPM.map { "\($0) wpm" } ?? "-- wpm")")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }

    private var mainButtons: some View {
        HStack(spacing: 12) {
            Button {
                session.engine.isPaused.toggle()
                session.renderer.refreshPlaybackState()
            } label: {
                Label(session.engine.isPaused ? "Resume" : "Pause",
                      systemImage: session.engine.isPaused ? "play.fill" : "pause.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)

            Button {
                session.renderer.togglePiP()
            } label: {
                Label(session.pipActive ? "Stop floating" : "Float",
                      systemImage: session.pipActive ? "pip.exit" : "pip.enter")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(.yellow)
            .foregroundStyle(.black)
            .disabled(!session.pipPossible && !session.pipActive)
        }
        .controlSize(.large)
    }

    private var lineButtons: some View {
        HStack(spacing: 12) {
            Button { session.engine.jump(to: 0) } label: {
                Label("Top", systemImage: "arrow.up.to.line").frame(maxWidth: .infinity)
            }
            Button { session.renderer.lineJump(-1) } label: {
                Label("Line", systemImage: "chevron.up").frame(maxWidth: .infinity)
            }
            Button { session.renderer.lineJump(1) } label: {
                Label("Line", systemImage: "chevron.down").frame(maxWidth: .infinity)
            }
        }
        .buttonStyle(.bordered)
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("Scroll", selection: $autoScroll) {
                Text("Follow my voice").tag(false)
                Text("Fixed speed").tag(true)
            }
            .pickerStyle(.segmented)

            if autoScroll {
                HStack {
                    Text("Speed")
                    Slider(value: $speed, in: 20...220)
                }
            }
            HStack {
                Text("Text size")
                Slider(value: $fontSize, in: 60...180)
            }
            Toggle("Mirror text (for glass rigs)", isOn: $mirror)
        }
        .padding()
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
    }

    private func applySettings() {
        session.renderer.fontSize = CGFloat(fontSize)
        session.renderer.mirror = mirror
        session.renderer.autoScroll = autoScroll
        session.renderer.speed = CGFloat(speed)
        session.engine.followVoice = !autoScroll
        session.renderer.highlightColor = (HighlightColor(rawValue: highlight) ?? .yellow).uiColor
        session.renderer.font = PrompterFont(rawValue: font) ?? .standard
    }
}

/// Hosts the renderer's sample buffer layer in SwiftUI.
struct PrompterSurface: UIViewRepresentable {
    let renderer: PrompterRenderer

    func makeUIView(context: Context) -> LayerHostView {
        let view = LayerHostView(hosted: renderer.displayLayer)
        view.renderer = renderer
        return view
    }

    func updateUIView(_ uiView: LayerHostView, context: Context) {}
}

final class LayerHostView: UIView {
    private let hosted: CALayer
    weak var renderer: PrompterRenderer?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        // The floating window animates out of this view, so it needs a window.
        if window != nil { renderer?.attach(sourceView: self) }
    }

    init(hosted: CALayer) {
        self.hosted = hosted
        super.init(frame: .zero)
        backgroundColor = .black
        layer.addSublayer(hosted)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        hosted.frame = bounds
    }
}

/// Shows the diagnostics log with a Copy button, so it can be pasted to Claude.
struct LogView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false
    private let log = DebugLog.shared

    var body: some View {
        NavigationStack {
            ScrollView {
                Text(log.lines.isEmpty ? "No events yet." : log.text)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            }
            .navigationTitle("Diagnostics")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Clear") { log.clear() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(copied ? "Copied" : "Copy") {
                        UIPasteboard.general.string = log.text
                        copied = true
                    }
                    .bold()
                }
                ToolbarItem(placement: .bottomBar) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }
}
