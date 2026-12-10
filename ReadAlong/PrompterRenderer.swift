import AVKit
import UIKit

/// Draws the script into video frames and feeds them to a sample buffer layer.
/// The same layer is shown inside the app and handed to Picture in Picture,
/// which is how the script floats on top of the Camera, TikTok or Instagram.
final class PrompterRenderer: NSObject {
    let displayLayer = AVSampleBufferDisplayLayer()
    private(set) var pipController: AVPictureInPictureController?

    // Settings (set from the prompter screen)
    var fontSize: CGFloat = 110 { didSet { if oldValue != fontSize { needsRebuild = true } } }
    var mirror = false
    var highlightColor: UIColor = .systemYellow {
        didSet { if oldValue != highlightColor { needsRebuild = true } }
    }
    var font: PrompterFont = .standard {
        didSet { if oldValue != font { needsRebuild = true } }
    }
    var autoScroll = false
    /// Fixed speed mode, in frame pixels per second.
    var speed: CGFloat = 70

    var onPossibleChange: ((Bool) -> Void)?
    var onActiveChange: ((Bool) -> Void)?
    var onError: ((String) -> Void)?

    /// 16:9 makes the floating window as wide as iOS allows, so text stays big.
    static let frameSize = CGSize(width: 1280, height: 720)
    static let pad: CGFloat = 48
    /// Where the current line sits, as a fraction of the frame height.
    private let readLine: CGFloat = 0.22
    private let fps = 30

    private let engine: PrompterEngine
    private let storage = NSTextStorage()
    private let layoutManager = NSLayoutManager()
    private let container: NSTextContainer
    private var builtVersion = -1
    private var needsRebuild = true
    private var lastCurrent = -1
    private var scrollY: CGFloat = 0
    private var autoY: CGFloat = 0
    private var timer: DispatchSourceTimer?
    private var pool: CVPixelBufferPool?
    private var possibleObservation: NSKeyValueObservation?
    private var layerFailed = false
    private let pipImageView = UIImageView()
    private var feedPiP = false
    private var appObservers: [NSObjectProtocol] = []
    private var okFrames = 0
    private var busyFrames = 0
    private var failedFrames = 0
    private var lastStats = Date()

    init(engine: PrompterEngine) {
        self.engine = engine
        container = NSTextContainer(size: CGSize(width: Self.frameSize.width - Self.pad * 2,
                                                 height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        super.init()
        layoutManager.addTextContainer(container)
        storage.addLayoutManager(layoutManager)
        displayLayer.videoGravity = .resizeAspect
        displayLayer.backgroundColor = UIColor.black.cgColor

        // A running clock for the layer. PiP behaves better with one.
        var timebase: CMTimebase?
        CMTimebaseCreateWithSourceClock(allocator: kCFAllocatorDefault,
                                        sourceClock: CMClockGetHostTimeClock(),
                                        timebaseOut: &timebase)
        if let timebase {
            CMTimebaseSetTime(timebase, time: CMClockGetTime(CMClockGetHostTimeClock()))
            CMTimebaseSetRate(timebase, rate: 1)
            displayLayer.controlTimebase = timebase
        }

        let nc = NotificationCenter.default
        appObservers.append(nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            dlog("APP background (pip active: \(self?.pipController?.isPictureInPictureActive ?? false))")
        })
        appObservers.append(nc.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { _ in
            dlog("APP foreground")
        })
    }

    // MARK: Lifecycle

    func start() {
        guard timer == nil else { return }
        // A plain timer (not CADisplayLink) keeps drawing while the app is in
        // the background, which is when the floating window is on screen.
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now(), repeating: .milliseconds(1000 / fps))
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume()
        timer = t
    }

    /// Video call style Picture in Picture. iOS blocks "video playback" windows
    /// while the Camera app is on screen, but keeps call windows live, and it
    /// shows our own view (no play or pause buttons).
    func attach(sourceView: UIView) {
        guard pipController == nil, AVPictureInPictureController.isPictureInPictureSupported() else { return }
        let callVC = AVPictureInPictureVideoCallViewController()
        callVC.preferredContentSize = Self.frameSize
        callVC.view.backgroundColor = .black
        pipImageView.frame = callVC.view.bounds
        pipImageView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        pipImageView.contentMode = .scaleAspectFit
        pipImageView.backgroundColor = .black
        callVC.view.addSubview(pipImageView)

        let source = AVPictureInPictureController.ContentSource(
            activeVideoCallSourceView: sourceView,
            contentViewController: callVC
        )
        let pip = AVPictureInPictureController(contentSource: source)
        pip.delegate = self
        // Swiping home while the prompter is open floats it automatically.
        pip.canStartPictureInPictureAutomaticallyFromInline = true
        possibleObservation = pip.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] controller, _ in
            let possible = controller.isPictureInPicturePossible
            dlog("PIP possible: \(possible)")
            DispatchQueue.main.async { self?.onPossibleChange?(possible) }
        }
        pipController = pip
        dlog("PIP ready (video call style)")
    }

    func stop() {
        timer?.cancel()
        timer = nil
        if pipController?.isPictureInPictureActive == true {
            pipController?.stopPictureInPicture()
        }
        pipController?.canStartPictureInPictureAutomaticallyFromInline = false
        possibleObservation = nil
        pipController = nil
        appObservers.forEach { NotificationCenter.default.removeObserver($0) }
        appObservers.removeAll()
    }

    func togglePiP() {
        guard let pip = pipController else {
            onError?("Picture in Picture isn't supported on this device.")
            return
        }
        if pip.isPictureInPictureActive {
            pip.stopPictureInPicture()
        } else {
            pip.startPictureInPicture()
        }
    }

    func refreshPlaybackState() {
        pipController?.invalidatePlaybackState()
    }

    // MARK: Navigation helpers

    /// Which word sits under a tap on the in app preview.
    func wordIndex(at point: CGPoint, viewSize: CGSize) -> Int? {
        guard viewSize.width > 0, !engine.wordRanges.isEmpty else { return nil }
        let s = Self.frameSize.width / viewSize.width
        var x = point.x * s
        let y = point.y * s
        if mirror { x = Self.frameSize.width - x }
        let p = CGPoint(x: x - Self.pad, y: y - Self.pad + scrollY)
        if p.y < 0 { return 0 }
        let glyph = layoutManager.glyphIndex(for: p, in: container)
        return wordIndex(forCharacter: layoutManager.characterIndexForGlyph(at: glyph))
    }

    /// Move the current position one line up (-1) or down (+1).
    func lineJump(_ direction: Int) {
        let ranges = engine.wordRanges
        guard !ranges.isEmpty else { return }
        let i = min(engine.current, ranges.count - 1)
        let g = layoutManager.glyphRange(forCharacterRange: ranges[i], actualCharacterRange: nil)
        let line = layoutManager.lineFragmentRect(forGlyphAt: g.location, effectiveRange: nil)
        let y = direction > 0 ? line.maxY + 1 : line.minY - 1
        if y < 0 { engine.jump(to: 0); return }
        if y > layoutManager.usedRect(for: container).maxY { engine.jump(to: ranges.count); return }
        let glyph = layoutManager.glyphIndex(for: CGPoint(x: 0, y: y), in: container)
        engine.jump(to: wordIndex(forCharacter: layoutManager.characterIndexForGlyph(at: glyph)))
    }

    private func wordIndex(forCharacter c: Int) -> Int {
        let ranges = engine.wordRanges
        var lo = 0
        var hi = ranges.count - 1
        while lo < hi {
            let mid = (lo + hi) / 2
            if ranges[mid].location + ranges[mid].length <= c { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    // MARK: Frame loop

    private func tick() {
        if needsRebuild || builtVersion != engine.version { rebuild() }

        if engine.current != lastCurrent {
            lastCurrent = engine.current
            applyHighlight()
            autoY = targetY(for: engine.current)    // a tap or jump re-syncs fixed speed mode
        }

        let target: CGFloat
        if autoScroll {
            if !engine.isPaused { autoY += speed / CGFloat(fps) }
            target = autoY
        } else {
            target = targetY(for: engine.current)
        }
        scrollY += (target - scrollY) * 0.2
        render()
    }

    private func targetY(for index: Int) -> CGFloat {
        let ranges = engine.wordRanges
        guard !ranges.isEmpty else { return 0 }
        let i = min(max(index, 0), ranges.count - 1)
        let g = layoutManager.glyphRange(forCharacterRange: ranges[i], actualCharacterRange: nil)
        let rect = layoutManager.boundingRect(forGlyphRange: g, in: container)
        // Put the top of the current word's line on the reading line.
        return rect.minY + Self.pad - Self.frameSize.height * readLine
    }

    private func rebuild() {
        let para = NSMutableParagraphStyle()
        para.lineHeightMultiple = 1.05
        para.paragraphSpacing = fontSize * 0.5
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font.uiFont(size: fontSize),
            .foregroundColor: UIColor.white,
            .paragraphStyle: para
        ]
        storage.setAttributedString(NSAttributedString(string: engine.displayText, attributes: attrs))
        layoutManager.ensureLayout(for: container)
        builtVersion = engine.version
        needsRebuild = false
        lastCurrent = -1          // forces highlight and position refresh
    }

    private func applyHighlight() {
        let ranges = engine.wordRanges
        let full = NSRange(location: 0, length: storage.length)
        guard full.length > 0 else { return }
        let cur = engine.current
        storage.beginEditing()
        storage.removeAttribute(.backgroundColor, range: full)
        storage.addAttribute(.foregroundColor, value: UIColor.white, range: full)
        if cur > 0 && !ranges.isEmpty {
            let lastSaid = ranges[min(cur, ranges.count) - 1]
            storage.addAttribute(.foregroundColor,
                                 value: UIColor(white: 1, alpha: 0.35),
                                 range: NSRange(location: 0, length: lastSaid.location + lastSaid.length))
        }
        if cur < ranges.count {
            storage.addAttribute(.foregroundColor, value: UIColor.black, range: ranges[cur])
            storage.addAttribute(.backgroundColor, value: highlightColor, range: ranges[cur])
        }
        storage.endEditing()
    }

    private func render() {
        guard let pb = makePixelBuffer() else { return }
        let w = Int(Self.frameSize.width)
        let h = Int(Self.frameSize.height)

        CVPixelBufferLockBaseAddress(pb, [])
        if let ctx = CGContext(
            data: CVPixelBufferGetBaseAddress(pb),
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(pb),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) {
            // Flip to UIKit coordinates (origin top left).
            ctx.translateBy(x: 0, y: CGFloat(h))
            ctx.scaleBy(x: 1, y: -1)
            ctx.setFillColor(UIColor.black.cgColor)
            ctx.fill(CGRect(origin: .zero, size: Self.frameSize))

            // Small yellow marker on the reading line.
            ctx.setFillColor(highlightColor.cgColor)
            ctx.fill(CGRect(x: 12, y: Self.frameSize.height * readLine + fontSize * 0.15,
                            width: 12, height: fontSize * 0.8))

            if mirror {
                ctx.translateBy(x: Self.frameSize.width, y: 0)
                ctx.scaleBy(x: -1, y: 1)
            }

            UIGraphicsPushContext(ctx)
            let origin = CGPoint(x: Self.pad, y: Self.pad - scrollY)
            let visible = CGRect(x: 0, y: scrollY - Self.pad,
                                 width: container.size.width, height: Self.frameSize.height + Self.pad)
            let glyphs = layoutManager.glyphRange(forBoundingRect: visible, in: container)
            layoutManager.drawBackground(forGlyphRange: glyphs, at: origin)
            layoutManager.drawGlyphs(forGlyphRange: glyphs, at: origin)

            if engine.isPaused {
                if mirror {     // undo the mirror for the banner
                    ctx.scaleBy(x: -1, y: 1)
                    ctx.translateBy(x: -Self.frameSize.width, y: 0)
                }
                let bar = CGRect(x: 0, y: Self.frameSize.height - 150, width: Self.frameSize.width, height: 150)
                ctx.setFillColor(UIColor.systemRed.withAlphaComponent(0.9).cgColor)
                ctx.fill(bar)
                let style = NSMutableParagraphStyle()
                style.alignment = .center
                let label = NSAttributedString(string: "PAUSED · resume in ReadAlong", attributes: [
                    .font: UIFont.systemFont(ofSize: 64, weight: .heavy),
                    .foregroundColor: UIColor.white,
                    .paragraphStyle: style
                ])
                label.draw(in: bar.insetBy(dx: 20, dy: 38))
            }
            UIGraphicsPopContext()

            if feedPiP, let image = ctx.makeImage() {
                pipImageView.image = UIImage(cgImage: image)
            }
        }
        CVPixelBufferUnlockBaseAddress(pb, [])

        if let sb = makeSampleBuffer(pb) {
            let renderer = displayLayer.sampleBufferRenderer
            if renderer.status == .failed {
                failedFrames += 1
                if !layerFailed {
                    layerFailed = true
                    let err = renderer.error as NSError?
                    dlog("LAYER failed: \(err?.domain ?? "?") \(err?.code ?? 0) \(err?.localizedDescription ?? "")")
                }
                // Keep the last image on screen, just clear the queue.
                renderer.flush()
            } else if layerFailed {
                layerFailed = false
                dlog("LAYER recovered")
            }
            if renderer.isReadyForMoreMediaData {
                renderer.enqueue(sb)
                okFrames += 1
            } else {
                busyFrames += 1
            }
        }

        let now = Date()
        if now.timeIntervalSince(lastStats) >= 5 {
            lastStats = now
            let state: String
            switch UIApplication.shared.applicationState {
            case .active: state = "active"
            case .inactive: state = "inactive"
            case .background: state = "background"
            @unknown default: state = "unknown"
            }
            dlog("FRAMES last 5s: ok \(okFrames), busy \(busyFrames), failed \(failedFrames), app \(state), pip \(pipController?.isPictureInPictureActive ?? false), word \(engine.current)")
            okFrames = 0; busyFrames = 0; failedFrames = 0
        }
    }

    private func makePixelBuffer() -> CVPixelBuffer? {
        if pool == nil {
            let attrs: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: Int(Self.frameSize.width),
                kCVPixelBufferHeightKey as String: Int(Self.frameSize.height),
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
                kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
            ]
            CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attrs as CFDictionary, &pool)
        }
        guard let pool else { return nil }
        var pb: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pb)
        return pb
    }

    private func makeSampleBuffer(_ pb: CVPixelBuffer) -> CMSampleBuffer? {
        var format: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault,
                                                     imageBuffer: pb,
                                                     formatDescriptionOut: &format)
        guard let format else { return nil }
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: CMTimeScale(fps)),
            presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
            decodeTimeStamp: .invalid
        )
        var sb: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault,
                                                 imageBuffer: pb,
                                                 formatDescription: format,
                                                 sampleTiming: &timing,
                                                 sampleBufferOut: &sb)
        guard let sb else { return nil }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: true),
           CFArrayGetCount(attachments) > 0 {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(dict,
                                 Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        return sb
    }
}

// MARK: Picture in Picture

extension PrompterRenderer: AVPictureInPictureSampleBufferPlaybackDelegate {
    /// The play/pause button on the floating window pauses and resumes following.
    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, setPlaying playing: Bool) {
        // iOS sends "pause" by itself when the Camera opens. Ignore pauses
        // from the floating window so following never stops behind your back;
        // pause from inside the app instead. "Play" still resumes.
        dlog("PIP play button: \(playing ? "play" : "pause (ignored)")")
        if playing { engine.isPaused = false }
        pictureInPictureController.invalidatePlaybackState()
    }

    func pictureInPictureControllerTimeRangeForPlayback(_ pictureInPictureController: AVPictureInPictureController) -> CMTimeRange {
        // Live content: no scrubber.
        CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity)
    }

    func pictureInPictureControllerIsPlaybackPaused(_ pictureInPictureController: AVPictureInPictureController) -> Bool {
        engine.isPaused
    }

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController,
                                    didTransitionToRenderSize newRenderSize: CMVideoDimensions) {}

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController,
                                    skipByInterval skipInterval: CMTime,
                                    completion completionHandler: @escaping () -> Void) {
        lineJump(skipInterval.seconds >= 0 ? 1 : -1)
        completionHandler()
    }
}

extension PrompterRenderer: AVPictureInPictureControllerDelegate {
    func pictureInPictureControllerWillStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        dlog("PIP will start")
        feedPiP = true
    }

    func pictureInPictureControllerDidStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        dlog("PIP started")
        onActiveChange?(true)
    }

    func pictureInPictureControllerWillStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        dlog("PIP will stop")
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        dlog("PIP stopped")
        feedPiP = false
        onActiveChange?(false)
    }

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController,
                                    failedToStartPictureInPictureWithError error: Error) {
        let e = error as NSError
        dlog("PIP failed to start: \(e.domain) \(e.code) \(e.localizedDescription)")
        onError?("Couldn't float the prompter: \(error.localizedDescription)")
    }

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController,
                                    restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        dlog("PIP restore app requested")
        completionHandler(true)
    }
}
