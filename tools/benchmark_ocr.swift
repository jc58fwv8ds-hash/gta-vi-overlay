// Extract frames outside the checkout first:
// ffmpeg -i INPUT.mp4 -vf fps=4 -q:v 2 /outside/repo/frames/%05d.jpg
// Run with: swift tools/benchmark_ocr.swift /outside/repo/frames /outside/repo/results.jsonl
// Results contain game-derived text and must remain outside the repository.
import Foundation
import Vision
import CoreImage
import ImageIO

guard CommandLine.arguments.count == 3 else {
    fputs("usage: swift tools/benchmark_ocr.swift FRAME_DIRECTORY /outside/repo/results.jsonl\n", stderr)
    exit(2)
}
let input = URL(fileURLWithPath: CommandLine.arguments[1])
let output = URL(fileURLWithPath: CommandLine.arguments[2])
let checkout = FileManager.default.currentDirectoryPath + "/"
guard !input.path.hasPrefix(checkout), !output.path.hasPrefix(checkout) else {
    fputs("Frame input and OCR output must both be outside the repository.\n", stderr)
    exit(2)
}
let paths = try FileManager.default.contentsOfDirectory(at: input, includingPropertiesForKeys: nil)
    .filter { $0.pathExtension.lowercased() == "jpg" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
guard !paths.isEmpty else { fputs("No JPEG frames found.\n", stderr); exit(2) }
FileManager.default.createFile(atPath: output.path, contents: nil)
let handle = try FileHandle(forWritingTo: output)
defer { try? handle.close() }
let context = CIContext(options: [.useSoftwareRenderer: false])
let sequence = VNSequenceRequestHandler()

func makeRequest(_ roi: CGRect) -> VNRecognizeTextRequest {
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.recognitionLanguages = ["en-US"]
    request.usesLanguageCorrection = true
    request.regionOfInterest = roi
    return request
}
let originalROI = CGRect(x: 0.04, y: 0.06, width: 0.92, height: 0.29)
let broadROI = CGRect(x: 0.03, y: 0.02, width: 0.94, height: 0.38)
let originalRequest = makeRequest(originalROI)
let broadRequest = makeRequest(broadROI)
let up2Request = makeRequest(broadROI)

func recognize(_ image: CGImage, request: VNRecognizeTextRequest) throws -> [[String: Any]] {
    try sequence.perform([request], on: image)
    return (request.results ?? []).sorted { $0.boundingBox.midY > $1.boundingBox.midY }.compactMap { item in
        guard let candidate = item.topCandidates(1).first else { return nil }
        return ["text": candidate.string, "confidence": candidate.confidence,
                "x": item.boundingBox.midX, "y": item.boundingBox.midY] as [String: Any]
    }
}

for (index, path) in paths.enumerated() {
    do {
        guard let source = CGImageSourceCreateWithURL(path as CFURL, nil),
              let frame = CGImageSourceCreateImageAtIndex(source, 0, nil) else { continue }
        let baseline = try recognize(frame, request: originalRequest)
        let broad = try recognize(frame, request: broadRequest)
        let ci = CIImage(cgImage: frame).transformed(by: CGAffineTransform(scaleX: 2, y: 2))
        let scaled = context.createCGImage(ci, from: ci.extent)!
        let up2 = try recognize(scaled, request: up2Request)
        let record: [String: Any] = ["t": Double(index) / 4,
                                     "modes": ["baseline": baseline, "broad": broad, "up2": up2]]
        let data = try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys])
        handle.write(data)
        handle.write(Data([0x0A]))
    } catch {
        fputs("frame \(index): \(error)\n", stderr)
    }
    if index % 80 == 0 { fputs(String(format: "processed %.1f / %.1f seconds\n", Double(index) / 4, Double(paths.count) / 4), stderr) }
}
