import AppKit

/// Book / magazine reading view. Note 0227 put the page's translation on
/// the right half; note 0733 (the user's design decision, after the
/// misuzu_zip video; docs/ref-misuzu-book.jpg) makes it a dark,
/// translucent box over nearly the whole picture with the page in TWO
/// COLUMNS. Lines appear as their translations finish, with
/// 「読み物モード：翻訳中...」 and 「...（続きを翻訳中）」 in the header
/// until the page is done; a new page replaces the old one at once.
/// Nothing is cut: the type shrinks to a floor to fit, and beyond that
/// the right column runs on and the box scrolls.
final class BookReaderWindow: NSPanel {
    private let scroll = NSScrollView()
    private let pageView = BookPageView()
    private var entries: [(translation: String, source: String)] = []
    private var expected = 0

    // Mirror for the recorder (burned into recorded frames while the
    // view is up), read off the capture frame queue.
    private static let mirrorLock = NSLock()
    private static var mirrored: [(translation: String, source: String)] = []
    private static var mirroredPending = false
    private static var mirroredVisible = false

    /// The page for the recorder, or [] when the view is not up. While
    /// the page is still being translated the list ends with an entry
    /// whose translation and source are both empty (the renderer shows
    /// the "translating" header for it).
    static func blocksForRecording() -> [(translation: String, source: String)] {
        mirrorLock.lock(); defer { mirrorLock.unlock() }
        guard mirroredVisible else { return [] }
        return mirroredPending ? mirrored + [(translation: "", source: "")] : mirrored
    }
    private static func setMirror(_ entries: [(translation: String, source: String)]? = nil,
                                  pending: Bool? = nil, visible: Bool? = nil) {
        mirrorLock.lock()
        if let entries { mirrored = entries }
        if let pending { mirroredPending = pending }
        if let visible { mirroredVisible = visible }
        mirrorLock.unlock()
    }

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 900, height: 500),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        // Not click-through: a long page scrolls with the trackpad. The
        // game is on the console, so nothing underneath needs the mouse.
        ignoresMouseEvents = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let container = NSView()
        container.wantsLayer = true
        container.layer?.backgroundColor = ReadingLayout.background.cgColor
        container.layer?.cornerRadius = 10
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.documentView = pageView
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

    /// Nearly the whole preview picture (ref-misuzu-book.jpg).
    func align(to previewContent: NSRect) {
        let box = ReadingLayout.bookBox(in: previewContent)
        if box != frame {
            setFrame(box, display: true)
            render()
        }
    }

    /// Starts a new page: the old page's text goes at once.
    func beginPage(expectedBlocks: Int) {
        entries = []
        expected = expectedBlocks
        render()
        scroll.contentView.scroll(to: .zero)
        orderFrontRegardless()
        Self.setMirror([], pending: expectedBlocks > 0, visible: true)
    }

    /// Adds one translated block (in reading order).
    func append(translation: String, source: String) {
        let trimmed = translation.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == source.trimmingCharacters(in: .whitespacesAndNewlines) {
            expected = max(0, expected - 1)
        } else {
            entries.append((translation: trimmed, source: source))
        }
        render()
        Self.setMirror(entries, pending: entries.count < expected)
    }

    func finishPage() {
        expected = entries.count
        render()
        Self.setMirror(entries, pending: false)
    }

    override func orderOut(_ sender: Any?) {
        super.orderOut(sender)
        Self.setMirror(visible: false)
    }

    private func render() {
        let size = scroll.contentSize.width > 0 ? scroll.contentSize : frame.size
        let layout = ReadingLayout.bookLayout(paragraphs: entries.map(\.translation),
                                              pending: entries.count < expected,
                                              box: size, growRight: true)
        pageView.layout = layout
        pageView.frame = NSRect(x: 0, y: 0, width: size.width, height: layout.neededHeight)
        pageView.needsDisplay = true
    }

    /// The page as drawn (test rendering).
    func renderContent() -> NSImage? {
        guard let view = contentView else { return nil }
        view.layoutSubtreeIfNeeded()
        render()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        let image = NSImage(size: view.bounds.size)
        image.addRepresentation(rep)
        return image
    }
}

private final class BookPageView: NSView {
    var layout: ReadingLayout.BookLayout?
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        layout?.draw(at: .zero, boxSize: bounds.size)
    }
}
