import AppKit
import AVFoundation
import AVKit

final class VideoSource: InputSource {
    let player: AVPlayer
    let view: AVPlayerView
    var contentView: NSView { view }
    private let imageGenerator: AVAssetImageGenerator
    private var ocrJapanese = false
    private var ocr = SubtitleOCR()
    private var timer: Timer?
    private let queue = DispatchQueue(label: "GTAOverlay.vision", qos: .userInitiated)
    private var processing = false
    private var stopped = false
    private var endObserver: NSObjectProtocol?
    var onResult: ((OCRResult, TimeInterval) -> Void)?
    var onError: ((Error) -> Void)?
    var onReady: (() -> Void)?
    var onEnd: (() -> Void)?
    /// Written on the OCR queue, read from the main thread (snapshots,
    /// reading mode): the same lock-backed store CaptureSource uses
    /// (review item 15). Unprotected, this was a plain data race.
    private var latestFrameStorage: CGImage?
    private let frameLock = NSLock()
    var latestFrame: CGImage? {
        frameLock.lock()
        defer { frameLock.unlock() }
        return latestFrameStorage
    }

    private func storeLatestFrame(_ image: CGImage) {
        frameLock.lock()
        latestFrameStorage = image
        frameLock.unlock()
    }

    init(url: URL) {
        let asset = AVURLAsset(url: url)
        let item = AVPlayerItem(asset: asset)
        imageGenerator = AVAssetImageGenerator(asset: asset)
        imageGenerator.appliesPreferredTrackTransform = true
        imageGenerator.requestedTimeToleranceBefore = .zero
        imageGenerator.requestedTimeToleranceAfter = .zero
        player = AVPlayer(playerItem: item)
        view = AVPlayerView()
        view.player = player
        view.videoGravity = .resizeAspect
        view.controlsStyle = .floating
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
        ) { [weak self] _ in
            self?.stop()
            self?.onEnd?()
        }
    }

    deinit {
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
    }

    func start() {
        stopped = false
        // Vision can spend many seconds loading its model on the first request.
        // Warm it before starting playback so the first subtitle is not missed.
        queue.async { [weak self] in
            let result = Result { () -> OCRResult in
                guard let self else { throw VideoSourceError.unavailable }
                let image = try self.imageGenerator.copyCGImage(at: .zero, actualTime: nil)
                self.storeLatestFrame(image)
                return try self.recognizeWithRecovery(image)
            }
            DispatchQueue.main.async {
                guard let self, !self.stopped else { return }
                switch result {
                case .success(let value): self.onResult?(value, 0)
                case .failure(let error): self.onError?(error)
                }
                self.onReady?()
                self.player.play()
                self.timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
                    self?.sample()
                }
            }
        }
    }

    func stop() {
        stopped = true
        timer?.invalidate()
        timer = nil
        player.pause()
    }

    func resetOCR() {
        queue.async { [weak self] in
            guard let self else { return }
            self.ocr = SubtitleOCR(japanese: self.ocrJapanese)
        }
    }

    func setJapaneseOCR(_ on: Bool) {
        queue.async { [weak self] in
            guard let self, self.ocrJapanese != on else { return }
            self.ocrJapanese = on
            self.ocr = SubtitleOCR(japanese: on)
        }
    }

    private func sample() {
        guard !processing, player.rate > 0 else { return }
        let time = player.currentTime()
        guard time.isNumeric, time.seconds >= 0 else { return }
        processing = true
        let seconds = time.seconds
        queue.async { [weak self] in
            let result = Result {
                guard let self else { throw VideoSourceError.unavailable }
                let image = try self.imageGenerator.copyCGImage(at: time, actualTime: nil)
                self.storeLatestFrame(image)
                return try self.recognizeWithRecovery(image)
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.processing = false
                // A result that lands after stop belongs to a session
                // that no longer exists; the warm-up path already
                // dropped these, this path did not (review item 15).
                guard !self.stopped else { return }
                switch result {
                case .success(let value): self.onResult?(value, seconds)
                case .failure(let error): self.onError?(error)
                }
            }
        }
    }

    private func recognizeWithRecovery(_ image: CGImage) throws -> OCRResult {
        do { return try ocr.recognize(image) }
        catch {
            // A long Vision sequence can exhaust its internal image reader.
            // Recreating the request lets the next frame continue.
            ocr = SubtitleOCR(japanese: ocrJapanese)
            return try ocr.recognize(image)
        }
    }
}

private enum VideoSourceError: Error { case unavailable }
