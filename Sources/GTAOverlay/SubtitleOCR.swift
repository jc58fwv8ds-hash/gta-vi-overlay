import Foundation
import Vision
import CoreGraphics
import CoreImage

/// Thrown when a recognition call could not enter the
/// Vision gate in time. Not a recognition failure: the
/// caller drops the frame or the scan and moves on.
enum VisionGateError: Error { case busy }

/// One Vision text-recognition perform at a time,
/// process-wide. The subtitle OCR and the full-screen OCR
/// used to run performs concurrently — each at its own
/// pace, several in flight whenever a menu was up — and
/// the pile-up is what jams: the wedged process sampled on
/// 2026-11-28 (Sat) 16:32 had every recognize call parked
/// behind Vision's capacity queue while the one task that
/// held a slot (an instruction scan) sat in Text-
/// Recognition waiting on a semaphore that never fired.
/// Serializing entry does not unstick a task that wedges
/// inside perform — the stall detectors and the self-
/// relaunch remain the cure for that — but it stops the
/// pile-up that makes the wedge likely, and it keeps one
/// side's wedge from being amplified by the other side's
/// retries.
final class VisionGate {
    static let shared = VisionGate()
    private let semaphore = DispatchSemaphore(value: 1)
    private init() {}
    func acquire(seconds: Double) -> Bool {
        semaphore.wait(timeout: .now() + seconds) == .success
    }
    func release() { semaphore.signal() }
}

struct OCRResult {
    let text: String
    let confidence: Float
    /// Top edge of the detected English subtitle block, normalized from the video bottom.
    let top: CGFloat
    let videoSize: CGSize
    let ocrMilliseconds: Double
    var frameAgeMilliseconds: Double = 0
    /// Per line, in `text` order: [midX, midY, width, height], frame-
    /// normalized (Vision coordinates, y up). Recorded to build the
    /// rule that separates subtitle lines from menu text interleaved
    /// with them (C7: a weapon-menu warning landed between the two
    /// lines of Andrew's subtitle, 2026-11-28 (Sat) 20:44:53).
    var lineBoxes: [[Double]] = []
    /// CaptureSource.textiness of the frame (note 2158 calibration),
    /// -1 when not measured.
    var textiness: Int = -1
}

/// Reuses Vision's request and sequence handler to avoid long-session stalls.
/// When the sequence handler wedges (its image reader starts failing on
/// every frame), recognition falls back to a stateless one-shot handler and
/// stays there until this instance is recreated.
final class SubtitleOCR {
    private let context = CIContext()
    private var handler = VNSequenceRequestHandler()
    private var sequenceHealthy = true
    private let request: VNRecognizeTextRequest
    private let narrowRequest: VNRecognizeTextRequest
    private let region = CGRect(x: 0.03, y: 0.02, width: 0.94, height: 0.38)
    private let narrowRegion = CGRect(x: 0.03, y: 0.04, width: 0.94, height: 0.16)
    /// Collection mode reads the Japanese edition's subtitles instead of
    /// translating the North American one, so recognition and the line
    /// filter switch to Japanese.
    private let japanese: Bool
    /// Diagnostics sink for the narrow-band fallback (review item 35),
    /// wired by the owning source.
    var onDiagnostic: ((String, [String: Any]) -> Void)?
    private var lastNarrowFailureReport: Date = .distantPast

    init(japanese: Bool = false) {
        self.japanese = japanese
        // Spanish lines (accented characters, inverted punctuation) appear
        // alongside English in this game's dialogue; recognizing both keeps
        // them from being mangled into English-looking noise.
        let languages = japanese ? ["ja-JP"] : ["en-US", "es-ES"]
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = languages
        request.usesLanguageCorrection = true
        // Give Vision context above and below the subtitle; filter lines afterwards.
        request.regionOfInterest = region
        self.request = request
        // A tight band over the subtitle line itself. Short lines the broad
        // pass misses entirely sometimes read cleanly here; used only as a
        // fallback when the broad pass finds nothing.
        let narrow = VNRecognizeTextRequest()
        narrow.recognitionLevel = .accurate
        narrow.recognitionLanguages = languages
        narrow.usesLanguageCorrection = true
        narrow.regionOfInterest = narrowRegion
        self.narrowRequest = narrow
    }

    func recognize(_ image: CGImage) throws -> OCRResult {
        let startedAt = CFAbsoluteTimeGetCurrent()
        // Plain 2x scaling improved the supplied compressed recording. Contrast
        // and binarization damaged recognition in measured probes.
        let input: CGImage
        if image.width < 960 {
            let source = CIImage(cgImage: image)
            let scaled = source.transformed(by: CGAffineTransform(scaleX: 2, y: 2))
            input = context.createCGImage(scaled, from: scaled.extent) ?? image
        } else {
            input = image
        }
        // One perform at a time across the whole process
        // (see VisionGate). A short wait: frames keep coming
        // at 4/s, and a frame that cannot get in quickly is
        // worth less than the wedge it might join.
        guard VisionGate.shared.acquire(seconds: 0.5) else {
            throw VisionGateError.busy
        }
        defer { VisionGate.shared.release() }
        do {
            if sequenceHealthy {
                try handler.perform([request], on: input)
            } else {
                try VNImageRequestHandler(cgImage: input).perform([request])
            }
        } catch {
            guard sequenceHealthy else { throw error }
            sequenceHealthy = false
            handler = VNSequenceRequestHandler()
            try VNImageRequestHandler(cgImage: input).perform([request])
        }

        var lines = Self.extractLines(from: request, region: region, japanese: japanese)
        if lines.isEmpty {
            // The broad pass saw nothing at all: try the tight subtitle
            // band before giving up on this frame. A failure here used
            // to be swallowed by try? (review item 35): if the narrow
            // pass breaks, subtitles silently degrade to whatever the
            // broad pass alone can see. Report it, throttled to once
            // a minute.
            do {
                try VNImageRequestHandler(cgImage: input).perform([narrowRequest])
                lines = Self.extractLines(from: narrowRequest, region: narrowRegion,
                                          japanese: japanese)
            } catch {
                if Date().timeIntervalSince(lastNarrowFailureReport) > 60 {
                    lastNarrowFailureReport = Date()
                    onDiagnostic?("ocr_narrow_failed",
                                  ["reason": error.localizedDescription])
                }
            }
        }
        let average = lines.isEmpty ? 0 : lines.map(\.1).reduce(0, +) / Float(lines.count)
        var result = OCRResult(text: lines.map(\.0).joined(separator: "\n"),
                         confidence: average, top: lines.map(\.2).max() ?? 0.16,
                         videoSize: CGSize(width: image.width, height: image.height),
                         ocrMilliseconds: (CFAbsoluteTimeGetCurrent() - startedAt) * 1_000)
        result.lineBoxes = lines.map {
            [Double($0.3.midX), Double($0.3.midY), Double($0.3.width), Double($0.3.height)]
        }
        return result
    }

    private static func extractLines(from request: VNRecognizeTextRequest,
                                     region: CGRect,
                                     japanese: Bool) -> [(String, Float, CGFloat, CGRect)] {
        (request.results ?? []).compactMap { observation -> (String, Float, CGFloat, CGRect)? in
            guard let candidate = observation.topCandidates(1).first,
                  candidate.confidence >= 0.25 else { return nil }
            let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
            let letters = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }
            if japanese {
                let kanaKanji = letters.filter {
                    (0x3040...0x30FF).contains($0.value) || (0x4E00...0x9FFF).contains($0.value)
                }
                guard kanaKanji.count >= 2,
                      Float(kanaKanji.count) / Float(max(1, letters.count)) >= 0.5 else { return nil }
            } else {
                let latin = letters.filter { CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ").contains($0) }
                guard latin.count >= 2, Float(latin.count) / Float(max(1, letters.count)) >= 0.6 else { return nil }
            }
            // Vision bounding boxes are normalized within the recognition ROI.
            let centerY = region.minY + observation.boundingBox.midY * region.height
            let topY = region.minY + observation.boundingBox.maxY * region.height
            guard centerY >= 0.055, centerY <= 0.205,
                  observation.boundingBox.midX >= 0.20,
                  observation.boundingBox.midX <= 0.80 else { return nil }
            let box = observation.boundingBox
            let frameBox = CGRect(x: region.minX + box.minX * region.width,
                                  y: region.minY + box.minY * region.height,
                                  width: box.width * region.width,
                                  height: box.height * region.height)
            // C7 (2026-11-28, from logged line geometry): subtitle lines
            // are centred — 254 speaker lines strayed at most 0.008 from
            // the frame's centre — while every line more than 0.03 off
            // was screen text (MODS, RANGE, the map label "Key Lento",
            // signs, name plates, the weapon-menu warning).
            guard abs(frameBox.midX - 0.5) <= 0.025 else { return nil }
            return (text, candidate.confidence, topY, frameBox)
        }.sorted { $0.2 > $1.2 }
    }
}
