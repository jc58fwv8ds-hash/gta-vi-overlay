import AppKit

/// Side panel for reading mode: lists each on-screen text block with its
/// translation. Unlike the subtitle overlay this window is meant to be
/// read at leisure, so it is a normal titled, scrollable window.
final class ReadingPanel: NSWindow {
    private let textView = NSTextView()

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 460, height: 700),
                   styleMask: [.titled, .closable, .resizable, .miniaturizable],
                   backing: .buffered, defer: false)
        title = "FreeCapture — 読むモード"
        isReleasedWhenClosed = false
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        textView.frame = NSRect(x: 0, y: 0, width: 460, height: 700)
        textView.isEditable = false
        textView.isRichText = true
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainerInset = NSSize(width: 14, height: 14)
        scroll.documentView = textView
        contentView = scroll
        if let visible = NSScreen.main?.visibleFrame {
            setFrameOrigin(NSPoint(x: visible.maxX - frame.width - 12,
                                   y: visible.maxY - frame.height - 12))
        }
    }

    func show(blocks: [(source: String, translation: String, bounds: CGRect)]) {
        let out = NSMutableAttributedString()
        let translationAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 15, weight: .medium)
        ]
        let sourceAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11),
            .foregroundColor: NSColor.secondaryLabelColor
        ]
        for (index, block) in blocks.enumerated() {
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
        makeKeyAndOrderFront(nil)
    }
}
