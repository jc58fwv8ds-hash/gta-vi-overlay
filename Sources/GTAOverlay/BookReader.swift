import AppKit

/// Book / magazine reading view (supervisor note 0227, the user's own
/// design: "while the game shows a text page, put the Japanese on the
/// right, even over the picture"). It covers the right half of the
/// preview with a dark, readable column of the current page's
/// translation, in reading order, in a reading-size font; long pages
/// scroll inside it. A new page replaces the old one. Lines arrive one by
/// one as their translations finish.
final class BookReaderWindow: NSPanel {
    private let scroll: NSScrollView
    private let textView: NSTextView
    private var entries: [(translation: String, source: String)] = []
    private var expected = 0

    // Mirror for the recorder (burned into the right half of recorded
    // frames while the view is up), read off the capture frame queue.
    private static let mirrorLock = NSLock()
    private static var mirrored: [(translation: String, source: String)] = []
    private static var mirroredVisible = false
    static func blocksForRecording() -> [(translation: String, source: String)] {
        mirrorLock.lock(); defer { mirrorLock.unlock() }
        return mirroredVisible ? mirrored : []
    }
    private static func setMirror(_ entries: [(translation: String, source: String)]? = nil,
                                  visible: Bool? = nil) {
        mirrorLock.lock()
        if let entries { mirrored = entries }
        if let visible { mirroredVisible = visible }
        mirrorLock.unlock()
    }

    init() {
        scroll = NSTextView.scrollableTextView()
        textView = scroll.documentView as! NSTextView
        super.init(contentRect: NSRect(x: 0, y: 0, width: 400, height: 600),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        // Not click-through: the column scrolls with the trackpad. The
        // game is on the console, so nothing underneath needs the mouse.
        ignoresMouseEvents = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let container = NSView()
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor(calibratedWhite: 0, alpha: 0.86).cgColor
        container.layer?.cornerRadius = 10
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        textView.drawsBackground = false
        textView.isEditable = false
        textView.isSelectable = false
        textView.isHorizontallyResizable = false
        textView.textContainer?.widthTracksTextView = true
        textView.textContainerInset = NSSize(width: 18, height: 16)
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

    /// The right half of the preview's content area, slightly inset.
    func align(to previewContent: NSRect) {
        let width = previewContent.width * 0.5
        setFrame(NSRect(x: previewContent.maxX - width, y: previewContent.minY + 8,
                        width: width - 8, height: previewContent.height - 16),
                 display: true)
    }

    /// Starts a new page: the old page's text goes at once.
    func beginPage(expectedBlocks: Int) {
        entries = []
        expected = expectedBlocks
        render()
        scroll.contentView.scroll(to: .zero)
        orderFrontRegardless()
        Self.setMirror([], visible: true)
    }

    /// Adds one translated block (in reading order).
    func append(translation: String, source: String) {
        let trimmed = translation.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != source.trimmingCharacters(in: .whitespacesAndNewlines)
        else { expected = max(0, expected - 1); render(); return }
        entries.append((translation: trimmed, source: source))
        render()
        Self.setMirror(entries)
    }

    func finishPage() {
        expected = entries.count
        render()
    }

    override func orderOut(_ sender: Any?) {
        super.orderOut(sender)
        Self.setMirror(visible: false)
    }

    private func render() {
        let height = frame.height > 0 ? frame.height : 600
        let size = max(16, min(30, height / 34))
        let body: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: size, weight: .medium),
            .foregroundColor: NSColor.white,
            .paragraphStyle: {
                let p = NSMutableParagraphStyle()
                p.lineSpacing = size * 0.25
                p.paragraphSpacing = size * 0.7
                return p
            }()
        ]
        let note: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: size * 0.7),
            .foregroundColor: NSColor(calibratedWhite: 0.7, alpha: 1)
        ]
        let out = NSMutableAttributedString()
        for entry in entries {
            out.append(NSAttributedString(string: entry.translation + "\n", attributes: body))
        }
        if entries.count < expected {
            out.append(NSAttributedString(string: "（翻訳中… \(entries.count)/\(expected)）", attributes: note))
        }
        textView.textStorage?.setAttributedString(out)
    }
}
