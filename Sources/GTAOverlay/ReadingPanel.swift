import AppKit

/// Side panel for reading mode: lists each on-screen text block with its
/// translation. Unlike the subtitle overlay this window is meant to be
/// read at leisure, so it is a normal titled, scrollable window.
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

    override func makeKeyAndOrderFront(_ sender: Any?) {
        super.makeKeyAndOrderFront(sender)
        Self.setMirror(visible: true)
    }

    override func orderFront(_ sender: Any?) {
        super.orderFront(sender)
        Self.setMirror(visible: true)
    }

    override func orderOut(_ sender: Any?) {
        super.orderOut(sender)
        Self.setMirror(visible: false)
    }

    override func close() {
        super.close()
        Self.setMirror(visible: false)
    }

    init() {
        // The text view comes from AppKit's scrollable factory, sized to
        // the clip view. It used to be built by hand at a fixed 460 pt
        // inside a scroll view whose visible width is smaller (scroller,
        // border): the document was wider than the view, the clip view
        // scrolled sideways, and the first letter of every line was cut
        // off — "Her address" showed as "ler address" (user photo,
        // supervisor note 0108).
        let scroll = NSTextView.scrollableTextView()
        textView = scroll.documentView as! NSTextView
        super.init(contentRect: NSRect(x: 0, y: 0, width: 460, height: 700),
                   styleMask: [.titled, .closable, .resizable, .miniaturizable],
                   backing: .buffered, defer: false)
        title = "FreeCapture — 読むモード"
        isReleasedWhenClosed = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        textView.isEditable = false
        textView.isRichText = true
        textView.isHorizontallyResizable = false
        textView.textContainer?.widthTracksTextView = true
        textView.textContainerInset = NSSize(width: 14, height: 14)
        contentView = scroll
        if let visible = NSScreen.main?.visibleFrame {
            setFrameOrigin(NSPoint(x: visible.maxX - frame.width - 12,
                                   y: visible.maxY - frame.height - 12))
        }
    }

    func show(blocks: [(source: String, translation: String, bounds: CGRect)]) {
        setBlocks(blocks)
        makeKeyAndOrderFront(nil)
    }

    /// Fills the panel without bringing it forward (also used by tests to
    /// render it off screen).
    func setBlocks(_ blocks: [(source: String, translation: String, bounds: CGRect)]) {
        let out = NSMutableAttributedString()
        let translationAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 15, weight: .medium)
        ]
        let sourceAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11),
            .foregroundColor: NSColor.secondaryLabelColor
        ]
        // Screen order: top first (Vision y grows upward), then left to
        // right within a row (note 0108: the phone's first message was
        // listed near the bottom of the panel).
        // Scraps whose translation came back empty ("J26 4B7", "PaL!",
        // "COOP") are left out rather than listed as failures; a longer
        // block that failed is still listed (note 0154).
        let blocks = blocks.filter { block in
            !(block.translation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
              && block.source.split(whereSeparator: { $0 == " " || $0 == "\n" }).count <= 2)
        }
        let ordered = blocks.sorted { a, b in
            if abs(a.bounds.maxY - b.bounds.maxY) > 0.015 { return a.bounds.maxY > b.bounds.maxY }
            return a.bounds.minX < b.bounds.minX
        }
        Self.setMirror(blocks: ordered.map {
            (translation: $0.translation.isEmpty ? "（翻訳できませんでした）" : $0.translation,
             source: $0.source)
        })
        for (index, block) in ordered.enumerated() {
            if index > 0 { out.append(NSAttributedString(string: "\n\n")) }
            // A block whose translation failed stays visible as a
            // failure (review item 27): silently dropping it made
            // the panel look complete when it was not.
            let translationText = block.translation.isEmpty
                ? "（翻訳できませんでした）" : block.translation
            out.append(NSAttributedString(string: translationText,
                                          attributes: translationAttributes))
            out.append(NSAttributedString(string: "\n"))
            out.append(NSAttributedString(string: block.source,
                                          attributes: sourceAttributes))
        }
        textView.textStorage?.setAttributedString(out)
        textView.scroll(.zero)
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
