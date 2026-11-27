import AppKit
import AVFoundation

final class OverlayWindow: NSPanel {
    private let translationView = TranslationView()

    init(over contentRect: NSRect) {
        super.init(contentRect: contentRect, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        contentView = translationView
        orderFrontRegardless()
    }

    func show(_ translation: String, above subtitleTop: CGFloat = 0.16,
              videoSize: CGSize = CGSize(width: 16, height: 9)) {
        translationView.translation = translation
        translationView.subtitleTop = subtitleTop
        translationView.videoSize = videoSize
        translationView.needsDisplay = true
    }

    func clear() { show("") }
}

private final class TranslationView: NSView {
    var translation = ""
    var subtitleTop: CGFloat = 0.16
    var videoSize = CGSize(width: 16, height: 9)
    override var isFlipped: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        guard !translation.isEmpty else { return }
        let width = bounds.width * 0.86
        let font = NSFont.systemFont(ofSize: max(22, min(34, bounds.width / 27)), weight: .semibold)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byWordWrapping
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black
        shadow.shadowBlurRadius = 4
        shadow.shadowOffset = NSSize(width: 1, height: -1)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font, .foregroundColor: NSColor.white,
            .paragraphStyle: paragraph, .shadow: shadow
        ]
        let attributed = NSAttributedString(string: translation, attributes: attributes)
        let measurement = attributed.boundingRect(
            with: NSSize(width: width, height: bounds.height * 0.45),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        let height = min(ceil(measurement.height) + 20, bounds.height * 0.45)
        let videoRect = AVMakeRect(aspectRatio: videoSize, insideRect: bounds)
        let sourceTop = videoRect.minY + subtitleTop * videoRect.height
        let y = min(max(sourceTop + 12, videoRect.minY + 12),
                    videoRect.maxY - height - 12)
        let rect = NSRect(x: (bounds.width - width) / 2, y: y,
                          width: width, height: height)
        NSColor.black.withAlphaComponent(0.67).setFill()
        NSBezierPath(roundedRect: rect.insetBy(dx: -10, dy: -6), xRadius: 10, yRadius: 10).fill()
        attributed.draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading])
    }
}
