import Foundation
import Vision
import CoreGraphics
import CoreImage

struct OCRResult {
    let text: String
    let confidence: Float
    /// Top edge of the detected English subtitle block, normalized from the video bottom.
    let top: CGFloat
    let videoSize: CGSize
}

/// Reuses Vision's request and sequence handler to avoid long-session stalls.
final class SubtitleOCR {
    private let context = CIContext()
    private let handler = VNSequenceRequestHandler()
    private let request: VNRecognizeTextRequest
    private let region = CGRect(x: 0.03, y: 0.02, width: 0.94, height: 0.38)

    init() {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["en-US"]
        request.usesLanguageCorrection = true
        // Give Vision context above and below the subtitle; filter lines afterwards.
        request.regionOfInterest = region
        self.request = request
    }

    func recognize(_ image: CGImage) throws -> OCRResult {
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
        try handler.perform([request], on: input)

        let lines = (request.results ?? []).compactMap { observation -> (String, Float, CGFloat)? in
            guard let candidate = observation.topCandidates(1).first,
                  candidate.confidence >= 0.25 else { return nil }
            let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
            let letters = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }
            let latin = letters.filter { CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ").contains($0) }
            guard latin.count >= 2, Float(latin.count) / Float(max(1, letters.count)) >= 0.6 else { return nil }
            // Vision bounding boxes are normalized within the recognition ROI.
            let centerY = region.minY + observation.boundingBox.midY * region.height
            let topY = region.minY + observation.boundingBox.maxY * region.height
            guard centerY >= 0.055, centerY <= 0.205,
                  observation.boundingBox.midX >= 0.20,
                  observation.boundingBox.midX <= 0.80 else { return nil }
            return (text, candidate.confidence, topY)
        }.sorted { $0.2 > $1.2 }
        let average = lines.isEmpty ? 0 : lines.map(\.1).reduce(0, +) / Float(lines.count)
        return OCRResult(text: lines.map(\.0).joined(separator: "\n"),
                         confidence: average, top: lines.map(\.2).max() ?? 0.16,
                         videoSize: CGSize(width: image.width, height: image.height))
    }
}
