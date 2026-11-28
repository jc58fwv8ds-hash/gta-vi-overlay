import Foundation
import Vision
import CoreGraphics
import CoreImage

/// Full-frame OCR for reading mode: menus, shop screens, the in-game
/// phone, signs — everything outside the subtitle band. Returns text
/// blocks in reading order (top to bottom); each block is a run of
/// nearby lines that belong together visually.
final class ScreenOCR {
    struct Block {
        let text: String
        /// Normalized full-frame bounds (Vision coordinates, y up).
        let bounds: CGRect
    }

    private let context = CIContext()

    func recognizeBlocks(_ image: CGImage) throws -> [Block] {
        // Full-screen accurate OCR on a 1080p frame takes seconds
        // when the screen is dense with text, and several of these
        // in flight at once starved the whole Vision pipeline —
        // the subtitle OCR died and the capture froze live on
        // 2026-11-28 (Sat). Block bounds are normalized, so cap
        // the width at 1280 first: same blocks, far less time.
        let input: CGImage
        if image.width > 1280 {
            let scale = 1280.0 / Double(image.width)
            let scaled = CIImage(cgImage: image)
                .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            input = context.createCGImage(scaled, from: scaled.extent) ?? image
        } else {
            input = image
        }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["en-US", "es-ES"]
        request.usesLanguageCorrection = true
        // One perform at a time across the whole process
        // (see VisionGate). A longer wait than the subtitle
        // side's: a scan that cannot get in within five
        // seconds is racing a wedged subtitle perform, and
        // failing the scan beats joining the pile-up.
        guard VisionGate.shared.acquire(seconds: 5) else {
            throw VisionGateError.busy
        }
        defer { VisionGate.shared.release() }
        try VNImageRequestHandler(cgImage: input).perform([request])

        struct Line { var text: String; var box: CGRect }
        var raw: [Line] = []
        for observation in request.results ?? [] {
            guard let candidate = observation.topCandidates(1).first,
                  candidate.confidence >= 0.3 else { continue }
            let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard Self.isReadable(text) else { continue }
            raw.append(Line(text: text, box: observation.boundingBox))
        }
        // Reading order: top line first (Vision y grows upward), then left.
        raw.sort { a, b in
            if abs(a.box.midY - b.box.midY) > 0.012 { return a.box.midY > b.box.midY }
            return a.box.minX < b.box.minX
        }
        // Merge fragments that share a line band (a label split into two
        // observations) into one line — but only when the merged
        // line could still be one line (fourth review 4R.1): two
        // columns' entries at the same height with a narrow gap
        // used to fuse into a single wide line that then bridged
        // the columns. A union far wider than the typical line
        // is two lines, not a fragment pair.
        let rawWidths = raw.map(\.box.width).sorted()
        let rawMedianWidth = rawWidths.isEmpty ? 0 : rawWidths[rawWidths.count / 2]
        var lines: [Line] = []
        for line in raw {
            if var last = lines.last,
               abs(last.box.midY - line.box.midY) <= 0.012,
               line.box.minX - last.box.maxX < 0.05,
               rawMedianWidth <= 0
                || last.box.union(line.box).width <= 1.6 * rawMedianWidth {
                last.text += " " + line.text
                last.box = last.box.union(line.box)
                lines[lines.count - 1] = last
            } else {
                lines.append(line)
            }
        }
        // Identify columns FIRST, then group lines into blocks
        // inside each column (third review P2-08). Grouping used
        // to run over the globally sorted lines, testing each
        // line against the accumulated bounds of the block so
        // far (review item 42's same-column check): two-column
        // menus interleaved row by row, the ever-widening bounds
        // made the test order-dependent, and one menu could come
        // out as six fragments. A line now joins the first
        // column whose x-range overlaps at least half of the
        // narrower of the two ranges; columns are read left to
        // right, lines top to bottom inside each.
        // Headlines stand alone (fourth review 4R.1): a line far
        // wider than the typical line — a shop name, a screen
        // title — spans columns by design. Letting one join a
        // column stretched that column's range and pulled
        // unrelated lines in after it. Headlines become
        // single-line blocks and take no part in column
        // membership or expansion.
        let widths = lines.map(\.box.width).sorted()
        let medianWidth = widths.isEmpty ? 0 : widths[widths.count / 2]
        var headlines: [Line] = []
        var bodyLines: [Line] = []
        for line in lines {
            if medianWidth > 0, line.box.width > 1.6 * medianWidth {
                headlines.append(line)
            } else {
                bodyLines.append(line)
            }
        }
        struct Column { var minX: CGFloat; var maxX: CGFloat; var lines: [Line] }
        var columns: [Column] = []
        for line in bodyLines {
            if let index = columns.firstIndex(where: { column in
                let overlap = min(column.maxX, line.box.maxX)
                    - max(column.minX, line.box.minX)
                guard overlap >= 0.5 * min(column.maxX - column.minX,
                                           line.box.width) else { return false }
                // Membership also needs left-edge agreement
                // (fourth review 4R.1): overlap alone let a
                // slightly shifted line join the wrong column
                // and then widen it for the next one. The
                // column's left edge is the median of its
                // lines' left edges.
                let leftEdges = column.lines.map(\.box.minX).sorted()
                let medianLeft = leftEdges[leftEdges.count / 2]
                return abs(line.box.minX - medianLeft) <= 0.03
            }) {
                columns[index].lines.append(line)
                columns[index].minX = min(columns[index].minX, line.box.minX)
                columns[index].maxX = max(columns[index].maxX, line.box.maxX)
            } else {
                columns.append(Column(minX: line.box.minX,
                                      maxX: line.box.maxX, lines: [line]))
            }
        }
        columns.sort { $0.minX < $1.minX }
        var blocks: [Block] = []
        for column in columns {
            let sorted = column.lines.sorted { $0.box.midY > $1.box.midY }
            var current: [Line] = []
            var currentBounds: CGRect = .null
            func flush() {
                guard !current.isEmpty else { return }
                let text = current.map(\.text).joined(separator: "\n")
                blocks.append(Block(text: text, bounds: currentBounds))
                current = []
                currentBounds = .null
            }
            // A menu's rows are separate items, not a
            // paragraph: their boxes sit close together (the
            // gap is small in absolute terms) but far apart
            // relative to the line height, so the absolute
            // threshold alone fused ACCESS, SECURITY and
            // TRACKER into one chip on the vehicle menu
            // (user report, 2026-11-28 (Sat) 16:46). Split
            // when the gap is also a large fraction of the
            // line height; paragraphs keep merging because
            // their lines sit tight relative to their height.
            let heights = sorted.map(\.box.height).sorted()
            let medianHeight = heights.isEmpty ? 0
                : heights[heights.count / 2]
            let columnWidths = sorted.map(\.box.width).sorted()
            let medianWidth = columnWidths.isEmpty ? 0
                : columnWidths[columnWidths.count / 2]
            // Wrap exception (user report, 2026-11-28 (Sat)
            // 17:21): the relative split also cut phone message
            // bubbles into single lines, and each line was then
            // translated and chipped on its own — sentences
            // shattered across the screen ("Whatever you say,"
            // on the right, "Donnie." alone on the left) and
            // the fragments translated without context. A
            // wrapped line betrays itself: the upper line runs
            // out without ending punctuation and reaches a good
            // share of the column's typical width, or the next
            // line starts lowercase. ALL-CAPS labels (ACCESS /
            // SECURITY) and short single-word labels are never
            // a wrap, so the menu split keeps working. The
            // absolute gap split stays authoritative: a big gap
            // is a new bubble whatever the text looks like.
            func isWrapContinuation(_ upper: Line, _ lower: Line) -> Bool {
                func isCapsLabel(_ text: String) -> Bool {
                    let letters = text.filter { $0.isLetter }
                    return letters.count >= 2
                        && letters.allSatisfy { $0.isUppercase }
                }
                if isCapsLabel(upper.text) || isCapsLabel(lower.text) {
                    return false
                }
                let trimmed = upper.text.trimmingCharacters(in: .whitespaces)
                if let last = trimmed.last, ".!?…:".contains(last) {
                    return false
                }
                if !upper.text.contains(" "),
                   medianWidth > 0, upper.box.width < 0.5 * medianWidth {
                    return false
                }
                if let first = lower.text.first, first.isLowercase {
                    return true
                }
                return medianWidth > 0
                    && upper.box.width >= 0.62 * medianWidth
            }
            for line in sorted {
                if let previous = current.last {
                    let verticalGap = previous.box.minY - line.box.maxY
                    if verticalGap > 0.028 { flush() }
                    else if verticalGap > 0.45 * medianHeight,
                            !isWrapContinuation(previous, line) { flush() }
                }
                current.append(line)
                currentBounds = currentBounds.isNull ? line.box
                    : currentBounds.union(line.box)
            }
            flush()
        }
        // Headlines join the block list at their vertical
        // position (fourth review 4R.1): above the first block
        // that sits lower, else at the end.
        for headline in headlines {
            let block = Block(text: headline.text, bounds: headline.box)
            if let index = blocks.firstIndex(where: {
                $0.bounds.midY < headline.box.midY
            }) {
                blocks.insert(block, at: index)
            } else {
                blocks.append(block)
            }
        }
        // Drop duplicates only when the same text sits at
        // (nearly) the same place, and cap the panel size
        // (third review P2-09): the old text-only set deleted
        // a second identical label at a different position —
        // two BUY buttons, two identical prices — and its
        // chip never showed. Same text elsewhere is a
        // different item and stays. "Same place" is now
        // geometric (fourth review 4R.1): an intersection-
        // over-union of at least 0.3, or centers closer than
        // half the smaller rectangle's height — the old
        // independent 0.05 x/y tolerances called rectangles
        // duplicates that barely touched and missed tall
        // ones that mostly overlapped.
        var unique: [Block] = []
        for block in blocks {
            let duplicate = unique.contains { other in
                guard other.text.lowercased() == block.text.lowercased()
                else { return false }
                let intersection = other.bounds.intersection(block.bounds)
                let interArea = intersection.isNull ? 0
                    : intersection.width * intersection.height
                let unionArea = other.bounds.width * other.bounds.height
                    + block.bounds.width * block.bounds.height - interArea
                if unionArea > 0, interArea / unionArea >= 0.3 { return true }
                let dx = other.bounds.midX - block.bounds.midX
                let dy = other.bounds.midY - block.bounds.midY
                let centerDistance = (dx * dx + dy * dy).squareRoot()
                return centerDistance
                    < 0.5 * min(other.bounds.height, block.bounds.height)
            }
            if !duplicate { unique.append(block) }
        }
        return Array(unique.prefix(40))
    }

    /// Sentence reassembly (user photo, 2026-11-28 (Sat) 18:42):
    /// a tutorial prompt box reached translation as separate
    /// fragments — "...press R1 to", "access your helmet from
    /// your", "loadout." — and each fragment was translated and
    /// chipped on its own, which shredded the sentence ("R1へ",
    /// "ヘルメットを……から……"). The grouping in recognizeBlocks
    /// splits on relative gaps to keep menu rows apart; this
    /// pass joins blocks back together when they are plainly
    /// one paragraph: stacked tight, sharing a column, the
    /// upper text running on without ending punctuation, and
    /// the flow continuing (the next block starts lowercase, or
    /// the upper block is a long fragment). Menu rows stay
    /// apart: their rows are short fragments starting with a
    /// capital, and ALL-CAPS labels never join or get joined.
    static func mergeSentenceBlocks(_ blocks: [Block]) -> [Block] {
        func isCapsLabel(_ text: String) -> Bool {
            let letters = text.filter { $0.isLetter }
            return letters.count >= 2 && letters.allSatisfy { $0.isUppercase }
        }
        func endsSentence(_ text: String) -> Bool {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let last = trimmed.last else { return true }
            return ".!?…:".contains(last)
        }
        var merged: [Block] = []
        for block in blocks {
            if let last = merged.last {
                let gap = last.bounds.minY - block.bounds.maxY
                let overlap = min(last.bounds.maxX, block.bounds.maxX)
                    - max(last.bounds.minX, block.bounds.minX)
                let narrower = min(last.bounds.width, block.bounds.width)
                // A hyphen at the end continues the word on the next
                // line ("or any Ammu-" / "Nation • ahead of a job.",
                // note 0154).
                let flowsOn = (block.text.first?.isLowercase ?? false)
                    || last.text.split(separator: " ").count >= 5
                    || last.text.hasSuffix("-")
                if gap >= -0.005, gap <= 0.02,
                   narrower > 0, overlap >= 0.5 * narrower,
                   !endsSentence(last.text),
                   !isCapsLabel(last.text), !isCapsLabel(block.text),
                   flowsOn {
                    let text = last.text.replacingOccurrences(of: "\n", with: " ")
                        + " " + block.text.replacingOccurrences(of: "\n", with: " ")
                    merged[merged.count - 1] = Block(
                        text: text,
                        bounds: last.bounds.union(block.bounds))
                    continue
                }
            }
            merged.append(block)
        }
        // Second pass (note 2231): a sentence cut at a line end whose
        // continuation starts lowercase directly below it, but another
        // block sorted in between in reading order ("A flyer from a man
        // named Kirk asked" / "MARIANA COUNTY" / "for information about
        // something called a skunk ape."). The lowercase start and the
        // missing sentence end are strong enough to allow a slightly
        // larger gap and a non-adjacent partner.
        var index = 0
        while index < merged.count {
            let upper = merged[index]
            guard !endsSentence(upper.text), !isCapsLabel(upper.text) else { index += 1; continue }
            // The CLOSEST block below, not the first in list order: with
            // a four-line phone bubble the first match was two lines
            // down, and lines 1+3 and 2+4 were joined into two broken
            // halves (note 0108, "Mandy's rent just came / you could
            // charm her, you").
            let partner = merged.indices.filter { other in
                guard other != index else { return false }
                let lower = merged[other]
                guard (lower.text.first?.isLowercase ?? false) || upper.text.hasSuffix("-"),
                      !isCapsLabel(lower.text) else { return false }
                let gap = upper.bounds.minY - lower.bounds.maxY
                let overlap = min(upper.bounds.maxX, lower.bounds.maxX)
                    - max(upper.bounds.minX, lower.bounds.minX)
                let narrower = min(upper.bounds.width, lower.bounds.width)
                return gap >= -0.005 && gap <= 0.06 && narrower > 0 && overlap >= 0.5 * narrower
            }.min { a, b in
                (upper.bounds.minY - merged[a].bounds.maxY) < (upper.bounds.minY - merged[b].bounds.maxY)
            }
            if let other = partner {
                let lower = merged[other]
                let upperText = upper.text.replacingOccurrences(of: "\n", with: " ")
                merged[index] = Block(
                    text: (upperText.hasSuffix("-") ? upperText : upperText + " ")
                        + lower.text.replacingOccurrences(of: "\n", with: " "),
                    bounds: upper.bounds.union(lower.bounds))
                merged.remove(at: other)
                if other < index { index -= 1 }
                continue   // the joined block may continue further
            }
            index += 1
        }
        return merged
    }

    /// A line is worth translating when it carries real words, or looks
    /// like a price/stat (digits with a currency or unit marker). Pure
    /// symbol strings and single letters are OCR noise.
    private static func isReadable(_ text: String) -> Bool {
        let letters = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }
        let latin = letters.filter {
            CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZáéíóúñü")
                .contains($0)
        }
        if latin.count >= 2, Float(latin.count) / Float(max(1, letters.count)) >= 0.5 {
            return true
        }
        let hasDigit = text.unicodeScalars.contains { CharacterSet.decimalDigits.contains($0) }
        return hasDigit && text.contains(where: { "$%:".contains($0) })
    }
}
