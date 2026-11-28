import Foundation

/// Treats a complete visible subtitle block as one translation unit.
/// OCR often changes a few characters between frames, so a new block must
/// be confirmed before it is sent for translation: either two closely
/// matching sightings, or three rough sightings of what is evidently the
/// same caption (heavy OCR noise can keep every pair below the strict
/// threshold while the caption sits on screen for seconds).
struct SubtitleChangeDetector {
    private(set) var current = ""
    private var currentKey = ""
    private var candidate = ""
    private var strongSightings = 0
    private var totalSightings = 0
    private var candidateSeenAt: TimeInterval = 0
    private var bestCandidate = ""
    private var bestConfidence: Float = -1
    private var lastSeenAt: TimeInterval = 0

    mutating func observe(_ rawText: String, at time: TimeInterval,
                          confidence: Float = 1) -> String? {
        let text = Self.normalize(rawText)
        if text.isEmpty {
            resetCandidate()
            if time - lastSeenAt > 2.5 {
                current = ""
                currentKey = ""
            }
            return nil
        }

        let previousSeenAt = lastSeenAt
        lastSeenAt = time
        if Self.matchesCurrent(text, current) {
            resetCandidate()
            return nil
        }
        if totalSightings > 0 && time - candidateSeenAt <= 1.0 &&
            Self.roughlySame(text, candidate) {
            totalSightings += 1
            if Self.fuzzyMatch(text, candidate) { strongSightings += 1 }
            if confidence >= bestConfidence {
                bestConfidence = confidence
                bestCandidate = text
            }
            candidate = text
        } else {
            candidate = text
            strongSightings = 1
            totalSightings = 1
            bestCandidate = text
            bestConfidence = confidence
        }
        candidateSeenAt = time
        if totalSightings == 1 && time - previousSeenAt > 0.5 &&
            confidence >= 0.45 && Self.isShortSpeakerLine(text) {
            return emitCandidate(latest: true)
        }
        if strongSightings >= 2 { return emitCandidate(latest: true) }
        if totalSightings >= 3 { return emitCandidate(latest: false) }
        return nil
    }

    private mutating func resetCandidate() {
        candidate = ""
        strongSightings = 0
        totalSightings = 0
        bestCandidate = ""
        bestConfidence = -1
    }

    private mutating func emitCandidate(latest: Bool) -> String {
        current = latest ? candidate : bestCandidate
        currentKey = Self.comparisonKey(current)
        resetCandidate()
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
        // Japanese characters are kept as well: collection mode feeds
        // Japanese subtitles through this same detector, and a key that
        // dropped them would be empty, so no sighting could ever match
        // and no block would ever be confirmed.
        String(text.lowercased().unicodeScalars.filter {
            CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789").contains($0)
                || (0x3040...0x30FF).contains($0.value)
                || (0x4E00...0x9FFF).contains($0.value)
        })
    }

    private static func similarity(_ a: String, _ b: String) -> Double {
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        if a == b { return 1 }
        return 1 - Double(editDistance(Array(a), Array(b))) / Double(max(a.count, b.count))
    }

    private static func sameCaption(_ a: String, _ b: String) -> Bool {
        similarity(a, b) >= (min(a.count, b.count) < 12 ? 0.85 : 0.78)
    }

    private static func wordSet(_ text: String) -> Set<String> {
        Set(text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
    }

    private static func longestLine(_ text: String) -> String {
        text.components(separatedBy: "\n").max(by: { $0.count < $1.count }) ?? text
    }

    /// Strict-ish sameness: whole-block similarity, a shared longest line,
    /// or substantial word overlap.
    private static func fuzzyMatch(_ a: String, _ b: String) -> Bool {
        if sameCaption(comparisonKey(a), comparisonKey(b)) { return true }
        if sameCaption(comparisonKey(longestLine(a)), comparisonKey(longestLine(b))) { return true }
        let wa = wordSet(a), wb = wordSet(b)
        guard min(wa.count, wb.count) >= 4 else { return false }
        return Double(wa.intersection(wb).count) / Double(wa.union(wb).count) >= 0.55
    }

    /// Loose sameness for accumulating evidence across noisy frames: the
    /// longest lines are recognizably the same sentence, or a third of the
    /// words agree.
    private static func roughlySame(_ a: String, _ b: String) -> Bool {
        if fuzzyMatch(a, b) { return true }
        if similarity(comparisonKey(longestLine(a)), comparisonKey(longestLine(b))) >= 0.60 { return true }
        let wa = wordSet(a), wb = wordSet(b)
        guard min(wa.count, wb.count) >= 4 else { return false }
        return Double(wa.intersection(wb).count) / Double(wa.union(wb).count) >= 0.35
    }

    private static func matchesCurrent(_ incoming: String, _ existing: String) -> Bool {
        guard !existing.isEmpty else { return false }
        let incomingLines = incoming.components(separatedBy: "\n")
        let existingLines = existing.components(separatedBy: "\n")
        // Conservative change rule (review item 41): in a block of
        // two or more lines, a line that fuzzy-matches NONE of the
        // current block's lines is new content, even when the rest
        // of the block matches — the whole-block comparison could
        // absorb a fully changed line and the new caption was
        // never emitted.
        if incomingLines.count >= 2 {
            for line in incomingLines {
                if !existingLines.contains(where: { fuzzyMatch(line, $0) }) {
                    return false
                }
            }
        }
        if incomingLines.count > existingLines.count { return false }
        if incomingLines.count < existingLines.count {
            return fuzzyMatch(incomingLines.joined(separator: "\n"),
                              existingLines.prefix(incomingLines.count).joined(separator: "\n"))
        }
        return fuzzyMatch(incoming, existing)
    }

    private static func isShortSpeakerLine(_ text: String) -> Bool {
        guard !text.contains("\n"), text.count <= 30 else { return false }
        return text.range(of: "^[A-Za-z][A-Za-z0-9 '-]{1,25}: +[A-Za-z][A-Za-z0-9 ',.!?-]{1,20}$",
                          options: .regularExpression) != nil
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
