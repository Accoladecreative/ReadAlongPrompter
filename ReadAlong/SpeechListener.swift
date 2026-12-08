import AVFoundation
import Speech
import UIKit

/// Listens to the microphone with Apple's speech recognizer and reports the
/// words it hears. Runs on the phone (offline) when the device supports it,
/// restarts itself when a recognition task ends, and recovers after another
/// app (like the Camera) interrupts the microphone.
final class SpeechListener {
    var onWords: (([String]) -> Void)?
    var onState: ((String) -> Void)?

    enum ListenerError: LocalizedError {
        case noMic, noRecognizer
        var errorDescription: String? {
            switch self {
            case .noMic: return "No microphone input is available."
            case .noRecognizer: return "Speech recognition isn't available for this language on this phone."
            }
        }
    }

    private let audioEngine = AVAudioEngine()
    private let recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private let lock = NSLock()
    private var running = false
    private var generation = 0
    private var observers: [NSObjectProtocol] = []
    private var lastError = ""
    private var peak: Float = 0
    private var lastLevelLog = Date()
    private var resultCount = 0
    private var recentPeak: Float = 0
    private var lastResultTime = Date()
    private var stallCount = 0
    private var useOnDevice = true
    private var watchdog: DispatchSourceTimer?
    private var lastErrorTime = Date.distantPast

    init(locale: Locale = Locale(identifier: "en-US")) {
        recognizer = SFSpeechRecognizer(locale: locale) ?? SFSpeechRecognizer()
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            self?.handleInterruption(note)
        })
        observers.append(nc.addObserver(forName: .AVAudioEngineConfigurationChange, object: audioEngine, queue: .main) { [weak self] _ in
            dlog("MIC engine configuration changed")
            self?.recoverAudio()
        })
        for name in [UIApplication.didEnterBackgroundNotification, UIApplication.didBecomeActiveNotification] {
            observers.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                guard let self, self.running else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                    guard let self, self.running else { return }
                    dlog("SPEECH restart after app switch")
                    if !self.audioEngine.isRunning { try? self.startEngine() }
                    self.restartTask()
                }
            })
        }
        observers.append(nc.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            dlog("MIC media services reset")
            self?.recoverAudio()
        })
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    static func requestPermissions() async -> Bool {
        let speech = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) }
        }
        let mic = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            AVAudioApplication.requestRecordPermission { c.resume(returning: $0) }
        }
        return speech && mic
    }

    func start() throws {
        guard !running else { return }
        guard recognizer != nil else { throw ListenerError.noRecognizer }
        let session = AVAudioSession.sharedInstance()
        // mixWithOthers: try to share the mic and audio with other apps
        // (Camera, TikTok, Instagram) instead of fighting them for it.
        try session.setCategory(.playAndRecord, mode: .default, options: [.mixWithOthers, .defaultToSpeaker])
        try session.setActive(true)
        try startEngine()
        running = true
        dlog("MIC started, offline recognition: \(recognizer?.supportsOnDeviceRecognition ?? false)")
        restartTask()
        startWatchdog()
    }

    /// The recognizer can freeze without any error (seen when the Camera app
    /// starts recording). If the mic hears speech but no words arrive for a
    /// few seconds, restart it; after two freezes in a row, flip between
    /// offline and online recognition.
    private func startWatchdog() {
        watchdog?.cancel()
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + 1.5, repeating: 1.5)
        t.setEventHandler { [weak self] in
            guard let self, self.running else { return }
            let loud = self.recentPeak > 0.15
            self.recentPeak = 0
            // Be patient: the recognizer needs a few seconds to warm up after
            // each restart, and restarting too often means it never hears anything.
            let wait = min(6.0 + Double(self.stallCount) * 4.0, 20.0)
            guard loud, Date().timeIntervalSince(self.lastResultTime) > wait else { return }
            self.stallCount += 1
            dlog("SPEECH frozen, restarting recognizer (\(self.stallCount))")
            if !self.audioEngine.isRunning { try? self.startEngine() }
            self.restartTask()
        }
        t.resume()
        watchdog = t
    }

    func stop() {
        guard running else { return }
        running = false
        watchdog?.cancel()
        watchdog = nil
        generation += 1
        task?.cancel()
        task = nil
        lock.lock(); request?.endAudio(); request = nil; lock.unlock()
        audioEngine.inputNode.removeTap(onBus: 0)
        audioEngine.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        onState?("Stopped")
    }

    // MARK: Audio

    private func startEngine() throws {
        let input = audioEngine.inputNode
        input.removeTap(onBus: 0)
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw ListenerError.noMic }
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            self?.append(buffer)
        }
        audioEngine.prepare()
        try audioEngine.start()
    }

    private func append(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        let r = request
        lock.unlock()
        r?.append(buffer)

        // Diagnostics: loudest sample every 5 seconds, to tell "mic is silent"
        // apart from "recognizer stopped".
        if let data = buffer.floatChannelData?[0] {
            for i in 0..<Int(buffer.frameLength) { peak = max(peak, abs(data[i])) }
            recentPeak = max(recentPeak, peak)
        }
        let now = Date()
        if now.timeIntervalSince(lastLevelLog) >= 5 {
            lastLevelLog = now
            let p = peak
            peak = 0
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                let bg = UIApplication.shared.applicationState == .background
                dlog("MIC level \(String(format: "%.3f", p)) results \(self.resultCount) (\(bg ? "background" : "foreground"))")
                self.resultCount = 0
            }
        }
    }

    private func handleInterruption(_ note: Notification) {
        guard running,
              let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        let reason = (note.userInfo?[AVAudioSessionInterruptionReasonKey] as? UInt).map(String.init) ?? "none"
        let options = (note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt).map(String.init) ?? "none"
        dlog("MIC interruption \(type == .began ? "BEGAN" : "ENDED") reason \(reason) options \(options)")
        if type == .began {
            onState?("Mic taken by another app")
        } else {
            recoverAudio()
        }
    }

    /// Bring the mic back after an interruption or route change. Keeps
    /// retrying while the prompter is open.
    private func recoverAudio() {
        guard running else { return }
        do {
            try AVAudioSession.sharedInstance().setActive(true)
            if !audioEngine.isRunning { try startEngine() }
            dlog("MIC recovered, engine running: \(audioEngine.isRunning)")
            restartTask()
        } catch {
            dlog("MIC recover failed: \((error as NSError).code) \(error.localizedDescription)")
            onState?("Waiting for mic…")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                self?.recoverAudio()
            }
        }
    }

    // MARK: Recognition

    private func restartTask() {
        guard running, let recognizer else { return }
        generation += 1
        let gen = generation
        task?.cancel()

        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.taskHint = .dictation
        req.addsPunctuation = false
        let offline = recognizer.supportsOnDeviceRecognition
        if offline && useOnDevice { req.requiresOnDeviceRecognition = true }
        lastResultTime = Date()

        lock.lock()
        let old = request
        request = req
        lock.unlock()
        old?.endAudio()

        task = recognizer.recognitionTask(with: req) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self, self.running, gen == self.generation else { return }
                if let result {
                    self.resultCount += 1
                    self.lastResultTime = Date()
                    self.stallCount = 0
                    self.onWords?(result.bestTranscription.segments.map { $0.substring })
                    if result.isFinal { self.scheduleRestart(); return }
                }
                if let error {
                    let e = error as NSError
                    let msg = "SPEECH error \(e.domain) \(e.code) \(e.localizedDescription)"
                    if msg != self.lastError || Date().timeIntervalSince(self.lastErrorTime) > 10 {
                        dlog(msg)
                        self.lastError = msg
                        self.lastErrorTime = Date()
                    }
                    self.scheduleRestart()
                }
            }
        }
        onState?(offline && useOnDevice ? "Listening (offline)" : "Listening")
    }

    private func scheduleRestart() {
        generation += 1          // ignore anything else the old task reports
        let gen = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, self.running, gen == self.generation else { return }
            self.restartTask()
        }
    }
}
