import AppKit
import AVFoundation
import AVKit
import QuartzCore

final class VideoSource {
    let player: AVPlayer
    let view: AVPlayerView
    private let output: AVPlayerItemVideoOutput
    private var timer: Timer?
    private let queue = DispatchQueue(label: "GTAOverlay.vision", qos: .userInitiated)
    private var processing = false
    var onResult: ((OCRResult, TimeInterval) -> Void)?
    var onError: ((Error) -> Void)?

    init(url: URL) {
        let item = AVPlayerItem(url: url)
        output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)
        ])
        item.add(output)
        player = AVPlayer(playerItem: item)
        view = AVPlayerView()
        view.player = player
        view.videoGravity = .resizeAspect
        view.controlsStyle = .floating
    }

    func start() {
        player.play()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            self?.sample()
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        player.pause()
    }

    private func sample() {
        guard !processing else { return }
        let time = player.currentTime()
        guard time.isNumeric, let buffer = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil) else { return }
        processing = true
        let seconds = time.seconds
        queue.async { [weak self] in
            let result = Result { try SubtitleOCR.recognize(buffer) }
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
