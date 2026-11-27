import AppKit
import AVFoundation
import AVKit

final class VideoSource {
    let player: AVPlayer
    let view: AVPlayerView
    private let imageGenerator: AVAssetImageGenerator
    private let ocr = SubtitleOCR()
    private var timer: Timer?
    private let queue = DispatchQueue(label: "GTAOverlay.vision", qos: .userInitiated)
    private var processing = false
    private var stopped = false
    private var endObserver: NSObjectProtocol?
    var onResult: ((OCRResult, TimeInterval) -> Void)?
    var onError: ((Error) -> Void)?
    var onReady: (() -> Void)?
    var onEnd: (() -> Void)?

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
                return try self.ocr.recognize(image)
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
                return try self.ocr.recognize(image)
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.processing = false
                switch result {
                case .success(let value): self.onResult?(value, seconds)
                case .failure(let error): self.onError?(error)
                }
            }
        }
    }
}

private enum VideoSourceError: Error { case unavailable }
