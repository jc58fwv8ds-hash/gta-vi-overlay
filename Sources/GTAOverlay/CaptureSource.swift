import AppKit
import AVFoundation
import CoreImage

enum CaptureError: LocalizedError {
    case deviceNotFound
    case cameraPermissionDenied
    case cannotAddInput
    case cannotAddOutput
    case cannotStart
    case startStalled
    case frameUnavailable
    case audioUnavailable
    case restartExhausted

    var errorDescription: String? {
        switch self {
        case .deviceNotFound: "No external video capture device is available."
        case .cameraPermissionDenied: "Camera access is off for FreeCapture. Enable it in System Settings > Privacy & Security > Camera."
        case .cannotAddInput: "The capture device could not be opened."
        case .cannotAddOutput: "The video frame output could not be configured."
        case .cannotStart: "The capture session did not start."
        case .startStalled: "The capture session did not start within 10 seconds. If a camera permission dialog is waiting behind other windows, approve it, then start capture again."
        case .frameUnavailable: "The capture device returned an unreadable frame."
        case .audioUnavailable: "Game audio is not arriving from the capture device."
        case .restartExhausted: "The capture session kept failing and automatic restarts are exhausted. Check the capture device connection, then start capture again."
        }
    }
}

final class CaptureSource: NSObject, InputSource, AVCaptureVideoDataOutputSampleBufferDelegate,
    AVCaptureAudioDataOutputSampleBufferDelegate {
    let deviceName: String
    let contentView: NSView
    var onResult: ((OCRResult, TimeInterval) -> Void)?
    var onError: ((Error) -> Void)?
    var onReady: (() -> Void)?
    var onEnd: (() -> Void)?
    var onDiagnostic: ((String, [String: Any]) -> Void)?

    private var device: AVCaptureDevice
    private let session = AVCaptureSession()
    private let output = AVCaptureVideoDataOutput()
    private let audioOutput = AVCaptureAudioDataOutput()
    private let audioPreview = AVCaptureAudioPreviewOutput()
    private let audioQueue = DispatchQueue(label: "GTAOverlay.capture.audio")
    private let recorder = CaptureRecorder()
    /// Called once if the recording writer fails mid-recording (e.g. disk
    /// full at high bit rates), so the UI can stop pretending all is well.
    /// Carries the failed recording's ID so the delegate can route the
    /// failure to the recording it belongs to (third review P0-02).
    var onRecordingFailure: ((UUID?, String) -> Void)?
    /// Called when a recording that was stopped internally (device
    /// disconnect, input teardown) actually finished and saved, so
    /// the UI can report the saved file instead of hanging in its
    /// recording state (review P0-02).
    var onRecordingFinished: ((CaptureRecorder.Result) -> Void)?
    /// The subtitle text currently on screen, supplied by the app
    /// delegate ("" when nothing is shown or subtitles are off).
    /// While a recording runs, frames recorded while this returns
    /// a non-empty text get the text burned in (user request,
    /// 2026-11-28 (Sat): a recording made with subtitles on keeps
    /// them in the file). Only the recorder's copy of the frame is
    /// composited — the OCR and preview paths keep the original,
    /// because burned text sits in the subtitle band and would
    /// feed straight back into the subtitle OCR.
    var subtitleTextProvider: (() -> String)?
    /// The English subtitle's top (normalized from the bottom), so the burned
    /// plate sits above it like the one on screen (addendum 7).
    var subtitleTopProvider: (() -> CGFloat)?
    /// The reading panel's blocks while it is on screen ([] otherwise);
    /// burned into the right side of recorded frames (note 0140).
    var readingPanelProvider: (() -> [(translation: String, source: String)])?
    /// The book view's translations while it is up (note 0227); burned
    /// into the right half of the frame, taking the panel's place.
    var bookProvider: (() -> [(translation: String, source: String)])?
    /// Phone plates on screen (addendum 2026-12-01), burned in too.
    var platesProvider: (() -> [PhonePlates.Plate])?
    private var burnInPlatesCache: (key: String, image: CIImage, width: Int, height: Int)?
    private var burnInPanelCache: (key: String, image: CIImage, width: Int, height: Int)?
    /// Frames that carried a burned-in subtitle this
    /// recording. Written on the frame queue, reset when a
    /// recording starts, read and cleared when it stops —
    /// three different execution paths, so every access goes
    /// through burnedFramesLock (fourth review R4-05).
    private var burnedSubtitleFrames = 0
    private let burnedFramesLock = NSLock()
    /// Expected frame dimensions for the live recording (the
    /// device format's), and whether a mismatch was already
    /// reported for it (fourth review 4R.1): the session can
    /// silently deliver a different size than the format
    /// promises, and the saved file must not be the first
    /// place that surfaces.
    private var recordingExpectedWidth = 0
    private var recordingExpectedHeight = 0
    private var dimensionMismatchReported = false
    private let burnInContext = CIContext()
    private var burnInPlateCache: (text: String, image: CIImage, width: Int, height: Int)?
    private var videoWindowFrames = 0
    private var videoWindowStartedAt = 0.0
    private var lastAudioSampleAtStorage = 0.0
    private var audioConfiguredStorage = false
    private var audioWindowSamples = 0
    private var audioWindowBuffers = 0
    private var audioWindowStartedAt = 0.0
    private var audioSampleRate = 0.0
    private let sessionQueue = DispatchQueue(label: "GTAOverlay.capture.session")
    private let frameQueue = DispatchQueue(label: "GTAOverlay.capture.frames", qos: .userInitiated)
    /// The OCR queue and engine are replaceable. If a Vision
    /// call wedges inside recognize(), the serial queue it
    /// runs on is blocked forever and the processing flag
    /// stays set, so every later frame is skipped and
    /// subtitles simply stop while video and audio carry on
    /// (session A87FBAA1, 2026-11-28 (Sat): last completion
    /// 16:20:54, then nothing). Recovery abandons the wedged
    /// queue and engine wholesale and starts over on a fresh
    /// pair; the generation counter keeps the zombie block,
    /// if it ever returns, from clearing the new generation's
    /// processing flag or delivering its stale frame. The
    /// swap state is guarded by ocrSwapLock; the recognize
    /// call itself runs on a captured engine reference,
    /// outside the lock.
    private var ocrQueue = DispatchQueue(label: "GTAOverlay.capture.vision", qos: .userInitiated)
    private let ocrSwapLock = NSLock()
    private var ocrGeneration = 0
    private let context = CIContext()
    private var ocrJapanese = false
    private var ocr = SubtitleOCR()
    /// Last time a subtitle OCR dispatch completed, success
    /// or failure. Stamped by the dispatch block itself after
    /// its Result exists: a wedge inside recognize() prevents
    /// the stamp, which is exactly what the health check
    /// watches for.
    private var lastOCRCompletionStorage = Date()
    var lastSubtitleOCRCompletionAt: Date {
        ocrSwapLock.lock(); defer { ocrSwapLock.unlock() }
        return lastOCRCompletionStorage
    }
    private func stampOCRCompletion() {
        ocrSwapLock.lock()
        lastOCRCompletionStorage = Date()
        ocrRecoveriesWithoutCompletion = 0
        poolResetsWithoutCompletion = 0
        ocrSwapLock.unlock()
    }
    /// Recoveries since the last completed OCR dispatch.
    private var ocrRecoveriesWithoutCompletion = 0
    /// Pool resets since the last completed OCR dispatch (addendum 8).
    private var poolResetsWithoutCompletion = 0
    /// A device disconnect was seen and the session input has not been
    /// rebuilt from a fresh device yet (addendum 8). Guarded by stateLock.
    private var deviceWasDisconnected = false
    /// True after one recovery with no completion since
    /// (5W-0; it was two before 2026-11-28 (Sat) 20:4x, and the
    /// second swap never once helped). Original rationale:
    /// after two recoveries with no completion in
    /// between: the queue and the engine were both replaced
    /// and recognition still does not return, so the wedge
    /// sits below them, in Vision's process-wide capacity
    /// queue (confirmed by stack sample, 2026-11-28 (Sat)
    /// 16:32: every wedged thread parked in
    /// VNControlledCapacityTasksQueue waiting for a slot).
    /// Only a fresh process clears that; the app delegate
    /// escalates this to a self-relaunch.
    var subtitleOCRWedgeSuspected: Bool {
        ocrSwapLock.lock(); defer { ocrSwapLock.unlock() }
        return ocrRecoveriesWithoutCompletion >= 1
    }
    /// Whether the stall condition holds right now (frames
    /// flowing, no completion for over eight seconds). The
    /// app delegate uses it to drop on-screen reading chips
    /// the moment a stall is detected: while Vision is
    /// wedged, the scans that would revalidate the chips
    /// never complete, so without this they outlive their
    /// screen until the 15-second TTL (user report,
    /// 2026-11-28 (Sat) 16:38).
    /// Phase 5W-0 (2026-11-28 (Sat) 20:4x): 8 s -> 3 s. Measured
    /// over every session of the day, completions outside a real
    /// wedge were never more than 1.27 s apart (44,917 performs,
    /// max 435 ms), while the 8 s threshold plus a second 10 s
    /// wait for an engine swap that recovered 0 times out of 6
    /// made each wedge cost about 19 s of subtitles. The wedge is
    /// now escalated to a relaunch at the FIRST stall
    /// (subtitleOCRWedgeSuspected at one recovery).
    static let subtitleStallSeconds: TimeInterval = 3
    /// Per-request deadline for the subtitle worker (design 3.3):
    /// about 4.6 times the slowest in-process perform of the day
    /// (435 ms over 44,917).
    static let workerSubtitleDeadline: TimeInterval = 2
    /// The subtitle OCR worker pool (5W-3, hot standby since note
    /// 2156), created on first use. Guarded by ocrSwapLock.
    private var subtitleWorker: OCRWorkerPool?
    private var workerUnavailableLogged = false
    private var workerUnavailableLastText = ""
    private var workerUnavailableLastAt: CFAbsoluteTime = 0

    /// The worker pool to use for this frame, or nil for the
    /// in-process engine (only when `ocrWorker` is explicitly off).
    private func subtitleWorkerIfEnabled() -> OCRWorkerPool? {
        let defaults = UserDefaults.standard
        // Workers are the default (note 2151); only an explicit
        // `ocrWorker = NO` runs Vision in process.
        guard defaults.object(forKey: "ocrWorker") == nil || defaults.bool(forKey: "ocrWorker"),
              let executable = Bundle.main.executableURL else { return nil }
        let kind = ocrJapanese ? "subtitle-ja" : "subtitle"
        ocrSwapLock.lock()
        var retired: OCRWorkerPool?
        if subtitleWorker?.kind != kind {
            retired = subtitleWorker
            let pool = OCRWorkerPool(kind: kind, executableURL: executable)
            pool.onEvent = { [weak self] name, fields in self?.onDiagnostic?(name, fields) }
            subtitleWorker = pool
            onDiagnostic?("ocr_worker_enabled", ["kind": kind, "standby": true])
        }
        let worker = subtitleWorker
        ocrSwapLock.unlock()
        retired?.terminate()
        return worker
    }
    var isSubtitleOCRStalled: Bool {
        guard !stopped, everFlowed(), framesFlowing() else { return false }
        return Date().timeIntervalSince(lastSubtitleOCRCompletionAt) > Self.subtitleStallSeconds
    }
    /// The queue/engine/generation one dispatch runs with.
    private func ocrDispatchSet() -> (queue: DispatchQueue, engine: SubtitleOCR, generation: Int) {
        ocrSwapLock.lock(); defer { ocrSwapLock.unlock() }
        return (ocrQueue, ocr, ocrGeneration)
    }
    /// Abandons the current OCR queue and engine and starts
    /// fresh. The wedged block is left behind on its queue;
    /// if it ever completes, its generation is stale and its
    /// result drops out.
    func recoverSubtitleOCR() {
        ocrSwapLock.lock()
        ocrQueue = DispatchQueue(label: "GTAOverlay.capture.vision", qos: .userInitiated)
        ocr = makeOCR(japanese: ocrJapanese)
        ocrGeneration += 1
        let generation = ocrGeneration
        ocrRecoveriesWithoutCompletion += 1
        lastOCRCompletionStorage = Date()
        ocrSwapLock.unlock()
        frameQueue.async { [weak self] in self?.processing = false }
        onDiagnostic?("subtitle_ocr_recovered", ["generation": generation])
    }
    /// Replaces the subtitle worker pool wholesale (addendum 8): the
    /// old pool's processes are terminated and a fresh pool starts
    /// warming. The completion clock is stamped once so the new pool
    /// gets its warm-up time before the stall check judges it again.
    func resetSubtitleWorkerPool() {
        ocrSwapLock.lock()
        let old = subtitleWorker
        subtitleWorker = nil
        poolResetsWithoutCompletion += 1
        let resets = poolResetsWithoutCompletion
        lastOCRCompletionStorage = Date()
        ocrSwapLock.unlock()
        old?.terminate()
        onDiagnostic?("ocr_worker_pool_reset", ["resets": resets])
        _ = subtitleWorkerIfEnabled()
    }
    private var lastSampleAt = 0.0
    // Idle thinning state (note 2158). The band signature and log
    // markers live on the frame queue; the text time and the full-
    // frame signature are shared, under stateLock.
    private var lastOCRBandSignature: [UInt8] = []
    private var lastOCRTextiness = 0
    private var loggedOCRInterval: Double = 0.25
    private var lastWakeLoggedAt: Double = 0
    private var lastSubtitleTextAtStorage: Double = 0
    private var latestFullSignatureStorage: [UInt8] = []

    /// Seconds since the subtitle OCR last returned any text.
    var secondsSinceSubtitleText: Double {
        let inputStartedAt = startedAt
        stateLock.lock(); defer { stateLock.unlock() }
        return CACurrentMediaTime() - max(lastSubtitleTextAtStorage, inputStartedAt)
    }

    /// A coarse luma grid of the latest frame (32 x 18), for the
    /// screen scans' idle check.
    var latestFullSignature: [UInt8] {
        stateLock.lock(); defer { stateLock.unlock() }
        return latestFullSignatureStorage
    }

    /// Mean luma of `cols` x `rows` cells over the given vertical
    /// span (0 = top of frame, 1 = bottom), sampled sparsely: luma
    /// plane for bi-planar YUV, green channel for BGRA.
    static func lumaSignature(_ buffer: CVPixelBuffer, top: Double, bottom: Double,
                              cols: Int, rows: Int) -> [UInt8] {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let planar = CVPixelBufferIsPlanar(buffer)
        guard let base = planar ? CVPixelBufferGetBaseAddressOfPlane(buffer, 0)
                                : CVPixelBufferGetBaseAddress(buffer) else { return [] }
        let width = planar ? CVPixelBufferGetWidthOfPlane(buffer, 0) : CVPixelBufferGetWidth(buffer)
        let height = planar ? CVPixelBufferGetHeightOfPlane(buffer, 0) : CVPixelBufferGetHeight(buffer)
        let bytesPerRow = planar ? CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
                                 : CVPixelBufferGetBytesPerRow(buffer)
        let stride = planar ? 1 : 4, offset = planar ? 0 : 1
        let pixels = base.assumingMemoryBound(to: UInt8.self)
        let y0 = Int(Double(height) * top), y1 = Int(Double(height) * bottom)
        var out = [UInt8](repeating: 0, count: cols * rows)
        for r in 0..<rows {
            for c in 0..<cols {
                var sum = 0
                // 3 x 3 samples per cell.
                for sy in 0..<3 {
                    let y = min(height - 1, y0 + ((r * 3 + sy) * (y1 - y0)) / (rows * 3))
                    for sx in 0..<3 {
                        let x = min(width - 1, ((c * 3 + sx) * width) / (cols * 3))
                        sum += Int(pixels[y * bytesPerRow + x * stride + offset])
                    }
                }
                out[r * cols + c] = UInt8(sum / 9)
            }
        }
        return out
    }

    /// How subtitle-like the subtitle rows look (note 2158, second
    /// cut): sharp luma steps (> 90 levels between samples 2 px apart)
    /// counted along ten rows in the band where dialogue sits (frame
    /// height 80-95 % from the top) across the middle 60 % of the
    /// width. White glyphs with dark outlines make many such steps;
    /// a moving background makes few. Calibrated on recordings with
    /// `--textiness-bench`.
    static func textiness(_ pixels: UnsafePointer<UInt8>, width: Int, height: Int,
                          bytesPerRow: Int, stride: Int, offset: Int) -> Int {
        var steps = 0
        let x0 = width / 5, x1 = width * 4 / 5
        for r in 0..<10 {
            let y = Int(Double(height) * (0.80 + 0.15 * Double(r) / 9))
            let row = pixels + y * bytesPerRow + offset
            var previous = Int(row[x0 * stride])
            var x = x0 + 2
            while x < x1 {
                let value = Int(row[x * stride])
                if abs(value - previous) > 90 { steps += 1 }
                previous = value
                x += 2
            }
        }
        return steps
    }

    static func textiness(_ buffer: CVPixelBuffer) -> Int {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let planar = CVPixelBufferIsPlanar(buffer)
        guard let base = planar ? CVPixelBufferGetBaseAddressOfPlane(buffer, 0)
                                : CVPixelBufferGetBaseAddress(buffer) else { return 0 }
        return textiness(base.assumingMemoryBound(to: UInt8.self),
                         width: planar ? CVPixelBufferGetWidthOfPlane(buffer, 0) : CVPixelBufferGetWidth(buffer),
                         height: planar ? CVPixelBufferGetHeightOfPlane(buffer, 0) : CVPixelBufferGetHeight(buffer),
                         bytesPerRow: planar ? CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
                                             : CVPixelBufferGetBytesPerRow(buffer),
                         stride: planar ? 1 : 4, offset: planar ? 0 : 1)
    }

    /// A change worth reading: three or more cells moved by more than
    /// 24 levels (text appearing is strong and local; sensor noise
    /// and slow fades are not).
    static func signatureChanged(_ a: [UInt8], _ b: [UInt8]) -> Bool {
        guard a.count == b.count, !a.isEmpty else { return true }
        var cells = 0
        for i in a.indices where abs(Int(a[i]) - Int(b[i])) > 24 {
            cells += 1
            if cells >= 3 { return true }
        }
        return false
    }
    private var startedAtStorage = 0.0
    private var processing = false
    private var stoppedStorage = false
    private var startWatchdog: DispatchWorkItem?
    private var runtimeErrorObserver: NSObjectProtocol?
    /// Addendum 17: the last restart-deferral reason already
    /// logged, so a long-lived bad state does not log every retry.
    private var lastRestartDeferredReason: String?
    private var latestFrameStorage: CGImage?
    private let frameLock = NSLock()

    var latestFrame: CGImage? {
        frameLock.lock()
        defer { frameLock.unlock() }
        return latestFrameStorage
    }

    // Session state shared between the main thread, the session queue,
    // the frame/OCR queues and the audio queue. Every access goes
    // through stateLock (review item 7): unguarded, these were data
    // races that only needed the wrong interleaving to bite.
    private let stateLock = NSLock()
    private var stopped: Bool {
        get { stateLock.lock(); defer { stateLock.unlock() }; return stoppedStorage }
        set { stateLock.lock(); defer { stateLock.unlock() }; stoppedStorage = newValue }
    }
    private var startedAt: Double {
        get { stateLock.lock(); defer { stateLock.unlock() }; return startedAtStorage }
        set { stateLock.lock(); defer { stateLock.unlock() }; startedAtStorage = newValue }
    }
    private var audioConfigured: Bool {
        get { stateLock.lock(); defer { stateLock.unlock() }; return audioConfiguredStorage }
        set { stateLock.lock(); defer { stateLock.unlock() }; audioConfiguredStorage = newValue }
    }
    private var lastAudioSampleAt: Double {
        get { stateLock.lock(); defer { stateLock.unlock() }; return lastAudioSampleAtStorage }
        set { stateLock.lock(); defer { stateLock.unlock() }; lastAudioSampleAtStorage = newValue }
    }
    // The restart budget and its flow evidence live together
    // and are only touched through the two methods below, each
    // under a single stateLock hold (third review P1-11): the
    // budget used to be two separately-locked properties, so a
    // claim and a refill could interleave and lose an update.
    private var runtimeRestartAttemptsStorage = 0
    /// When the current run of flowing frames began (media
    /// time); 0 while no run is in progress.
    private var runtimeFlowStartedAtStorage = 0.0
    /// Media time of the most recent video frame.
    private var lastVideoFrameAtStorage = 0.0
    /// Frames seen in the current flow run.
    private var runtimeFlowFramesStorage = 0

    private var runtimeRestartAttempts: Int {
        stateLock.lock(); defer { stateLock.unlock() }
        return runtimeRestartAttemptsStorage
    }

    /// Notes a video frame as budget evidence; returns true
    /// when the budget just refilled. The refill rule (second
    /// review P1-11, tightened by the third review): ten
    /// seconds of flow with no gap over two seconds and at
    /// least sixty frames. Elapsed time alone proved nothing:
    /// one frame, ten seconds of silence and one more frame
    /// used to count as ten seconds of flow.
    /// Backoff state after the restart budget is spent (note 2151),
    /// guarded by stateLock.
    private var backoffActive = false
    private var backoffDelay: Double = 10
    private var backoffNextRestartAt: Double = 0

    private func noteFrameForBudget(at capturedAt: Double) -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        let previousFrameAt = lastVideoFrameAtStorage
        lastVideoFrameAtStorage = capturedAt
        guard runtimeRestartAttemptsStorage > 0 else {
            runtimeFlowStartedAtStorage = 0
            runtimeFlowFramesStorage = 0
            return false
        }
        if runtimeFlowStartedAtStorage == 0
            || (previousFrameAt > 0 && capturedAt - previousFrameAt > 2) {
            runtimeFlowStartedAtStorage = capturedAt
            runtimeFlowFramesStorage = 0
        }
        runtimeFlowFramesStorage += 1
        guard capturedAt - runtimeFlowStartedAtStorage >= 10,
              runtimeFlowFramesStorage >= 60 else { return false }
        runtimeRestartAttemptsStorage = 0
        backoffActive = false
        backoffDelay = 10
        backoffNextRestartAt = 0
        runtimeFlowStartedAtStorage = 0
        runtimeFlowFramesStorage = 0
        return true
    }

    /// Claims one restart from the budget, atomically: true
    /// when a restart is allowed (and now counted), false when
    /// the budget is exhausted. Claiming also voids the
    /// current flow run — the refill must be earned by the
    /// run that follows the restart.
    private func claimRestartBudget() -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        guard runtimeRestartAttemptsStorage < 3 else { return false }
        runtimeRestartAttemptsStorage += 1
        runtimeFlowStartedAtStorage = 0
        runtimeFlowFramesStorage = 0
        return true
    }

    /// Whether video frames arrived within the last three
    /// seconds.
    private func framesFlowing() -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return lastVideoFrameAtStorage > 0
            && CACurrentMediaTime() - lastVideoFrameAtStorage < 3
    }

    /// Whether any frame has ever arrived on this input.
    private func everFlowed() -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return lastVideoFrameAtStorage > 0
    }

    /// The one restart procedure (runs on sessionQueue),
    /// shared by the runtime-error path, the reconnect path
    /// and the independent health check (fourth review 3R.2):
    /// claim the budget, stop, start, record. Exhaustion is
    /// surfaced, not just logged — a dead session that looks
    /// alive is worse than a stopped one (second review P1-11).
    private func restartSessionLocked(reason: String?) {
        rebuildInputIfDeviceReturnedLocked()
        // Addendum 17 (2026-12-02 (Wed)): startRunning throws an
        // NSException when the session's video input points at a
        // device that is gone, or when the session has no inputs
        // at all — and Swift cannot catch NSExceptions, so the
        // throw aborts the process. That is what killed the app
        // at 22:11 on 2026-12-02: a runtime error fired a restart
        // ten seconds after the last frame had flowed normally,
        // into exactly the teardown window where the board can
        // already be gone. Defer the start instead; the device
        // observers and the two-second health check retry, and
        // the session starts once the state clears.
        let videoInputGone = session.inputs
            .compactMap { $0 as? AVCaptureDeviceInput }
            .contains { $0.device.hasMediaType(.video) && !$0.device.isConnected }
        let deferredReason: String? = videoInputGone ? "device_disconnected"
            : (session.inputs.isEmpty ? "no_inputs" : nil)
        if let deferredReason {
            if lastRestartDeferredReason != deferredReason {
                lastRestartDeferredReason = deferredReason
                var fields: [String: Any] = ["deferred": deferredReason]
                if let reason { fields["reason"] = reason }
                onDiagnostic?("capture_restart_deferred", fields)
            }
            return
        }
        lastRestartDeferredReason = nil
        guard claimRestartBudget() else {
            // Note 2151: exhaustion no longer stops the input or
            // the app. Restarts continue with a backoff (10, 20,
            // 40, then every 60 s) until frames flow again and the
            // budget refills. A recording keeps its writer open
            // across these restarts: frames are missing for the
            // gap, the file is not broken.
            let now = CACurrentMediaTime()
            stateLock.lock()
            let due = now >= backoffNextRestartAt
            let delay = backoffDelay
            if due {
                backoffNextRestartAt = now + delay
                backoffDelay = min(60, delay * 2)
            }
            let firstExhaustion = !backoffActive
            backoffActive = true
            stateLock.unlock()
            if firstExhaustion {
                var fields: [String: Any] = ["attempts": runtimeRestartAttempts]
                if let reason { fields["reason"] = reason }
                onDiagnostic?("capture_restart_exhausted", fields)
            }
            guard due else { return }
            if session.isRunning { session.stopRunning() }
            session.startRunning()
            var fields: [String: Any] = ["running": session.isRunning, "next_delay_s": delay]
            if let reason { fields["reason"] = reason }
            onDiagnostic?("capture_restart_backoff", fields)
            return
        }
        if session.isRunning { session.stopRunning() }
        session.startRunning()
        var fields: [String: Any] = ["running": session.isRunning,
                                     "attempt": runtimeRestartAttempts]
        if let reason { fields["reason"] = reason }
        onDiagnostic?("capture_restart", fields)
    }

    /// After a disconnect, the session's input points at a device
    /// instance that will never flow again; stop/start alone looped
    /// against it (addendum 8, session D968ECA0: health_stalled every
    /// two seconds until the log ends). When the board is back in
    /// discovery, swap every input for the fresh device before the
    /// restart. Runs on sessionQueue (called from restartSessionLocked).
    private func rebuildInputIfDeviceReturnedLocked() {
        stateLock.lock()
        let wasDisconnected = deviceWasDisconnected
        stateLock.unlock()
        guard wasDisconnected else { return }
        let devices = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.external], mediaType: .video, position: .unspecified
        ).devices.filter(\.isConnected)
        guard let fresh = devices.first(where: { $0.uniqueID == device.uniqueID })
                ?? devices.first(where: { $0.localizedName == deviceName }) else { return }
        session.beginConfiguration()
        for input in session.inputs { session.removeInput(input) }
        do {
            let input = try AVCaptureDeviceInput(device: fresh)
            guard session.canAddInput(input) else {
                session.commitConfiguration()
                onDiagnostic?("capture_input_rebuild_failed", ["reason": "cannot_add_input"])
                return
            }
            session.addInput(input)
        } catch {
            session.commitConfiguration()
            onDiagnostic?("capture_input_rebuild_failed", ["reason": "\(error)"])
            return
        }
        session.commitConfiguration()
        device = fresh
        _ = selectBestFormat()
        audioConfigured = false
        if AVCaptureDevice.authorizationStatus(for: .audio) == .authorized {
            configureAudioLocked()
        }
        stateLock.lock()
        deviceWasDisconnected = false
        stateLock.unlock()
        onDiagnostic?("capture_input_rebuilt", ["device": fresh.localizedName])
    }

    /// Independent video health check (fourth review 3R.2),
    /// called from the app's two-second health tick. A capture
    /// session can wedge silently — isRunning stuck true,
    /// frames stopped, no runtime error and no disconnect —
    /// and then neither notification-driven recovery ever
    /// fires. This applies the reconnect path's test (not
    /// running, or no frames flowing) and restarts through
    /// the same budget and procedure. A session that never
    /// flowed at all is left to the start watchdog instead:
    /// this check exists for flow that stopped, not for a
    /// start that has not produced a frame yet.
    /// Verification hook (note 2151): forces one capture-session
    /// restart through the normal restart procedure, budget and
    /// backoff included. Triggered by SIGUSR1 to the app process.
    func debugForceRestart() {
        sessionQueue.async { [weak self] in
            guard let self, !self.stopped else { return }
            self.restartSessionLocked(reason: "debug_signal")
        }
    }

    func recoverIfFramesStalled() {
        guard !stopped else { return }
        sessionQueue.async { [weak self] in
            guard let self, !self.stopped, self.everFlowed() else { return }
            guard !self.session.isRunning || !self.framesFlowing() else { return }
            self.onDiagnostic?("capture_health_stalled",
                               ["running": self.session.isRunning])
            self.restartSessionLocked(reason: "health_check")
        }
    }

    /// Subtitle OCR health check, called from the same health
    /// tick as the frame check above. A Vision call that
    /// wedges inside recognize() never returns and never
    /// throws: the serial OCR queue blocks, the processing
    /// flag stays set, and subtitles stop for good while the
    /// picture and sound carry on (session A87FBAA1,
    /// 2026-11-28 (Sat)). When frames are flowing but no OCR
    /// dispatch has completed for eight seconds, the wedged
    /// queue and engine are abandoned and replaced. A source
    /// that never flowed is left alone, like the frame check.
    func recoverIfSubtitleOCRStalled() {
        guard !stopped, everFlowed(), framesFlowing() else { return }
        let stalled = Date().timeIntervalSince(lastSubtitleOCRCompletionAt)
        guard stalled > Self.subtitleStallSeconds else { return }
        ocrSwapLock.lock()
        let swaps = ocrRecoveriesWithoutCompletion
        let hasPool = subtitleWorker != nil
        let resets = poolResetsWithoutCompletion
        ocrSwapLock.unlock()
        // With the workers on, swapping the in-process queue/engine
        // cannot help — the pool is what is stuck (addendum 8: a
        // worker failure used to be stamped as a completion, so this
        // check never fired at all; session D968ECA0 lost subtitles
        // for a whole session). Replace the pool instead.
        if hasPool {
            guard resets < 3 else { return }
            onDiagnostic?("subtitle_ocr_stalled", ["stalled_seconds": stalled])
            resetSubtitleWorkerPool()
            return
        }
        // At most two swaps per stall streak: each one leaves a
        // wedged thread behind, and while a recording holds off
        // the relaunch the check would otherwise swap every few
        // seconds until the recording ends.
        guard swaps < 2 else { return }
        onDiagnostic?("subtitle_ocr_stalled", ["stalled_seconds": stalled])
        recoverSubtitleOCR()
    }
    private var deviceDisconnectObserver: NSObjectProtocol?
    private var deviceConnectObserver: NSObjectProtocol?

    init(matching name: String? = nil) throws {
        let devices = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.external], mediaType: .video, position: .unspecified
        ).devices.filter(\.isConnected)
        guard let selected = name == nil ? devices.first :
                devices.first(where: { $0.localizedName.localizedCaseInsensitiveContains(name!) }) else {
            throw CaptureError.deviceNotFound
        }
        device = selected
        deviceName = selected.localizedName
        contentView = CapturePreviewView(session: session)
        super.init()
        recorder.onDiagnostic = { [weak self] name, fields in
            self?.onDiagnostic?(name, fields)
            if name == "recording_error" {
                self?.onRecordingFailure?(self?.lastRecordingID,
                                          fields["reason"] as? String ?? "Writer failed.")
            }
        }
        ocr.onDiagnostic = { [weak self] name, fields in
            self?.onDiagnostic?(name, fields)
        }
    }

    func start() {
        stopped = false
        // Record which authorization branch this start takes. A GUI-launched
        // instance once stalled silently after input_selected: with no log
        // past this point, a pending permission request and a dead session
        // queue were indistinguishable. Never again.
        onDiagnostic?("capture_start",
                      ["video_auth": AVCaptureDevice.authorizationStatus(for: .video).rawValue,
                       "audio_auth": AVCaptureDevice.authorizationStatus(for: .audio).rawValue])
        // Stall watchdog: if the session is not running shortly after start
        // (for example a permission prompt nobody sees), surface an error
        // instead of sitting silent forever.
        startWatchdog?.cancel()
        let watchdog = DispatchWorkItem { [weak self] in
            guard let self, !self.stopped, !self.session.isRunning else { return }
            self.onDiagnostic?("capture_stall",
                               ["video_auth": AVCaptureDevice.authorizationStatus(for: .video).rawValue])
            self.deliverError(CaptureError.startStalled)
        }
        startWatchdog = watchdog
        DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: watchdog)
        // Audio is best-effort: video capture never waits on it.
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                guard let self else { return }
                if granted {
                    self.sessionQueue.async { self.configureAudioLocked() }
                } else {
                    self.onDiagnostic?("audio_error",
                                       ["reason": "Microphone access was denied."])
                }
            }
        case .denied, .restricted:
            onDiagnostic?("audio_error",
                          ["reason": "Microphone access is off for GTAOverlay."])
        default: break
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: configureAndStart()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                if granted { self?.configureAndStart() }
                else { self?.deliverError(CaptureError.cameraPermissionDenied) }
            }
        case .denied, .restricted: deliverError(CaptureError.cameraPermissionDenied)
        @unknown default: deliverError(CaptureError.cameraPermissionDenied)
        }
    }

    func stop() {
        stopped = true
        ocrSwapLock.lock()
        let worker = subtitleWorker
        subtitleWorker = nil
        ocrSwapLock.unlock()
        worker?.terminate()
        startWatchdog?.cancel()
        startWatchdog = nil
        // Observers registered for this input are removed explicitly
        // (review item 18): leaving them behind kept a dead session's
        // handlers alive for the next input.
        if let runtimeErrorObserver {
            NotificationCenter.default.removeObserver(runtimeErrorObserver)
            self.runtimeErrorObserver = nil
        }
        if let deviceDisconnectObserver {
            NotificationCenter.default.removeObserver(deviceDisconnectObserver)
            self.deviceDisconnectObserver = nil
        }
        if let deviceConnectObserver {
            NotificationCenter.default.removeObserver(deviceConnectObserver)
            self.deviceConnectObserver = nil
        }
        if recorder.hasUnfinishedRecording {
            stopRecorderInternally(reason: "Input stopped.")
        }
        sessionQueue.async { [weak self] in self?.session.stopRunning() }
    }

    /// Enqueues completion behind everything already queued
    /// on sessionQueue — including the stopRunning that stop()
    /// dispatched (fourth review 3R.2). The app's self-relaunch
    /// handover uses it to know the capture device is actually
    /// released before the successor process configures it:
    /// the fire-and-forget stop() alone cannot promise that.
    func whenStopped(_ completion: @escaping () -> Void) {
        sessionQueue.async { completion() }
    }

    /// Builds the subtitle OCR with its diagnostics wired (review
    /// item 35): every creation site goes through here so a
    /// recreated engine never loses the wiring.
    private func makeOCR(japanese: Bool) -> SubtitleOCR {
        let engine = SubtitleOCR(japanese: japanese)
        engine.onDiagnostic = { [weak self] name, fields in
            self?.onDiagnostic?(name, fields)
        }
        return engine
    }

    /// Engine swaps go through the swap lock, not the OCR
    /// queue: routed through the queue, a reset would wait
    /// behind the very wedge it exists to clear. Dispatches
    /// run on a captured engine reference, so swapping the
    /// current engine mid-flight is safe.
    func resetOCR() {
        ocrSwapLock.lock()
        ocr = makeOCR(japanese: ocrJapanese)
        ocrSwapLock.unlock()
    }

    func setJapaneseOCR(_ on: Bool) {
        ocrSwapLock.lock()
        if ocrJapanese != on {
            ocrJapanese = on
            ocr = makeOCR(japanese: on)
        }
        ocrSwapLock.unlock()
    }

    // MARK: - Recording

    var isRecording: Bool { recorder.isRecording }
    var hasUnfinishedRecording: Bool { recorder.hasUnfinishedRecording }
    /// True while a stopped recording is still being written to
    /// disk: the UI shows a saving state and refuses a new
    /// recording until it settles (third review NEW-05).
    var isRecordingFinishing: Bool {
        recorder.hasUnfinishedRecording && !recorder.isRecording
    }
    /// The identity of the most recently started recording,
    /// remembered here because the recorder's diagnostics fire
    /// on its own queue, where asking the recorder back would
    /// deadlock. The delegate routes results and failures by
    /// this ID (third review P0-02).
    private(set) var lastRecordingID: UUID?
    var activeRecordingID: UUID? { lastRecordingID }

    /// Audio counts as flowing only when samples arrived within the last 2 seconds.
    var audioFlowing: Bool {
        audioConfigured && CACurrentMediaTime() - lastAudioSampleAt < 2
    }

    /// Where recordings go: the folder picked in the control window,
    /// falling back to the app's default recordings folder.
    static var recordingDirectory: URL {
        if let path = UserDefaults.standard.string(forKey: "recordingDirectory"),
           !path.isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Application Support/GTAOverlay/recordings",
                                    isDirectory: true)
    }

    /// Recording requires live game audio; without it the file would be unusable.
    func startRecording() throws -> URL {
        guard audioFlowing else { throw CaptureError.audioUnavailable }
        let directory = Self.recordingDirectory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        let url = directory.appendingPathComponent("FreeCapture-\(formatter.string(from: Date())).mp4")
        // Record at whatever resolution the pinned format actually carries
        // (4K while the PS5 sends 4K), never at a hardcoded size.
        let dimensions = device.activeFormat.formatDescription.dimensions
        let minDuration = device.activeVideoMinFrameDuration
        let frameRate = minDuration.value > 0 ?
            Double(minDuration.timescale) / Double(minDuration.value) : 30
        try recorder.start(url: url, width: Int(dimensions.width),
                           height: Int(dimensions.height), frameRate: frameRate,
                           expectedWidth: Int(dimensions.width),
                           expectedHeight: Int(dimensions.height))
        lastRecordingID = recorder.recordingID
        resetBurnedFrames()
        recordingExpectedWidth = Int(dimensions.width)
        recordingExpectedHeight = Int(dimensions.height)
        dimensionMismatchReported = false
        return url
    }

    func stopRecording(completion: @escaping (CaptureRecorder.Outcome) -> Void) {
        // Strong capture on purpose: this source must live until
        // the result is delivered, or the outcome is lost when
        // the input is torn down mid-finish (third review
        // P0-02). The temporary cycle (source -> recorder ->
        // pending completion -> source) breaks when the
        // recorder delivers and clears its completions, and the
        // recorder itself is kept alive by its registry until
        // then.
        recorder.stop { outcome in
            self.reportBurnedFrames()
            DispatchQueue.main.async { completion(outcome) }
        }
    }

    private func resetBurnedFrames() {
        burnedFramesLock.lock()
        burnedSubtitleFrames = 0
        burnedTextFrames = 0
        burnedPanelFrames = 0
        burnedBookFrames = 0
        burnedFramesLock.unlock()
    }

    /// Note 0233: the total counts any burned frame; the breakdown
    /// tells a subtitle frame from a reading-panel or book frame.
    private var burnedPanelFrames = 0
    private var burnedBookFrames = 0
    private func noteBurnedFrame(subtitle: Bool, panel: Bool, book: Bool) {
        burnedFramesLock.lock()
        burnedSubtitleFrames += 1
        if panel { burnedPanelFrames += 1 }
        if book { burnedBookFrames += 1 }
        if subtitle { burnedTextFrames += 1 }
        burnedFramesLock.unlock()
    }
    private var burnedTextFrames = 0

    /// Logs how many frames carried a burned-in subtitle, so a
    /// saved file's subtitle track record is verifiable from the
    /// diagnostics instead of by eyeballing the video. The
    /// count is read and cleared atomically, and the recording
    /// it belongs to is named (fourth review R4-05): a bare
    /// count could otherwise be credited to the wrong file.
    private func reportBurnedFrames() {
        burnedFramesLock.lock()
        let frames = burnedSubtitleFrames
        let textFrames = burnedTextFrames, panelFrames = burnedPanelFrames, bookFrames = burnedBookFrames
        burnedSubtitleFrames = 0
        burnedTextFrames = 0; burnedPanelFrames = 0; burnedBookFrames = 0
        burnedFramesLock.unlock()
        guard frames > 0 else { return }
        var fields: [String: Any] = ["frames": frames, "subtitle_frames": textFrames,
                                     "panel_frames": panelFrames, "book_frames": bookFrames]
        if let lastRecordingID {
            fields["recording_id"] = lastRecordingID.uuidString
        }
        onDiagnostic?("recording_subtitles_burned", fields)
    }

    /// The single funnel for stops CaptureSource initiates itself
    /// (device disconnect, input teardown; review P0-02): the
    /// result is never discarded. A saved file is reported through
    /// onRecordingFinished, a failed finish through
    /// onRecordingFailure — the same two outcomes a user-initiated
    /// stop produces in the app delegate.
    private func stopRecorderInternally(reason: String) {
        // Strong capture, same reasoning as stopRecording: an
        // internal stop usually means this source is on its way
        // out, which is exactly when a weak capture would drop
        // the result (third review P0-02).
        recorder.stop { outcome in
            self.reportBurnedFrames()
            switch outcome {
            case .saved(let result):
                self.onRecordingFinished?(result)
            case .failed(let id, _):
                // The outcome carries the failed recording's own
                // ID (fourth review P0); the stop's reason stays
                // the headline, as before.
                self.onRecordingFailure?(id, reason)
            }
        }
    }

    /// Pins the device to the richest format it offers at or below
    /// 1920 px wide. The board answers any wider pin (3840 and 2560
    /// both verified on 2026-11-28) with its own "Not Supported" slate
    /// for the signal the PS5 currently sends, and it does not upscale,
    /// so 1920x1080 is what carries every pixel of the real picture;
    /// the OCR path downscales what it needs. Returns false when the
    /// device offers no formats, leaving the preset in charge.
    ///
    /// Dimensions of the format last pinned by selectBestFormat, so the
    /// post-start fixup can tell whether the session settled elsewhere.
    private var pinnedWidth = 0
    private var pinnedHeight = 0

    private func selectBestFormat() -> Bool {
        let candidate = device.formats.filter {
            $0.formatDescription.dimensions.width <= 1920
        }.max { a, b in
            let da = a.formatDescription.dimensions
            let db = b.formatDescription.dimensions
            let pa = Int(da.width) * Int(da.height)
            let pb = Int(db.width) * Int(db.height)
            if pa != pb { return pa < pb }
            let fa = a.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0
            let fb = b.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0
            return fa < fb
        }
        // The device only accepts the exact CMTime values from its own
        // frame-rate ranges (its "60 fps" is 1000000/60000240, not 1/60);
        // anything else raises an exception that Swift cannot catch.
        guard let candidate,
              let range = candidate.videoSupportedFrameRateRanges.max(by: {
                  $0.maxFrameRate < $1.maxFrameRate
              }) else { return false }
        do {
            try device.lockForConfiguration()
            device.activeFormat = candidate
            device.activeVideoMinFrameDuration = range.minFrameDuration
            device.activeVideoMaxFrameDuration = range.maxFrameDuration
            device.unlockForConfiguration()
            let dimensions = candidate.formatDescription.dimensions
            pinnedWidth = Int(dimensions.width)
            pinnedHeight = Int(dimensions.height)
            onDiagnostic?("capture_format",
                          ["width": Int(dimensions.width),
                           "height": Int(dimensions.height),
                           "fps": range.maxFrameRate])
            return true
        } catch {
            onDiagnostic?("capture_error",
                          ["reason": "Could not pin capture format: \(error.localizedDescription)"])
            return false
        }
    }

    private func configureAndStart() {
        sessionQueue.async { [weak self] in
            guard let self, !self.stopped else { return }
            self.onDiagnostic?("capture_configuring", [:])
            do {
                self.session.beginConfiguration()
                var configurationOpen = true
                defer {
                    if configurationOpen { self.session.commitConfiguration() }
                }
                // Add the input first, then set the 1080p preset and pin
                // the richest format at or below 1920 px wide. The signal
                // the PS5 currently sends is 1080p-class: the board
                // answers any wider pin (3840 and 2560 both verified on
                // 2026-11-28) with its own "Not Supported" slate instead
                // of the picture, and it does not upscale. macOS has no
                // .inputPriority preset (iOS only). The PS5 side is
                // untouched.
                let input = try AVCaptureDeviceInput(device: self.device)
                guard self.session.canAddInput(input) else { throw CaptureError.cannotAddInput }
                self.session.addInput(input)
                if self.session.canSetSessionPreset(.hd1920x1080) {
                    self.session.sessionPreset = .hd1920x1080
                }
                _ = self.selectBestFormat()
                self.output.alwaysDiscardsLateVideoFrames = true
                // Take the board's native biplanar YUV: at 4K a BGRA copy of
                // every frame costs ~1 GB/s of memory traffic and forces the
                // recorder's encoder to convert back, shifting colors.
                self.output.videoSettings = [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
                ]
                self.output.setSampleBufferDelegate(self, queue: self.frameQueue)
                guard self.session.canAddOutput(self.output) else { throw CaptureError.cannotAddOutput }
                self.session.addOutput(self.output)
                if AVCaptureDevice.authorizationStatus(for: .audio) == .authorized {
                    self.configureAudioLocked()
                }
                self.session.commitConfiguration()
                configurationOpen = false
                // startedAt is set BEFORE the first frame can arrive
                // (review item 24): setting it after startRunning let
                // early frames compute a bogus video timestamp.
                self.startedAt = CACurrentMediaTime()
                self.session.startRunning()
                guard self.session.isRunning else { throw CaptureError.cannotStart }
                // Log the format the session actually settled on: after
                // startRunning the preset gets its say, so the pinned
                // format alone is not proof of what flows.
                let settled = self.device.activeFormat.formatDescription.dimensions
                self.onDiagnostic?("capture_format_actual",
                                   ["width": Int(settled.width),
                                    "height": Int(settled.height),
                                    "preset": self.session.sessionPreset.rawValue])
                // On macOS the session can quietly settle a USB device
                // back to a lesser format across startRunning even with a
                // matching preset (actual read 1920x1080 above while the
                // pin said 3840x2160), and anything that reads
                // activeFormat early — the recorder above all — would
                // inherit the lesser size. Settle it here, synchronously
                // and before onReady: if the settled format is lesser
                // than the pin, restart the session around a fresh pin
                // and log what stuck.
                let needsRestart = Int(settled.width) != self.pinnedWidth
                    || Int(settled.height) != self.pinnedHeight
                if needsRestart {
                    self.session.stopRunning()
                    _ = self.selectBestFormat()
                    self.session.startRunning()
                    guard self.session.isRunning else { throw CaptureError.cannotStart }
                }
                let stuck = self.device.activeFormat.formatDescription.dimensions
                self.onDiagnostic?("capture_format_settled",
                                   ["width": Int(stuck.width),
                                    "height": Int(stuck.height),
                                    "restart": needsRestart])
                if Int(stuck.width) > 1920 {
                    // Wider than the pin means the signal path changed
                    // (review item 23): the board answers wider pins
                    // with its "Not Supported" slate for this signal,
                    // so this needs a human look, not silent trust.
                    self.onDiagnostic?("capture_format_unexpected",
                                       ["width": Int(stuck.width),
                                        "height": Int(stuck.height)])
                }
                self.observeRuntimeErrorsOnce()
                self.observeDeviceConnectionOnce()
                DispatchQueue.main.async { self.onReady?() }
            } catch {
                if self.session.isRunning { self.session.stopRunning() }
                self.deliverError(error)
            }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        if output === audioOutput {
            handleAudioSample(sampleBuffer)
            recorder.appendAudio(sampleBuffer)
            return
        }
        var videoSample = sampleBuffer
        // Dimension truth check (fourth review 4R.1): the
        // buffers actually delivered are compared against the
        // format's promise once per recording — the session
        // can silently settle on a different size, and until
        // now only the saved file would ever show it.
        if recorder.isRecording, !dimensionMismatchReported,
           let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) {
            let actualWidth = CVPixelBufferGetWidth(buffer)
            let actualHeight = CVPixelBufferGetHeight(buffer)
            if actualWidth != recordingExpectedWidth
                || actualHeight != recordingExpectedHeight {
                dimensionMismatchReported = true
                onDiagnostic?("capture_dimension_mismatch",
                              ["expected_width": recordingExpectedWidth,
                               "expected_height": recordingExpectedHeight,
                               "actual_width": actualWidth,
                               "actual_height": actualHeight])
            }
        }
        // Burn-in waits until the writer session exists: the
        // recordings that died seconds in (2026-11-28,
        // recordings 2 and 4) both began while a subtitle was
        // up, so their first frame was a composited one, while
        // every session anchored on an original capture frame
        // ran fine. The first frame goes in unburned; from the
        // second frame on, burning is unchanged.
        if recorder.isRecording, recorder.isSessionStarted {
            let text = subtitleTextProvider?() ?? ""
            let book = bookProvider?() ?? []
            let panel = book.isEmpty ? (readingPanelProvider?() ?? []) : []
            let plates = book.isEmpty ? (platesProvider?() ?? []) : []
            if !text.isEmpty || !panel.isEmpty || !book.isEmpty || !plates.isEmpty,
               let burned = burnSubtitle(text: text, panel: book.isEmpty ? panel : book,
                                         book: !book.isEmpty, plates: plates, into: sampleBuffer) {
                videoSample = burned
                noteBurnedFrame(subtitle: !text.isEmpty, panel: book.isEmpty && !panel.isEmpty,
                                book: !book.isEmpty)
            }
        }
        recorder.appendVideo(videoSample)
        videoWindowFrames += 1
        let capturedAt = CACurrentMediaTime()
        // The runtime-error restart budget (review item 18)
        // refills only on proven continuous flow — ten seconds,
        // no gap over two seconds, at least sixty frames
        // (second review P1-11, third review P1-11): a single
        // frame after a restart proves nothing, and elapsed
        // time between two isolated frames proved no more.
        if noteFrameForBudget(at: capturedAt) {
            onDiagnostic?("capture_restart_budget_refilled", [:])
        }
        if videoWindowStartedAt == 0 { videoWindowStartedAt = capturedAt }
        if capturedAt - videoWindowStartedAt >= 5 {
            onDiagnostic?("video_rate", ["frames": videoWindowFrames,
                                          "window_seconds": capturedAt - videoWindowStartedAt])
            videoWindowFrames = 0
            videoWindowStartedAt = capturedAt
        }
        guard !stopped, !processing, capturedAt - lastSampleAt >= 0.25 else { return }
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
            deliverError(CaptureError.frameUnavailable)
            return
        }
        // Idle thinning (supervisor note 2158): after a stretch with
        // no subtitle text the OCR interval widens (0.25 -> 0.5 s
        // after 8 s, 1.0 s after 20 s), but a cheap luma signature of
        // the subtitle band is checked on every frame, and any change
        // there runs OCR at once — the first line after a quiet spell
        // is read as soon as it appears, at full speed from then on.
        let band = Self.lumaSignature(pixelBuffer, top: 0.60, bottom: 0.98, cols: 48, rows: 16)
        let full = Self.lumaSignature(pixelBuffer, top: 0, bottom: 1, cols: 32, rows: 18)
        // startedAt takes stateLock itself: read it before locking
        // (NSLock is not reentrant; reading it inside deadlocked the
        // frame queue on the first build of this change).
        let inputStartedAt = startedAt
        stateLock.lock()
        latestFullSignatureStorage = full
        let quietFor = capturedAt - max(lastSubtitleTextAtStorage, inputStartedAt)
        stateLock.unlock()
        let interval: Double = quietFor < 8 ? 0.25 : (quietFor < 20 ? 0.5 : 1.0)
        if interval != loggedOCRInterval {
            loggedOCRInterval = interval
            onDiagnostic?("subtitle_ocr_interval", ["interval_s": interval,
                                                    "quiet_s": quietFor])
        }
        // Second cut (calibrated live, session C2C46433, 22:30-22:35):
        // wake on subtitle-like edges, not on any change. Frames where
        // OCR found text scored 13-78 (median 27); frames without text
        // scored median 3, p90 15. At >= 10 no text frame is missed and
        // 80 % of empty frames are skipped; a rise of 8 or more also
        // wakes it. The 1 s ceiling keeps a floor for anything scored
        // low. The band-change rule of the first cut woke on almost
        // every frame in moving scenes.
        let frameTextiness = Self.textiness(pixelBuffer)
        if interval > 0.25, capturedAt - lastSampleAt < interval {
            // Recalibrated on dialogue (5 sessions, 23:2x): speaker-line
            // frames scored 21-343 (none below 20), empty frames above
            // 20 only 10.3 % of the time (33 % at the old 10).
            guard frameTextiness >= 20 || frameTextiness - lastOCRTextiness >= 15 else { return }
            if capturedAt - lastWakeLoggedAt > 5 {
                lastWakeLoggedAt = capturedAt
                onDiagnostic?("subtitle_ocr_wake", ["quiet_s": quietFor])
            }
        }
        lastOCRBandSignature = band
        lastOCRTextiness = frameTextiness
        lastSampleAt = capturedAt
        processing = true
        let seconds = capturedAt - startedAt
        let dispatch = ocrDispatchSet()
        dispatch.queue.async { [weak self] in
            guard let self else { return }
            var gateBusy = false
            // A frame the workers could not read (switch in progress,
            // both failed) is NOT delivered as a blank: a blank would
            // let the subtitle clear, which reads as "translation
            // abandoned" (note 2157).
            var skipDelivery = false
            var workerFailed = false
            let rawResult = Result { () -> OCRResult in
                let ci = CIImage(cvPixelBuffer: pixelBuffer)
                guard let frame = self.context.createCGImage(ci, from: ci.extent) else {
                    throw CaptureError.frameUnavailable
                }
                self.frameLock.lock()
                self.latestFrameStorage = frame
                self.frameLock.unlock()
                // Subtitle OCR keeps working at 1080p scale even when the
                // capture runs at 4K, so recognition speed and behavior do
                // not change; the full-resolution frame stays available for
                // snapshots and the reading mode.
                var ocrFrame = frame
                if frame.width > 1920 {
                    let scale = 1920.0 / Double(frame.width)
                    let scaled = ci.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                    if let downscaled = self.context.createCGImage(scaled, from: scaled.extent) {
                        ocrFrame = downscaled
                    }
                }
                // Phase 5W-3: with the ocrWorker default on, the
                // subtitle OCR runs in a worker process. A worker
                // that misses its 2 s deadline is killed and
                // replaced by the client; this frame comes back
                // blank and counts as a completion (the app stayed
                // responsive), so the in-process stall detector
                // and the app self-relaunch are not needed for it.
                // Any other worker failure, or an exhausted
                // replacement budget, falls through to the
                // in-process engine below.
                if let worker = self.subtitleWorkerIfEnabled() {
                    let blank = OCRResult(text: "", confidence: 0, top: 0.16,
                                          videoSize: CGSize(width: ocrFrame.width,
                                                            height: ocrFrame.height),
                                          ocrMilliseconds: 0)
                    do {
                        let reply = try worker.recognize(ocrFrame)
                        if reply["status"] as? String == "ok" {
                            var value = OCRResult(
                                text: reply["text"] as? String ?? "",
                                confidence: Float(reply["confidence"] as? Double ?? 0),
                                top: CGFloat(reply["top"] as? Double ?? 0.16),
                                videoSize: CGSize(width: ocrFrame.width, height: ocrFrame.height),
                                ocrMilliseconds: reply["ocr_ms"] as? Double ?? 0)
                            value.frameAgeMilliseconds = (CACurrentMediaTime() - capturedAt) * 1_000
                            value.lineBoxes = reply["boxes"] as? [[Double]] ?? []
                            self.ocrSwapLock.lock(); self.workerUnavailableLogged = false; self.ocrSwapLock.unlock()
                            return value
                        }
                        // "busy" or a Vision error inside the worker.
                        skipDelivery = true
                        workerFailed = true
                        return blank
                    } catch {
                        // No idle worker, or both failed. No in-process
                        // fallback (note 2151); the pool relaunches and
                        // warms its workers in the background.
                        // Log the first failure, a changed reason, and
                        // a reminder every 30 s (addendum 8: first-only
                        // logging hid six minutes of failures behind a
                        // single line).
                        let reasonText = "\(error)"
                        self.ocrSwapLock.lock()
                        let now = CFAbsoluteTimeGetCurrent()
                        let shouldLog = !self.workerUnavailableLogged
                            || self.workerUnavailableLastText != reasonText
                            || now - self.workerUnavailableLastAt > 30
                        if shouldLog {
                            self.workerUnavailableLogged = true
                            self.workerUnavailableLastText = reasonText
                            self.workerUnavailableLastAt = now
                        }
                        self.ocrSwapLock.unlock()
                        if shouldLog {
                            self.onDiagnostic?("ocr_worker_unavailable",
                                               ["kind": worker.kind, "reason": reasonText])
                        }
                        skipDelivery = true
                        workerFailed = true
                        return blank
                    }
                }
                do {
                    var value = try dispatch.engine.recognize(ocrFrame)
                    value.frameAgeMilliseconds = (CACurrentMediaTime() - capturedAt) * 1_000
                    return value
                } catch VisionGateError.busy {
                    // The screen OCR holds the process-wide
                    // Vision gate (see VisionGate): not an
                    // engine failure, and not a completion —
                    // the stall detector judges the silence.
                    // Drop the frame as a blank, which the
                    // subtitle detector already tolerates.
                    gateBusy = true
                    return OCRResult(text: "", confidence: 0, top: 0.16,
                                     videoSize: CGSize(width: ocrFrame.width,
                                                       height: ocrFrame.height),
                                     ocrMilliseconds: 0)
                } catch {
                    // A failed engine is replaced for the retry;
                    // while this dispatch's generation is still
                    // current, the fresh engine is also installed
                    // for the next frame.
                    let fresh = self.makeOCR(japanese: self.ocrJapanese)
                    self.ocrSwapLock.lock()
                    if self.ocrGeneration == dispatch.generation {
                        self.ocr = fresh
                    }
                    self.ocrSwapLock.unlock()
                    var value = try fresh.recognize(ocrFrame)
                    value.frameAgeMilliseconds = (CACurrentMediaTime() - capturedAt) * 1_000
                    return value
                }
            }
            // A gate-busy frame is a skip, not a completion:
            // stamping it would make the stall detector
            // blind to a wedged screen perform. A worker failure
            // is not a completion either (addendum 8): stamping
            // those hid a dead subtitle pool behind a healthy
            // completion clock for a whole session (D968ECA0).
            if !gateBusy, !workerFailed { self.stampOCRCompletion() }
            let result = rawResult.map { value -> OCRResult in
                var value = value
                value.textiness = frameTextiness
                return value
            }
            if case .success(let value) = result, !value.text.isEmpty {
                self.stateLock.lock()
                self.lastSubtitleTextAtStorage = capturedAt
                self.stateLock.unlock()
            }
            self.frameQueue.async {
                // Only the current generation may clear the
                // flag: a zombie block returning after a
                // recovery must not unblock frames behind an
                // OCR that is still running.
                self.ocrSwapLock.lock()
                let current = self.ocrGeneration == dispatch.generation
                self.ocrSwapLock.unlock()
                if current { self.processing = false }
            }
            DispatchQueue.main.async {
                guard !self.stopped else { return }
                self.ocrSwapLock.lock()
                let current = self.ocrGeneration == dispatch.generation
                self.ocrSwapLock.unlock()
                guard current else { return }
                // A gate-busy frame was never OCR'd: delivering
                // its blank would tell the subtitle detector the
                // line vanished, and the same line's return on
                // the next real frame re-detects, re-translates
                // and re-displays it — on the static phone
                // screen that loop also starved the auto reader
                // out of every idle window (user report,
                // 2026-11-28 (Sat) 17:11). Skip the delivery;
                // the detector simply sees a longer gap between
                // real frames.
                guard !gateBusy, !skipDelivery else { return }
                switch result {
                case .success(let value): self.onResult?(value, seconds)
                case .failure(let error): self.onError?(error)
                }
            }
        }
    }

    /// Watches for capture-session runtime errors (device unplugged, media
    /// services reset) and restarts the session, so a transient failure
    /// does not silently end the session. Restarts are capped at 3 until
    /// frames flow again (review item 18): the old code commented "one
    /// restart" but looped forever against a dead device. Registered
    /// once per start; removed in stop().
    private func observeRuntimeErrorsOnce() {
        guard runtimeErrorObserver == nil else { return }
        runtimeErrorObserver = NotificationCenter.default.addObserver(
            forName: .AVCaptureSessionRuntimeError, object: session, queue: nil
        ) { [weak self] note in
            guard let self, !self.stopped else { return }
            let nsError = note.userInfo?[AVCaptureSessionErrorKey] as? NSError
            let message = nsError?.localizedDescription ?? "unknown"
            // Domain and code, not just the localized sentence: on
            // 2026-12-07 a generic "could not be completed" hid which
            // layer had failed for a whole evening (addendum 27).
            var fields: [String: Any] = ["reason": message]
            if let nsError {
                fields["domain"] = nsError.domain
                fields["code"] = nsError.code
            }
            self.onDiagnostic?("capture_runtime_error", fields)
            self.sessionQueue.async { [weak self] in
                guard let self, !self.stopped else { return }
                // The error notification is authoritative: restart
                // even when the session still claims isRunning —
                // that combination used to fall through this
                // guard and never recover (third review P1-11).
                self.restartSessionLocked(reason: nil)
            }
        }
    }

    /// Watches the capture device itself disconnect and reconnect
    /// (review item 18): a yanked USB cable used to leave the session
    /// "running" against nothing, with the recording starving silently.
    /// A disconnect stops any recording and reports it; a reconnect
    /// restarts the session.
    private func observeDeviceConnectionOnce() {
        guard deviceDisconnectObserver == nil else { return }
        deviceDisconnectObserver = NotificationCenter.default.addObserver(
            forName: .AVCaptureDeviceWasDisconnected, object: nil, queue: nil
        ) { [weak self] note in
            guard let self, !self.stopped,
                  (note.object as? AVCaptureDevice)?.uniqueID == self.device.uniqueID
            else { return }
            self.onDiagnostic?("capture_device_disconnected", [:])
            self.stateLock.lock()
            self.deviceWasDisconnected = true
            self.stateLock.unlock()
            if self.recorder.hasUnfinishedRecording {
                self.stopRecorderInternally(reason: "Capture device disconnected.")
            }
        }
        deviceConnectObserver = NotificationCenter.default.addObserver(
            forName: .AVCaptureDeviceWasConnected, object: nil, queue: nil
        ) { [weak self] note in
            guard let self, !self.stopped,
                  (note.object as? AVCaptureDevice)?.uniqueID == self.device.uniqueID
            else { return }
            self.onDiagnostic?("capture_device_connected", [:])
            self.sessionQueue.async { [weak self] in
                guard let self, !self.stopped else { return }
                // A reconnect while frames are flowing healthily
                // needs nothing. A reconnect with the session
                // wedged at isRunning but no frames — the case
                // the old guard skipped entirely (third review
                // P1-11) — restarts like any other recovery.
                guard !self.session.isRunning || !self.framesFlowing()
                else { return }
                // Reconnect restarts draw on the same budget as
                // runtime-error restarts (second review P1-11):
                // a flapping device could otherwise restart the
                // session forever. A healthy reconnect refills
                // the budget on proven continuous flow.
                self.restartSessionLocked(reason: "device_reconnected")
            }
        }
    }

    /// Runs on sessionQueue. Audio failure is logged, never fatal to video.
    private func configureAudioLocked() {
        guard !audioConfigured, !stopped else { return }
        let devices = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.external, .microphone, .externalUnknown],
            mediaType: .audio, position: .unspecified
        ).devices.filter(\.isConnected)
        // The audio device must be the capture board itself, matched by
        // name (review item 11): the old fallback to devices.first
        // could silently record the Mac's built-in microphone — room
        // audio instead of game audio, with a feedback risk from the
        // monitor output. No match means no audio, and recording
        // (which requires audio) refuses to start.
        guard let audioDevice = devices.first(where: { $0.localizedName == deviceName }) else {
            onDiagnostic?("audio_error",
                          ["reason": "No audio device matches the capture device."])
            return
        }
        do {
            let audioInput = try AVCaptureDeviceInput(device: audioDevice)
            session.beginConfiguration()
            defer { session.commitConfiguration() }
            guard session.canAddInput(audioInput) else {
                onDiagnostic?("audio_error",
                              ["reason": "The audio capture device could not be opened."])
                return
            }
            session.addInput(audioInput)
            audioPreview.volume = 1.0
            if session.canAddOutput(audioPreview) { session.addOutput(audioPreview) }
            audioOutput.setSampleBufferDelegate(self, queue: audioQueue)
            // audioConfigured means the RECORDING path works (review
            // item 22): it used to be set even when the data output
            // could not be added, so "audio ready" lied and recordings
            // started against a monitor-only configuration.
            guard session.canAddOutput(audioOutput) else {
                onDiagnostic?("audio_error",
                              ["reason": "The audio data output could not be added."])
                return
            }
            session.addOutput(audioOutput)
            audioConfigured = true
            onDiagnostic?("audio_ready", ["device": audioDevice.localizedName])
        } catch {
            onDiagnostic?("audio_error", ["reason": error.localizedDescription])
        }
    }

    private func handleAudioSample(_ sampleBuffer: CMSampleBuffer) {
        lastAudioSampleAt = CACurrentMediaTime()
        if audioSampleRate == 0,
           let format = CMSampleBufferGetFormatDescription(sampleBuffer),
           let description = CMAudioFormatDescriptionGetStreamBasicDescription(format) {
            audioSampleRate = description.pointee.mSampleRate
        }
        audioWindowSamples += CMSampleBufferGetNumSamples(sampleBuffer)
        audioWindowBuffers += 1
        let now = CACurrentMediaTime()
        if audioWindowStartedAt == 0 { audioWindowStartedAt = now }
        let window = now - audioWindowStartedAt
        if window >= 5 {
            onDiagnostic?("audio_level", ["samples": audioWindowSamples,
                                          "buffers": audioWindowBuffers,
                                          "window_seconds": window,
                                          "sample_rate": audioSampleRate])
            audioWindowSamples = 0
            audioWindowBuffers = 0
            audioWindowStartedAt = now
        }
    }

    // MARK: - Subtitle burn-in

    /// Returns a copy of the frame with the subtitle text drawn
    /// into its lower band, or nil when compositing fails — the
    /// caller then records the original frame, because a burn-in
    /// failure must never cost a frame. Runs on the frame queue;
    /// the rendered plate is cached per text, so the per-frame
    /// cost is one CI composite and one render.
    private func burnSubtitle(text: String,
                              panel: [(translation: String, source: String)] = [],
                              book: Bool = false,
                              plates: [PhonePlates.Plate] = [],
                              into sample: CMSampleBuffer) -> CMSampleBuffer? {
        guard let source = CMSampleBufferGetImageBuffer(sample) else { return nil }
        let width = CVPixelBufferGetWidth(source)
        let height = CVPixelBufferGetHeight(source)
        guard width > 0, height > 0 else { return nil }
        var composed = CIImage(cvPixelBuffer: source)
        if !panel.isEmpty {
            // The size setting is part of the key (note 1035 B7).
            let key = "\(DisplaySettings.readingScale)\u{4}" + (book ? "book\u{3}" : "") + panel.map { $0.translation + "\u{1}" + $0.source }.joined(separator: "\u{2}")
            let panelImage: CIImage
            if let cache = burnInPanelCache, cache.key == key,
               cache.width == width, cache.height == height {
                panelImage = cache.image
            } else {
                guard let rendered = Self.renderReadingPanel(panel, frameWidth: width,
                                                             frameHeight: height, book: book) else { return nil }
                panelImage = rendered
                burnInPanelCache = (key, rendered, width, height)
            }
            composed = panelImage.composited(over: composed)
        }
        if !plates.isEmpty {
            let key = "\(DisplaySettings.readingScale)\u{4}" + plates.map { "\($0.rect)\u{1}\($0.text)" }.joined(separator: "\u{2}")
            let image: CIImage
            if let cache = burnInPlatesCache, cache.key == key, cache.width == width, cache.height == height {
                image = cache.image
            } else {
                guard let rendered = Self.renderCanvas(width: width, height: height, draw: {
                    PhonePlates.draw(plates, in: CGRect(x: 0, y: 0, width: width, height: height))
                }) else { return nil }
                image = rendered
                burnInPlatesCache = (key, rendered, width, height)
            }
            composed = image.composited(over: composed)
        }
        if !text.isEmpty {
            let plate: CIImage
            let top = subtitleTopProvider?() ?? 0.16
            let plateKey = "\(DisplaySettings.subtitleScale)\u{4}\(Int(top * 200))\u{4}" + text
            if let cache = burnInPlateCache, cache.text == plateKey,
               cache.width == width, cache.height == height {
                plate = cache.image
            } else {
                guard let rendered = Self.renderSubtitlePlate(text: text,
                                                              frameWidth: width,
                                                              frameHeight: height,
                                                              subtitleTop: top)
                else { return nil }
                plate = rendered
                burnInPlateCache = (plateKey, rendered, width, height)
            }
            composed = plate.composited(over: composed)
        }
        var target: CVPixelBuffer?
        let attributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()
        ]
        guard CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA,
                                  attributes as CFDictionary, &target) == kCVReturnSuccess,
              let target else { return nil }
        burnInContext.render(composed, to: target)
        var format: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(
                allocator: nil, imageBuffer: target, formatDescriptionOut: &format) == noErr,
              let format else { return nil }
        var timing = CMSampleTimingInfo(
            duration: CMSampleBufferGetDuration(sample),
            presentationTimeStamp: CMSampleBufferGetPresentationTimeStamp(sample),
            decodeTimeStamp: CMSampleBufferGetDecodeTimeStamp(sample))
        var burned: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(
                allocator: nil, imageBuffer: target, formatDescription: format,
                sampleTiming: &timing, sampleBufferOut: &burned) == noErr
        else { return nil }
        return burned
    }

    /// Draws the subtitle plate — the text centered on a
    /// translucent black rounded plate — into a full-frame
    /// transparent image, using the same lockFocus pattern as the
    /// snapshot feature (bottom-left origin, upright text).
    /// A transparent drawing surface of exactly frameWidth x frameHeight
    /// pixels. NSImage.lockFocus draws at the screen's backing scale: on
    /// a Retina Mac the "1920 x 1080" canvas came out 3840 x 2160 and the
    /// composited panel fell outside the frame (render test, 2026-11-29).
    static func renderCanvas(width: Int, height: Int, draw: () -> Void) -> CIImage? {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                         isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = NSSize(width: width, height: height)
        guard let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        draw()
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        return CIImage(bitmapImageRep: rep)
    }

    /// The reading displays as burned into a recording (notes 0140 /
    /// 0733): drawn by the same layout code as the windows on screen.
    /// - book: the two-column box over nearly the whole frame; a last
    ///   entry with empty translation and source means "still
    ///   translating" (header notes on). The type shrinks to fit; at
    ///   the floor size what does not fit is cut at the box edge.
    /// - otherwise: the right-hand list, one truncated line per entry
    ///   (the entries are the panel's display lines). It shrinks to fit;
    ///   past the floor size the list ends with 「…ほか N 件」.
    static func renderReadingPanel(_ blocks: [(translation: String, source: String)],
                                   frameWidth: Int, frameHeight: Int, book: Bool = false) -> CIImage? {
        let width = CGFloat(frameWidth), height = CGFloat(frameHeight)
        let frame = NSRect(x: 0, y: 0, width: width, height: height)
        let unpacked = ReadingLayout.unpackMirror(blocks)
        if book {
            let pending = unpacked.pending
            let paragraphs = unpacked.entries.map(\.translation).filter { !$0.isEmpty }
            let box = ReadingLayout.bookBox(in: frame)
            let layout = ReadingLayout.bookLayout(paragraphs: paragraphs, pending: pending,
                                                  box: box.size, growRight: false)
            layout.pageLabel = unpacked.page
            return renderCanvas(width: frameWidth, height: frameHeight) {
                ReadingLayout.background.setFill()
                NSBezierPath(roundedRect: box, xRadius: 12, yRadius: 12).fill()
                ReadingLayout.drawFlipped(canvasHeight: height) {
                    // Flipped: the box's top-left is (minX, height - maxY).
                    layout.draw(at: NSPoint(x: box.minX, y: height - box.maxY), boxSize: box.size)
                }
            }
        }
        var lines = unpacked.entries.map(\.translation).filter { !$0.isEmpty }
        // Above the burned subtitle plate (bottom 5.5-15 % of the frame).
        let area = NSRect(x: 0, y: height * 0.17, width: width, height: height * 0.83)
        var font = ReadingLayout.panelFontSize(for: frame)
        let floor = max(11, height * 0.018) * DisplaySettings.readingScale
        func box(for count: Int, _ font: CGFloat) -> NSRect {
            ReadingLayout.panelBox(in: NSRect(x: 0, y: area.minY, width: width, height: height - area.minY),
                                   lineCount: count, fontSize: font)
        }
        func needed(_ count: Int, _ font: CGFloat) -> CGFloat {
            font * 2.6 + font * 1.75 * CGFloat(max(1, count)) + font
        }
        let limit = (height - area.minY) * 0.8
        while needed(lines.count, font) > limit, font - 1 >= floor { font -= 1 }
        if needed(lines.count, font) > limit {
            var fit = lines.count
            while fit > 1, needed(fit + 1, font) > limit { fit -= 1 }
            let rest = lines.count - fit
            lines = Array(lines.prefix(fit)) + ["…ほか \(rest) 件"]
        }
        let panel = box(for: lines.count, font)
        let text = ReadingLayout.panelText(lines: lines, fontSize: font, pageLabel: unpacked.page)
        return renderCanvas(width: frameWidth, height: frameHeight) {
            ReadingLayout.background.setFill()
            NSBezierPath(roundedRect: panel, xRadius: 8, yRadius: 8).fill()
            text.draw(with: panel.insetBy(dx: 12, dy: 10),
                      options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine])
        }
    }

    private static func plateHeightFor(text: String, frameWidth: Int, frameHeight: Int) -> CGFloat {
        let fontSize = CGFloat(frameHeight) * 0.037 * DisplaySettings.subtitleScale
        let bounds = (text as NSString).boundingRect(
            with: CGSize(width: CGFloat(frameWidth) * 0.86, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: NSFont.systemFont(ofSize: fontSize, weight: .semibold)])
        return ceil(bounds.height) + 26
    }

    static func renderSubtitlePlate(text: String, frameWidth: Int,
                                            frameHeight: Int, subtitleTop: CGFloat = 0.16) -> CIImage? {
        let fontSize = CGFloat(frameHeight) * 0.037 * DisplaySettings.subtitleScale
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineSpacing = fontSize * 0.18
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
            .foregroundColor: NSColor.white,
            .paragraphStyle: paragraph
        ]
        let maxTextWidth = CGFloat(frameWidth) * 0.86
        let textBounds = (text as NSString).boundingRect(
            with: CGSize(width: maxTextWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attributes)
        let padX: CGFloat = 26, padY: CGFloat = 13
        let plateWidth = ceil(textBounds.width) + padX * 2
        let plateHeight = ceil(textBounds.height) + padY * 2
        // Right above the English subtitle, never on it (addendum 7); the
        // fixed 5.5 % from the bottom laid the plate over the English in
        // every recording.
        let marginBottom = min(OverlayWindow.plateBottom(subtitleTop: subtitleTop, height: CGFloat(frameHeight)),
                               CGFloat(frameHeight) - plateHeightFor(text: text, frameWidth: frameWidth, frameHeight: frameHeight) - 8)
        let plateX = (CGFloat(frameWidth) - plateWidth) / 2
        return renderCanvas(width: frameWidth, height: frameHeight) {
        let plateRect = NSRect(x: plateX, y: marginBottom,
                               width: plateWidth, height: plateHeight)
        NSColor(calibratedWhite: 0, alpha: 0.55).setFill()
        NSBezierPath(roundedRect: plateRect, xRadius: 14, yRadius: 14).fill()
        (text as NSString).draw(
            with: NSRect(x: plateX + padX, y: marginBottom + padY,
                         width: plateWidth - padX * 2, height: plateHeight - padY * 2),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attributes)
        }
    }

    private func deliverError(_ error: Error) {
        DispatchQueue.main.async { [weak self] in self?.onError?(error) }
    }
}

private final class CapturePreviewView: NSView {
    private let previewLayer: AVCaptureVideoPreviewLayer

    init(session: AVCaptureSession) {
        previewLayer = AVCaptureVideoPreviewLayer(session: session)
        super.init(frame: .zero)
        wantsLayer = true
        layer = previewLayer
        previewLayer.videoGravity = .resizeAspect
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        previewLayer.frame = bounds
    }
}
