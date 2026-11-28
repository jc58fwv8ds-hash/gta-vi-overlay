import XCTest
@testable import GTAOverlay

/// Replays a diagnostic session's ocr_frame records through the real
/// change detector, with and without the pre-detection noise strip.
/// Runs only when GTA_REPLAY_LOG points at a session-*.jsonl file.
final class DetectionReplayTests: XCTestCase {
    func testReplayDuplicateDetections() throws {
        guard let path = ProcessInfo.processInfo.environment["GTA_REPLAY_LOG"] else {
            throw XCTSkip("GTA_REPLAY_LOG not set")
        }
        let content = try String(contentsOfFile: path, encoding: .utf8)
        var frames: [(text: String, seconds: Double, confidence: Float)] = []
        for line in content.split(separator: "\n") {
            guard let data = line.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  object["phase"] as? String == "ocr_frame",
                  let text = object["text"] as? String,
                  let seconds = object["video_seconds"] as? Double else { continue }
            let confidence = (object["confidence"] as? Double).map(Float.init) ?? 1
            frames.append((text, seconds, confidence))
        }
        func run(strip: Bool) -> (emitted: Int, repeats: Int, texts: Set<String>) {
            var detector = SubtitleChangeDetector()
            var emitted = 0, repeats = 0
            var lastKept = ""
            var texts = Set<String>()
            for frame in frames {
                let input = strip
                    ? AppDelegate.stripSubtitleNoise(frame.text).kept.joined(separator: "\n")
                    : frame.text
                guard let changed = detector.observe(input, at: frame.seconds,
                                                     confidence: frame.confidence) else { continue }
                let kept = AppDelegate.stripSubtitleNoise(changed).kept.joined(separator: "\n")
                guard !kept.isEmpty else { continue }
                emitted += 1
                texts.insert(kept)
                if kept == lastKept { repeats += 1 }
                lastKept = kept
            }
            return (emitted, repeats, texts)
        }
        let before = run(strip: false)
        let after = run(strip: true)
        let afterLines = after.texts.flatMap { $0.components(separatedBy: "\n") }
        for lost in before.texts.subtracting(after.texts).sorted()
        where !AppDelegate.matchesSubtitleLines(lost, afterLines) {
            print("REPLAY_LOST \(lost.replacingOccurrences(of: "\n", with: " / "))")
        }
        print("REPLAY frames=\(frames.count) before emitted=\(before.emitted) identical_repeats=\(before.repeats) | after emitted=\(after.emitted) identical_repeats=\(after.repeats)")
    }
}
