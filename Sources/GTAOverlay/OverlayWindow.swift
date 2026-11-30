import AppKit
import AVFoundation

/// Set by the app delegate from the preview window's occlusion state
/// (addendum 8): while the preview is fully covered by other apps, the
/// overlays must not draw over them — the phone plates were found
/// floating over the control window and the chat app while the phone
/// itself showed nothing. The delegate re-aligns (and unsuppresses)
/// when the preview becomes visible again; the next show cycle then
/// draws as usual.
enum OverlaySuppression {
    static var suppressed = false
}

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
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        contentView = translationView
        orderFrontRegardless()
    }

    func show(_ translation: String, above subtitleTop: CGFloat = 0.16,
              videoSize: CGSize = CGSize(width: 16, height: 9)) {
        guard !OverlaySuppression.suppressed else { return }
        translationView.translation = translation
        translationView.subtitleTop = subtitleTop
        translationView.videoSize = videoSize
        translationView.needsDisplay = true
        // A display must be visible: if the window was ordered
        // out somewhere, front it again instead of drawing the
        // translation into an invisible window (the subtitles
        // "died" this way on 2026-11-28 (Sat)).
        if !isVisible { orderFrontRegardless() }
    }

    func clear() { show("") }

    /// Follows the English subtitle's current top (addendum 7): when the
    /// English grows from one line to two, the plate moves up at once
    /// instead of covering it until the next translation arrives.
    func setSubtitleTop(_ top: CGFloat) {
        guard abs(top - translationView.subtitleTop) > 0.002 else { return }
        translationView.subtitleTop = top
        if !translationView.translation.isEmpty { translationView.needsDisplay = true }
    }

    /// The plate's bottom edge above an English subtitle whose top is at
    /// `subtitleTop` (normalized from the bottom), in a picture `height`
    /// high: zero overlap, plus a margin (addendum 7, item 1).
    static func plateBottom(subtitleTop: CGFloat, height: CGFloat) -> CGFloat {
        subtitleTop * height + 8 * (height / 1080) + height * 0.012
    }

    /// Renders the overlay exactly as drawn on screen (transparent card and
    /// text), for the snapshot feature.
    func snapshotImage() -> NSImage? {
        let bounds = translationView.bounds
        guard bounds.width > 0, bounds.height > 0,
              let rep = translationView.bitmapImageRepForCachingDisplay(in: bounds)
        else { return nil }
        translationView.cacheDisplay(in: bounds, to: rep)
        let image = NSImage(size: bounds.size)
        image.addRepresentation(rep)
        return image
    }
}

private final class TranslationView: NSView {
    var translation = ""
    var subtitleTop: CGFloat = 0.16
    var videoSize = CGSize(width: 16, height: 9)
    override var isFlipped: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        guard !translation.isEmpty else { return }
        let maxWidth = bounds.width * 0.78
        // Size setting (note 1035 B7) on top of the window-relative size.
        let font = NSFont.systemFont(ofSize: max(18, min(26, bounds.width / 45)) * DisplaySettings.subtitleScale,
                                     weight: .semibold)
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
            with: NSSize(width: maxWidth, height: bounds.height * 0.45),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        let width = min(maxWidth, ceil(measurement.width) + 20)
        let height = min(ceil(measurement.height) + 20, bounds.height * 0.45)
        let videoRect = AVMakeRect(aspectRatio: videoSize, insideRect: bounds)
        let sourceTop = videoRect.minY + subtitleTop * videoRect.height
        // The plate's lower edge sat about 2 pt above the OCR'd top of
        // the English line, and the English showed through its edge
        // (supervisor note 2330, frames of the 23:20 recording). An extra
        // 1.2 % of the video height keeps the two apart.
        // Addendum 7 (the reference's own rule): the plate sits right above
        // the English, never on it, and a longer translation grows upward.
        let bottom = videoRect.minY + OverlayWindow.plateBottom(subtitleTop: subtitleTop, height: videoRect.height)
        let y = min(max(bottom + 6, videoRect.minY + 8), videoRect.maxY - height - 8)
        _ = sourceTop
        let rect = NSRect(x: (bounds.width - width) / 2, y: y,
                          width: width, height: height)
        NSColor.black.withAlphaComponent(0.67).setFill()
        NSBezierPath(roundedRect: rect.insetBy(dx: -10, dy: -6), xRadius: 10, yRadius: 10).fill()
        attributed.draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading])
    }
}
