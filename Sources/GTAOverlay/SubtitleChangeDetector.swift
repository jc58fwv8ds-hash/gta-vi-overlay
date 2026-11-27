import Foundation

/// Treats a complete visible subtitle block as one translation unit.
/// OCR often changes a few characters between frames, so a new block must
/// appear twice with similar content before it is sent for translation.
struct SubtitleChangeDetector {
    private(set) var current = ""
    private var currentKey = ""
    private var candidate = ""
    private var candidateCount = 0
    private var candidateSeenAt: TimeInterval = 0
    private var lastSeenAt: TimeInterval = 0

    mutating func observe(_ rawText: String, at time: TimeInterval) -> String? {
        let text = Self.normalize(rawText)
        if text.isEmpty {
            candidate = ""
            candidateCount = 0
            if time - lastSeenAt > 2.5 {
                current = ""
                currentKey = ""
            }
            return nil
        }

        lastSeenAt = time
        let key = Self.comparisonKey(text)
        if Self.sameCaption(key, currentKey) {
            candidate = ""
            candidateCount = 0
            return nil
        }
        if time - candidateSeenAt <= 0.75 && Self.sameCaption(key, Self.comparisonKey(candidate)) {
            candidateCount += 1
            // The later frame is normally sharper after a subtitle fades in.
            candidate = text
        } else {
            candidate = text
            candidateCount = 1
        }
        candidateSeenAt = time
        guard candidateCount >= 2 else { return nil }
        current = candidate
        currentKey = Self.comparisonKey(candidate)
        candidate = ""
        candidateCount = 0
        return current
    }

    static func normalize(_ rawText: String) -> String {
        rawText
            .components(separatedBy: .newlines)
            .map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    private static func comparisonKey(_ text: String) -> String {
        String(text.lowercased().unicodeScalars.filter {
            CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789").contains($0)
        })
    }

    private static func sameCaption(_ a: String, _ b: String) -> Bool {
        guard !a.isEmpty, !b.isEmpty else { return false }
        if a == b { return true }
        let similarity = 1 - Double(editDistance(Array(a), Array(b))) / Double(max(a.count, b.count))
        return similarity >= (min(a.count, b.count) < 12 ? 0.85 : 0.78)
    }

    private static func editDistance(_ a: [Character], _ b: [Character]) -> Int {
        var row = Array(0...b.count)
        for (i, left) in a.enumerated() {
            var next = [i + 1] + Array(repeating: 0, count: b.count)
            for (j, right) in b.enumerated() {
                next[j + 1] = min(row[j + 1] + 1, next[j] + 1,
                                  row[j] + (left == right ? 0 : 1))
            }
            row = next
        }
        return row[b.count]
    }
}
