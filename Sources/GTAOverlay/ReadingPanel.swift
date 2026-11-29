import AppKit

/// Reading-mode list: each on-screen text block's translation, one line
/// each, in a box over the top right of the picture (note 0733).
final class ReadingPanel: NSWindow {
    private let textView: NSTextView

    /// What the panel shows, mirrored for the recorder (note 0140: the
    /// panel is burned into recordings so it can be checked from the
    /// file). Read from the capture frame queue, so it is kept under a
    /// lock and never touches AppKit there.
    private static let mirrorLock = NSLock()
    private static var mirroredBlocks: [(translation: String, source: String)] = []
    private static var mirroredVisible = false

    /// The blocks to burn in, or [] when the panel is not on screen.
    static func blocksForRecording() -> [(translation: String, source: String)] {
        mirrorLock.lock(); defer { mirrorLock.unlock() }
        return mirroredVisible ? mirroredBlocks : []
    }

    private static func setMirror(blocks: [(translation: String, source: String)]? = nil, visible: Bool? = nil) {
        mirrorLock.lock()
        if let blocks { mirroredBlocks = blocks }
        if let visible { mirroredVisible = visible }
        mirrorLock.unlock()
    }

    override func orderFront(_ sender: Any?) {
        super.orderFront(sender)
        Self.setMirror(visible: true)
    }

    override func orderOut(_ sender: Any?) {
        super.orderOut(sender)
        pageTimer?.invalidate()
        pageTimer = nil
        Self.setMirror(visible: false)
    }

    override func close() {
        super.close()
        Self.setMirror(visible: false)
    }

    /// Note 0733 (the user's design decision; docs/ref-misuzu-phone-messages.jpg):
    /// no longer a titled side window but a dark translucent box over
    /// the top right of the picture — a small 「読み物モード」 header,
    /// then one line per item, 「名前：訳文」 for a message, long lines
    /// cut with 「…」 at the end. Lines are never dropped: a long list
    /// scrolls (the box is not click-through for that reason).
    private let scroll: NSScrollView
    private var area: NSRect?
    private var lines: [String] = []
    /// Pages of the list (note 1035 B5): rows that do not fit the box at
    /// the set size go to the next page, turned every few seconds.
    private var allShown: [(line: String, source: String)] = []
    private var pageIndex = 0
    private var pageTimer: Timer?

    init() {
        scroll = NSTextView.scrollableTextView()
        textView = scroll.documentView as! NSTextView
        super.init(contentRect: NSRect(x: 0, y: 0, width: 460, height: 400),
                   styleMask: [.borderless],
                   backing: .buffered, defer: false)
        title = "FreeCapture — 読み物モード"
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = false
        hidesOnDeactivate = false
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        textView.drawsBackground = false
        textView.isEditable = false
        textView.isSelectable = false
        textView.isRichText = true
        textView.isHorizontallyResizable = false
        textView.textContainer?.widthTracksTextView = true
        textView.textContainerInset = NSSize(width: 12, height: 10)
        let container = NSView()
        container.wantsLayer = true
        container.layer?.backgroundColor = ReadingLayout.background.cgColor
        container.layer?.cornerRadius = 8
        scroll.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: container.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        contentView = container
    }

    override var canBecomeKey: Bool { false }

    /// Places the box over the top right of the preview picture.
    func align(to previewContent: NSRect) {
        area = previewContent
        place()
    }

    private func place() {
        guard let area else { return }
        let font = ReadingLayout.panelFontSize(for: area)
        let box = ReadingLayout.panelBox(in: area, lineCount: lines.count, fontSize: font)
        if box != frame { setFrame(box, display: true) }
    }

    func show(blocks: [(source: String, translation: String, bounds: CGRect)]) {
        setBlocks(blocks)
        orderFrontRegardless()
        Self.setMirror(visible: true)
    }

    /// What the panel lists (note 0213, from recorded frames): no failed
    /// lines (headings showed as 「（翻訳できませんでした）」), no lines that
    /// came back as their own source (amounts such as "$569", raw
    /// handles), and no block whose words are already in a longer block
    /// of the same screen (a scrap "…NG GLORY" next to "MORNING GLORY").
    static func panelBlocks(_ blocks: [(source: String, translation: String, bounds: CGRect)])
        -> [(source: String, translation: String, bounds: CGRect)] {
        let useful = blocks.filter { block in
            let translation = block.translation.trimmingCharacters(in: .whitespacesAndNewlines)
            return !translation.isEmpty && translation != block.source.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let keys = useful.map { ReadingTranslationCache.key($0.source) }
        let tokens = keys.map { Set($0.split(separator: " ").map(String.init)) }
        return useful.enumerated().filter { index, _ in
            let mine = tokens[index]
            guard !mine.isEmpty else { return false }
            return !tokens.enumerated().contains { other, theirs in
                guard other != index, keys[other].count > keys[index].count else { return false }
                // Contained as text (a scrap cut mid-word: "ng glory" in
                // "morning glory"), or mostly the same words.
                return keys[other].contains(keys[index])
                    || Double(mine.intersection(theirs).count) / Double(mine.count) >= 0.8
            }
        }.map(\.element)
    }

    /// Fills the panel without bringing it forward (also used by tests to
    /// render it off screen).
    func setBlocks(_ blocks: [(source: String, translation: String, bounds: CGRect)]) {
        // Screen order: top first (Vision y grows upward), then left to
        // right within a row (note 0108).
        let ordered = Self.panelBlocks(blocks).sorted { a, b in
            if abs(a.bounds.maxY - b.bounds.maxY) > 0.015 { return a.bounds.maxY > b.bounds.maxY }
            return a.bounds.minX < b.bounds.minX
        }
        let shown = ordered.map { (line: ReadingLayout.panelLine(source: $0.source, translation: $0.translation),
                                   source: $0.source) }
            .filter { !$0.line.isEmpty }
        allShown = shown
        pageIndex = 0
        pageTimer?.invalidate()
        pageTimer = nil
        renderPage()
    }

    private func renderPage() {
        let area = self.area ?? NSRect(x: 0, y: 0, width: 1600, height: 900)
        let font = ReadingLayout.panelFontSize(for: area)
        let pages = ReadingLayout.pages(allShown, size: ReadingLayout.panelRowsPerPage(area: area, fontSize: font))
        if pageIndex >= pages.count { pageIndex = 0 }
        let page = pages[pageIndex]
        let label = pages.count > 1 ? "\(pageIndex + 1)/\(pages.count)" : nil
        lines = page.map(\.line)
        var mirror = page.map { (translation: $0.line, source: $0.source) }
        if let label { mirror.append((translation: label, source: ReadingLayout.pageMarker)) }
        Self.setMirror(blocks: mirror)
        place()
        textView.textStorage?.setAttributedString(ReadingLayout.panelText(lines: lines, fontSize: font, pageLabel: label))
        textView.scroll(.zero)
        if pages.count > 1, pageTimer == nil {
            let timer = Timer(timeInterval: DisplaySettings.readingPageSeconds, repeats: true) { [weak self] _ in
                guard let self else { return }
                self.pageIndex += 1
                self.renderPage()
            }
            RunLoop.main.add(timer, forMode: .common)
            pageTimer = timer
        }
    }

    /// The panel's content as an image (test rendering).
    func renderContent() -> NSImage? {
        guard let view = contentView else { return nil }
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        let image = NSImage(size: view.bounds.size)
        image.addRepresentation(rep)
        return image
    }
}
