import Foundation
import Vision
import CoreVideo

struct OCRResult {
    let text: String
    let confidence: Float
}

enum SubtitleOCR {
    static func recognize(_ pixelBuffer: CVPixelBuffer) throws -> OCRResult {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["en-US"]
        request.usesLanguageCorrection = true
        // Vision coordinates start at the lower left. Only the subtitle band is read.
        request.regionOfInterest = CGRect(x: 0.04, y: 0.06, width: 0.92, height: 0.29)
        try VNImageRequestHandler(cvPixelBuffer: pixelBuffer).perform([request])

        let lines = (request.results ?? [])
            .sorted { $0.boundingBox.midY > $1.boundingBox.midY }
            .compactMap { observation -> (String, Float)? in
                guard let candidate = observation.topCandidates(1).first,
                      candidate.confidence >= 0.25 else { return nil }
                let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { return nil }
                return (text, candidate.confidence)
            }
        let average = lines.isEmpty ? 0 : lines.map(\.1).reduce(0, +) / Float(lines.count)
        return OCRResult(text: lines.map(\.0).joined(separator: "\n"), confidence: average)
    }
}
