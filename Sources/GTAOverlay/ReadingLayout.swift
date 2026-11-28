import AppKit

/// The misuzu-style reading displays (supervisor note 0733, the user's
/// design decision; reference shots docs/ref-misuzu-*.jpg). One drawing
/// path serves the window on screen and the frame burned into a
/// recording, so what the recording shows is what the user saw.
enum ReadingLayout {
    static let background = NSColor(calibratedRed: 0.07, green: 0.08, blue: 0.11, alpha: 0.9)
    static let headerColor = NSColor(calibratedWhite: 0.68, alpha: 1)
    static let bodyColor = NSColor(calibratedWhite: 0.94, alpha: 1)
    static let dividerColor = NSColor(calibratedWhite: 1, alpha: 0.16)

    // MARK: - Book / magazine: two columns over nearly the whole picture

    /// The book box inside the preview (or frame): nearly the whole
    /// picture, a small margin all round (ref-misuzu-book.jpg).
    static func bookBox(in area: NSRect) -> NSRect {
        area.insetBy(dx: area.width * 0.022, dy: area.height * 0.035)
    }

    final class BookLayout {
        let storage: NSTextStorage
        let manager = NSLayoutManager()
        let left: NSTextContainer
        let right: NSTextContainer
        let fontSize: CGFloat
        let padding: CGFloat
        let headerHeight: CGFloat
        let columnWidth: CGFloat
        let columnHeight: CGFloat
        let gap: CGFloat
        let pending: Bool
        let headerFont: NSFont
        /// Everything fits in the two columns as they stand.
        let fits: Bool
        /// Height the content needs (more than the box when it does not fit).
        let neededHeight: CGFloat

        init(paragraphs: [String], pending: Bool, box: NSSize, fontSize: CGFloat, growRight: Bool) {
            self.pending = pending
            self.fontSize = fontSize
            padding = max(10, box.height * 0.035)
            headerFont = NSFont.systemFont(ofSize: max(10, box.height * 0.021))
            headerHeight = headerFont.pointSize * 1.9
            gap = max(16, box.width * 0.032)
            columnWidth = max(40, (box.width - padding * 2 - gap) / 2)
            columnHeight = max(40, box.height - padding * 2 - headerHeight)
            let style = NSMutableParagraphStyle()
            style.lineSpacing = fontSize * 0.32
            style.paragraphSpacing = fontSize * 0.85
            style.lineBreakMode = .byWordWrapping
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: fontSize, weight: .regular),
                .foregroundColor: ReadingLayout.bodyColor,
                .paragraphStyle: style,
            ]
            storage = NSTextStorage(string: paragraphs.joined(separator: "\n"), attributes: attributes)
            storage.addLayoutManager(manager)
            left = NSTextContainer(size: NSSize(width: columnWidth, height: columnHeight))
            right = NSTextContainer(size: NSSize(width: columnWidth,
                                                 height: growRight ? .greatestFiniteMagnitude : columnHeight))
            left.lineFragmentPadding = 0
            right.lineFragmentPadding = 0
            manager.addTextContainer(left)
            manager.addTextContainer(right)
            manager.ensureLayout(for: right)
            let total = manager.numberOfGlyphs
            let rightRange = manager.glyphRange(for: right)
            let laidOut = total == 0 ? 0 : NSMaxRange(rightRange)
            let rightUsed = manager.usedRect(for: right).height
            fits = laidOut >= total && rightUsed <= columnHeight + 0.5
            neededHeight = max(box.height, padding * 2 + headerHeight + rightUsed)
        }

        /// Draws into a FLIPPED context, the box's top-left at `origin`.
        func draw(at origin: NSPoint, boxSize: NSSize) {
            let headerY = origin.y + padding
            let headerAttributes: [NSAttributedString.Key: Any] = [
                .font: headerFont, .foregroundColor: ReadingLayout.headerColor,
            ]
            let leftHeader = pending ? "読み物モード：翻訳中..." : "読み物モード"
            (leftHeader as NSString).draw(at: NSPoint(x: origin.x + padding, y: headerY),
                                          withAttributes: headerAttributes)
            if pending {
                let note = "...（続きを翻訳中）" as NSString
                let width = note.size(withAttributes: headerAttributes).width
                note.draw(at: NSPoint(x: origin.x + boxSize.width - padding - width, y: headerY),
                          withAttributes: headerAttributes)
            }
            let top = origin.y + padding + headerHeight
            let leftOrigin = NSPoint(x: origin.x + padding, y: top)
            let rightOrigin = NSPoint(x: origin.x + padding + columnWidth + gap, y: top)
            manager.drawGlyphs(forGlyphRange: manager.glyphRange(for: left), at: leftOrigin)
            manager.drawGlyphs(forGlyphRange: manager.glyphRange(for: right), at: rightOrigin)
            let dividerX = origin.x + padding + columnWidth + gap / 2
            ReadingLayout.dividerColor.setFill()
            NSRect(x: dividerX, y: top, width: 1,
                   height: max(columnHeight, neededHeight - padding * 2 - headerHeight)).fill()
        }
    }

    /// The largest reading size (down to a floor) at which the page fits
    /// both columns; below the floor the page keeps the floor size and
    /// the right column runs on (the window scrolls; nothing is cut).
    static func bookLayout(paragraphs: [String], pending: Bool, box: NSSize,
                           growRight: Bool) -> BookLayout {
        let largest = max(14, min(30, box.height * 0.031))
        let smallest = max(11, box.height * 0.022)
        var size = largest
        while true {
            let layout = BookLayout(paragraphs: paragraphs, pending: pending, box: box,
                                    fontSize: size, growRight: false)
            if layout.fits || size - 1 < smallest {
                return growRight && !layout.fits
                    ? BookLayout(paragraphs: paragraphs, pending: pending, box: box,
                                 fontSize: size, growRight: true)
                    : layout
            }
            size -= 1
        }
    }

    // MARK: - Phone messages and other screens: the right-hand list

    /// "名前：訳文" for a block whose first source line is a sender name
    /// (ref-misuzu-phone-messages.jpg), otherwise the translation on one line.
    static func panelLine(source: String, translation: String) -> String {
        let sourceLines = source.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let translatedLines = translation.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if sourceLines.count >= 2, translatedLines.count >= 2, looksLikeName(sourceLines[0]),
           !translatedLines[0].contains("：") {
            let name = translatedLines[0].trimmingCharacters(in: CharacterSet(charactersIn: ":："))
            return name + "：" + translatedLines.dropFirst().joined(separator: " ")
        }
        return translatedLines.joined(separator: " ")
    }

    /// A sender label: one to three capitalised words, no sentence
    /// punctuation ("Cal", "Brian", "Lucia (Yolanda's phone)").
    static func looksLikeName(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.count <= 28, let last = trimmed.last, !".!?,:;".contains(last) else { return false }
        let words = trimmed.replacingOccurrences(of: "(", with: " ")
            .replacingOccurrences(of: ")", with: " ")
            .split(separator: " ")
        guard (1...4).contains(words.count),
              let first = words.first?.first, first.isUppercase else { return false }
        return words.allSatisfy { word in
            word.allSatisfy { $0.isLetter || $0 == "'" || $0 == "’" || $0 == "." || $0 == "-" }
        }
    }

    /// The panel's box: the right side of the picture, from the top
    /// (36 % wide, as tall as its lines need, at most 80 %).
    static func panelBox(in area: NSRect, lineCount: Int, fontSize: CGFloat) -> NSRect {
        let width = area.width * 0.36
        let rowHeight = fontSize * 1.75
        let height = min(area.height * 0.8, fontSize * 2.6 + rowHeight * CGFloat(max(1, lineCount)) + fontSize)
        return NSRect(x: area.maxX - width - area.width * 0.018,
                      y: area.maxY - height - area.height * 0.03,
                      width: width, height: height)
    }

    static func panelFontSize(for area: NSRect) -> CGFloat {
        max(12, min(26, area.height * 0.027))
    }

    /// One truncated line per entry under a small header.
    static func panelText(lines: [String], fontSize: CGFloat) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let header = NSMutableParagraphStyle()
        header.paragraphSpacing = fontSize * 0.55
        out.append(NSAttributedString(string: "読み物モード\n", attributes: [
            .font: NSFont.systemFont(ofSize: fontSize * 0.62),
            .foregroundColor: headerColor, .paragraphStyle: header,
        ]))
        let row = NSMutableParagraphStyle()
        row.lineBreakMode = .byTruncatingTail
        row.paragraphSpacing = fontSize * 0.75
        for (index, line) in lines.enumerated() {
            out.append(NSAttributedString(string: line + (index < lines.count - 1 ? "\n" : ""), attributes: [
                .font: NSFont.systemFont(ofSize: fontSize, weight: .medium),
                .foregroundColor: bodyColor, .paragraphStyle: row,
            ]))
        }
        return out
    }

    // MARK: - SNS comments: chips per item

    /// A comment feed: two or more "@handle" lines on screen
    /// (ref-misuzu-sns-chips.jpg). Each comment gets its own chip; no panel.
    static func isSNSScreen(_ sources: [String]) -> Bool {
        sources.flatMap { $0.components(separatedBy: .newlines) }
            .filter { line in
                let t = line.trimmingCharacters(in: .whitespaces)
                return t.hasPrefix("@") && t.count >= 3 && !t.contains(" ")
            }.count >= 2
    }

    /// A message thread or list: a "Messages" heading, or two or more
    /// blocks that start with a sender name. Listed in the panel only;
    /// chips over the phone's bubbles are left out (ref-misuzu-phone-messages.jpg).
    static func isMessageScreen(_ sources: [String]) -> Bool {
        let lines = sources.flatMap { $0.components(separatedBy: .newlines) }
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        if lines.contains("messages") || lines.contains("message") { return true }
        return sources.filter { source in
            let parts = source.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            return parts.count >= 2 && looksLikeName(parts[0])
        }.count >= 2
    }

    /// A chip on a comment shows the comment, not the handle above it.
    static func withoutHandles(_ translation: String) -> String {
        let kept = translation.components(separatedBy: .newlines).filter {
            !$0.trimmingCharacters(in: .whitespaces).hasPrefix("@")
        }
        return kept.joined(separator: "\n")
    }

    // MARK: - Recording

    /// Runs `draw` with the current context flipped (top-left origin),
    /// for the layout manager, inside an unflipped canvas of `height`.
    static func drawFlipped(canvasHeight: CGFloat, _ draw: () -> Void) {
        guard let current = NSGraphicsContext.current else { return }
        let cg = current.cgContext
        cg.saveGState()
        cg.translateBy(x: 0, y: canvasHeight)
        cg.scaleBy(x: 1, y: -1)
        let flipped = NSGraphicsContext(cgContext: cg, flipped: true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = flipped
        draw()
        NSGraphicsContext.restoreGraphicsState()
        cg.restoreGState()
    }
}
