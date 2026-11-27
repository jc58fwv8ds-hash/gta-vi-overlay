import Foundation

/// Treats a complete visible subtitle block as one translation unit.
/// OCR often flickers for one frame, so a new block must appear twice.
struct SubtitleChangeDetector {
    private(set) var current = ""
    private var candidate = ""
    private var candidateCount = 0
    private var lastSeenAt: TimeInterval = 0

    mutating func observe(_ rawText: String, at time: TimeInterval) -> String? {
        let text = Self.normalize(rawText)
        if text.isEmpty {
            candidate = ""
            candidateCount = 0
            if time - lastSeenAt > 2.5 { current = "" }
            return nil
        }

        lastSeenAt = time
        if text == current {
            candidate = ""
            candidateCount = 0
            return nil
        }
        if text == candidate {
            candidateCount += 1
        } else {
            candidate = text
            candidateCount = 1
        }
        guard candidateCount >= 2 else { return nil }
        current = text
        candidate = ""
        candidateCount = 0
        return text
    }

    static func normalize(_ rawText: String) -> String {
        rawText
            .components(separatedBy: .newlines)
            .map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }
}
