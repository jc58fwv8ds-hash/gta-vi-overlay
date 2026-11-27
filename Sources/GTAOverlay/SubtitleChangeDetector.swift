import Foundation

/// Treats a complete visible subtitle block as one translation unit.
/// OCR often flickers for one frame, so a new block must appear twice.
struct SubtitleChangeDetector {
    private(set) var current = ""
    private var currentKey = ""
    private var candidate = ""
    private var candidateKey = ""
    private var candidateCount = 0
    private var lastSeenAt: TimeInterval = 0

    mutating func observe(_ rawText: String, at time: TimeInterval) -> String? {
        let text = Self.normalize(rawText)
        if text.isEmpty {
            candidate = ""
            candidateKey = ""
            candidateCount = 0
            if time - lastSeenAt > 2.5 {
                current = ""
                currentKey = ""
            }
            return nil
        }

        lastSeenAt = time
        let key = Self.comparisonKey(text)
        if key == currentKey {
            candidate = ""
            candidateKey = ""
            candidateCount = 0
            return nil
        }
        if key == candidateKey {
            candidateCount += 1
        } else {
            candidate = text
            candidateKey = key
            candidateCount = 1
        }
        guard candidateCount >= 2 else { return nil }
        current = text
        currentKey = key
        candidate = ""
        candidateKey = ""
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

    private static func comparisonKey(_ text: String) -> String {
        text.components(separatedBy: .newlines)
            .map { $0.replacingOccurrences(of: "[.,!?… ]+$", with: "", options: .regularExpression) }
            .joined(separator: "\n")
            .lowercased()
    }
}
