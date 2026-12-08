import AppKit

/// The misuzu-style reading displays (supervisor note 0733, the user's
/// design decision; reference shots docs/ref-misuzu-*.jpg). One drawing
/// path serves the window on screen and the frame burned into a
/// recording, so what the recording shows is what the user saw.
enum ReadingLayout {
    // Addendum 31: at 0.9 the game's own text panel read through the
    // book box and collided with the translation (session EEF80AF6);
    // 0.97 keeps a hint of translucency without the bleed-through.
    static let background = NSColor(calibratedRed: 0.07, green: 0.08, blue: 0.11, alpha: 0.97)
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
        /// "2/3" when the page is one of several (note 1035 B5).
        var pageLabel: String?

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
            let rightHeader = [pageLabel.map { "ページ \($0)" }, pending ? "...（続きを翻訳中）" : nil]
                .compactMap { $0 }.joined(separator: "　")
            if !rightHeader.isEmpty {
                let note = rightHeader as NSString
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
    /// The reading sizes for a box, with the user's size setting (note
    /// 1035 B7). The floor is never undercut (B5): what does not fit at
    /// the floor goes to another page.
    static func bookSizes(box: NSSize, scale: Double = DisplaySettings.readingScale) -> (largest: CGFloat, smallest: CGFloat) {
        let largest = max(14, min(30, box.height * 0.031)) * scale
        let smallest = max(11, box.height * 0.022) * scale
        return (largest, min(smallest, largest))
    }

    /// The page's paragraphs split into pages that each fit both columns
    /// at the floor size or larger (note 1035 B5, misuzu's rule: no type
    /// below the floor; page instead). A paragraph too long for a page on
    /// its own still gets a page of its own.
    static func bookPages(paragraphs: [String], box: NSSize,
                          scale: Double = DisplaySettings.readingScale) -> [[String]] {
        let floor = bookSizes(box: box, scale: scale).smallest
        var pages: [[String]] = []
        var current: [String] = []
        for paragraph in paragraphs {
            let candidate = current + [paragraph]
            let layout = BookLayout(paragraphs: candidate, pending: false, box: box, fontSize: floor, growRight: false)
            if layout.fits || current.isEmpty {
                current = candidate
            } else {
                pages.append(current)
                current = [paragraph]
            }
        }
        if !current.isEmpty || pages.isEmpty { pages.append(current) }
        return pages
    }

    static func bookLayout(paragraphs: [String], pending: Bool, box: NSSize,
                           growRight: Bool) -> BookLayout {
        let (largest, smallest) = bookSizes(box: box)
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
        // Senders are written in Title Case; an ALL-CAPS line is a sign or a
        // label: at 07:48 (note 1035 B8) the blocks "NARNING / PARK HERE® DO
        // NOT" and "NO / SMOKING" made a sign a message screen.
        let letters = trimmed.filter(\.isLetter)
        if letters.count >= 2, letters == letters.uppercased() { return false }
        if signWords.contains(where: { trimmed.lowercased().hasPrefix($0) }) { return false }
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

    static func panelFontSize(for area: NSRect, scale: Double = DisplaySettings.readingScale) -> CGFloat {
        max(12, min(26, area.height * 0.027)) * scale
    }

    /// Lines per page of the list: as many rows as the 80 % box holds
    /// (note 1035 B5: the list pages instead of shrinking).
    static func panelRowsPerPage(area: NSRect, fontSize: CGFloat) -> Int {
        max(3, Int((area.height * 0.8 - fontSize * 3.6) / (fontSize * 1.75)))
    }

    static func pages<T>(_ items: [T], size: Int) -> [[T]] {
        guard size > 0, items.count > size else { return [items] }
        return stride(from: 0, to: items.count, by: size).map { Array(items[$0..<min($0 + size, items.count)]) }
    }

    /// One truncated line per entry under a small header.
    static func panelText(lines: [String], fontSize: CGFloat, pageLabel: String? = nil) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let header = NSMutableParagraphStyle()
        header.paragraphSpacing = fontSize * 0.55
        let title = pageLabel.map { "読み物モード（\($0)）" } ?? "読み物モード"
        out.append(NSAttributedString(string: title + "\n", attributes: [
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

    static let signWords = ["no ", "do not", "don't", "warning", "caution", "danger", "exit", "keep ", "stop",
                            "private", "authorized", "park", "tow"]

    /// What decided the layout, for the reading_layout log (note 1035 B8).
    static func layoutFeatures(_ sources: [String]) -> [String: Any] {
        let lines = sources.flatMap { $0.components(separatedBy: .newlines) }
            .map { $0.trimmingCharacters(in: .whitespaces) }
        let handles = lines.filter { $0.hasPrefix("@") && $0.count >= 3 && !$0.contains(" ") }.count
        let header = lines.contains { ["messages", "message"].contains($0.lowercased()) }
        let named = sources.filter { source in
            let parts = source.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            return parts.count >= 2 && looksLikeName(parts[0])
        }.count
        let capsLines = lines.filter { line in
            let l = line.filter(\.isLetter); return l.count >= 4 && l == l.uppercased()
        }.count
        return ["handles": handles, "messages_header": header, "named_blocks": named,
                "caps_lines": capsLines, "lines": lines.count]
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

    /// Page label carried in a recording mirror: an entry with this source.
    static let pageMarker = "\u{0}page"

    /// Splits a mirror into (entries, pending, page label).
    static func unpackMirror(_ blocks: [(translation: String, source: String)])
        -> (entries: [(translation: String, source: String)], pending: Bool, page: String?) {
        var entries: [(translation: String, source: String)] = []
        var pending = false
        var page: String?
        for block in blocks {
            if block.source == pageMarker { page = block.translation }
            else if block.source.isEmpty, block.translation.isEmpty { pending = true }
            else { entries.append(block) }
        }
        return (entries, pending, page)
    }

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

/// Translations laid over the in-game phone (supervisor addendum
/// 2026-12-01 00:00, the user's decision: on the phone, not in the side
/// panel). Each message's translation is a plate right below its bubble,
/// or, when that spot is taken, over the bubble itself; always inside the
/// phone's screen. A known speaker leads the plate (「カル：…」). What does
/// not fit goes to the side panel instead — never both.
/// Computed in a 1920 x 1080 reference space and returned normalized
/// (Vision-style, origin bottom-left), so the window and the recording
/// draw the same plates.
enum PhonePlates {
    /// `fontSize` is in the 1920 x 1080 reference space; 0 means the
    /// standard plate size.
    struct Plate: Equatable {
        let rect: CGRect; let text: String; let source: String
        var fontSize: CGFloat = 0
        var opaque = false
        func shifted(_ offset: CGPoint) -> Plate {
            guard offset != .zero else { return self }
            var copy = Plate(rect: rect.offsetBy(dx: offset.x, dy: offset.y), text: text, source: source)
            copy.fontSize = fontSize; copy.opaque = opaque
            return copy
        }
    }
    struct Input { let source: String; let text: String; let bounds: CGRect }

    static let reference = CGSize(width: 1920, height: 1080)

    static func fontSize(scale: Double = DisplaySettings.readingScale) -> CGFloat {
        reference.height * 0.021 * scale
    }

    static func attributes(fontSize: CGFloat) -> [NSAttributedString.Key: Any] {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byWordWrapping
        return [.font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
                .foregroundColor: NSColor.white, .paragraphStyle: style]
    }

    /// Plates and the inputs that found no place.
    static func layout(_ inputs: [Input], phone: CGRect, scale: Double = DisplaySettings.readingScale)
        -> (plates: [Plate], overflow: [Input]) {
        let W = reference.width, H = reference.height
        var phonePx = CGRect(x: phone.minX * W, y: phone.minY * H, width: phone.width * W, height: phone.height * H)
        // The detected area can include the phone's body and bezel (and,
        // tilted, some background beside it); the plates keep to the column
        // the messages themselves stand in, a little wider.
        if let first = inputs.first {
            let union = inputs.dropFirst().reduce(first.bounds) { $0.union($1.bounds) }
            let left = max(phonePx.minX, union.minX * W - phonePx.width * 0.04)
            let right = min(phonePx.maxX, union.maxX * W + phonePx.width * 0.04)
            if right - left >= phonePx.width * 0.5 {
                phonePx = CGRect(x: left, y: phonePx.minY, width: right - left, height: phonePx.height)
            }
        }
        let margin = max(6, phonePx.width * 0.02)
        let pad: CGFloat = 8
        let width = phonePx.width - margin * 2
        let font = fontSize(scale: scale)
        let attrs = attributes(fontSize: font)
        let px: (CGRect) -> CGRect = { CGRect(x: $0.minX * W, y: $0.minY * H, width: $0.width * W, height: $0.height * H) }
        let ordered = inputs.sorted { $0.bounds.maxY > $1.bounds.maxY }
        let bubbles = ordered.map { px($0.bounds) }
        var placed: [CGRect] = []
        var plates: [Plate] = []
        var overflow: [Input] = []
        let inner = phonePx.insetBy(dx: margin * 0.5, dy: margin * 0.5)
        for (index, input) in ordered.enumerated() {
            let measured = NSAttributedString(string: input.text, attributes: attrs).boundingRect(
                with: NSSize(width: width - pad * 2, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading])
            let height = ceil(measured.height) + pad * 2
            let bubble = bubbles[index]
            let others = bubbles.enumerated().filter { $0.offset != index }.map(\.element)
            func free(_ rect: CGRect, allowOwn: Bool) -> Bool {
                guard inner.contains(rect) else { return false }
                if placed.contains(where: { $0.intersects(rect) }) { return false }
                if others.contains(where: { $0.insetBy(dx: 2, dy: 2).intersects(rect) }) { return false }
                return allowOwn || !bubble.intersects(rect)
            }
            let below = CGRect(x: phonePx.minX + margin, y: bubble.minY - 4 - height, width: width, height: height)
            let cover = CGRect(x: phonePx.minX + margin, y: bubble.maxY - height, width: width, height: height)
            guard let chosen = [below, cover].first(where: { free($0, allowOwn: $0 == cover) }) else {
                overflow.append(input); continue
            }
            placed.append(chosen)
            plates.append(Plate(rect: CGRect(x: chosen.minX / W, y: chosen.minY / H,
                                             width: chosen.width / W, height: chosen.height / H),
                                text: input.text, source: input.source))
        }
        return (plates, overflow)
    }

    /// Draws plates into the current (unflipped) context over `videoRect`.
    static func draw(_ plates: [Plate], in videoRect: CGRect, scale: Double = DisplaySettings.readingScale) {
        let factor = videoRect.height / reference.height
        let standard = attributes(fontSize: fontSize(scale: scale) * factor)
        for plate in plates {
            let attrs = plate.fontSize > 0 ? attributes(fontSize: plate.fontSize * factor) : standard
            let rect = CGRect(x: videoRect.minX + plate.rect.minX * videoRect.width,
                              y: videoRect.minY + plate.rect.minY * videoRect.height,
                              width: plate.rect.width * videoRect.width,
                              height: plate.rect.height * videoRect.height)
            // A cover plate replaces the English: fully opaque.
            ReadingLayout.background.withAlphaComponent(plate.opaque ? 1 : 0.93).setFill()
            NSBezierPath(roundedRect: rect, xRadius: (plate.opaque ? 3 : 6) * factor,
                         yRadius: (plate.opaque ? 3 : 6) * factor).fill()
            let pad = (plate.opaque ? CoverPlates.pad : 8) * factor
            let text = NSAttributedString(string: plate.text, attributes: attrs)
            var box = rect.insetBy(dx: pad, dy: pad)
            if plate.opaque {
                // Vertically centred in the original's rectangle.
                let used = ceil(text.boundingRect(with: NSSize(width: box.width, height: .greatestFiniteMagnitude),
                                                  options: [.usesLineFragmentOrigin, .usesFontLeading]).height)
                if used < box.height { box = NSRect(x: box.minX, y: box.minY + (box.height - used) / 2, width: box.width, height: used) }
            }
            text.draw(with: box, options: [.usesLineFragmentOrigin, .usesFontLeading])
        }
    }

    /// "名前：訳文" when the speaker is known: a list row whose first line is
    /// a name, or, in a conversation, a bubble on the left (the other
    /// person) under the contact's name heading. The player's own bubbles
    /// (right side) carry no name.
    static func plateText(source: String, translation: String, bounds: CGRect, phone: CGRect,
                          contact: String?) -> String {
        let line = ReadingLayout.panelLine(source: source, translation: translation)
        if line.contains("：") { return line }
        if let contact, bounds.midX < phone.midX - phone.width * 0.05 { return "\(contact)：\(line)" }
        return line
    }
}


/// Menus, settings, maps and other UI screens (supervisor addendum 2
/// 2026-12-01 00:19, the user's instruction after two photos): each
/// block's translation REPLACES its English in place — a plate over the
/// block's own rectangle, same position and width; no side chips, no
/// panel repeating the lines. The type shrinks to fit the rectangle; a
/// translation that does not fit at the floor size, or a plate that would
/// overlap another, is not shown at all (never moved aside).
enum CoverPlates {
    static let pad: CGFloat = 3

    struct Input { let source: String; let text: String; let bounds: CGRect }

    /// `occupied`: plates already on screen (normalized) that new ones must
    /// not overlap (addendum 3: added messages join, nothing is rebuilt).
    static func layout(_ inputs: [Input], scale: Double = DisplaySettings.readingScale,
                       occupied: [CGRect] = [])
        -> (plates: [PhonePlates.Plate], skipped: [Input]) {
        let W = PhonePlates.reference.width, H = PhonePlates.reference.height
        let largest = H * 0.026 * scale
        let floor = H * 0.012 * scale
        var plates: [PhonePlates.Plate] = []
        var placed: [CGRect] = occupied.map { CGRect(x: $0.minX * W, y: $0.minY * H, width: $0.width * W, height: $0.height * H) }
        var skipped: [Input] = []
        // Larger blocks first: they are the item text; scraps lose overlaps.
        for input in inputs.sorted(by: { $0.bounds.width * $0.bounds.height > $1.bounds.width * $1.bounds.height }) {
            let b = input.bounds
            // The block plus a hair of margin, so the English is covered.
            let exact = CGRect(x: b.minX * W, y: b.minY * H, width: b.width * W, height: b.height * H)
            let padded = exact.insetBy(dx: -3, dy: -2)
            guard let rect = [padded, exact].first(where: { r in !placed.contains { $0.intersects(r) } }) else {
                skipped.append(input); continue
            }
            let sourceLines = max(1, input.source.components(separatedBy: "\n").count)
            var size = min(largest, rect.height / CGFloat(sourceLines) * 0.82)
            var fitted: CGFloat?
            while size >= floor {
                let measured = NSAttributedString(string: input.text, attributes: PhonePlates.attributes(fontSize: size))
                    .boundingRect(with: NSSize(width: rect.width - pad * 2, height: .greatestFiniteMagnitude),
                                  options: [.usesLineFragmentOrigin, .usesFontLeading])
                if ceil(measured.height) + pad * 2 <= rect.height + 1 { fitted = size; break }
                size -= 0.5
            }
            guard let fontSize = fitted else { skipped.append(input); continue }
            placed.append(rect)
            plates.append(PhonePlates.Plate(rect: CGRect(x: rect.minX / W, y: rect.minY / H,
                                                         width: rect.width / W, height: rect.height / H),
                                            text: input.text, source: input.source,
                                            fontSize: fontSize, opaque: true))
        }
        return (plates, skipped)
    }
}
