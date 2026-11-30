import AppKit
import AVFoundation

/// In-place reading-mode display: each translated block is drawn as a
/// small chip right next to its source text on the video itself, so a
/// menu or shop screen can be read without looking away to the side
/// panel. The panel still lists everything; this window is the
/// at-a-glance layer over the preview. Transparent and click-through,
/// like the subtitle overlay, and kept aligned to the preview by the
/// app delegate.
final class ReadingOverlayWindow: NSPanel {
    private let labelsView = ReadingLabelsView()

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
        contentView = labelsView
    }

    /// Shows one chip per block whose translation differs from its
    /// source. Bounds are normalized Vision coordinates (y up), the
    /// same space ScreenOCR returns.
    /// `obstacles`: every text block on the screen when the caller has
    /// them (the instruction chips only carried their own candidates, so
    /// a prompt chip could be drawn over other English on screen —
    /// note 0108). Defaults to the blocks being shown.
    // Phone plates (addendum 2026-12-01) mirrored for the recorder.
    private static let platesLock = NSLock()
    private static var mirroredPlates: [PhonePlates.Plate] = []
    private static var mirroredOffset = CGPoint.zero
    static func platesForRecording() -> [PhonePlates.Plate] {
        platesLock.lock(); defer { platesLock.unlock() }
        return mirroredPlates.map { $0.shifted(mirroredOffset) }
    }

    /// Moves the plates with what they cover (PlateTracker), normalized.
    func setPlateOffset(_ offset: CGPoint) {
        guard offset != labelsView.plateOffset else { return }
        labelsView.plateOffset = offset
        labelsView.needsDisplay = true
        Self.platesLock.lock(); Self.mirroredOffset = offset; Self.platesLock.unlock()
    }
    private static func setPlates(_ plates: [PhonePlates.Plate]) {
        platesLock.lock(); mirroredPlates = plates; platesLock.unlock()
    }

    static func isNearForTest(_ chip: NSRect, _ block: NSRect, _ video: NSRect) -> Bool {
        ReadingLabelsView.isNear(chip, block, video)
    }

    /// Translations over the phone screen; replaces any chips.
    func showPlates(_ plates: [PhonePlates.Plate], videoSize: CGSize) {
        guard !OverlaySuppression.suppressed else { return }
        labelsView.items = []
        labelsView.plates = plates
        labelsView.plateOffset = .zero
        Self.platesLock.lock(); Self.mirroredOffset = .zero; Self.platesLock.unlock()
        labelsView.videoSize = videoSize
        labelsView.needsDisplay = true
        Self.setPlates(plates)
        orderFrontRegardless()
    }

    override func orderOut(_ sender: Any?) {
        super.orderOut(sender)
        Self.setPlates([])
    }

    func show(blocks: [(source: String, translation: String, bounds: CGRect)],
              videoSize: CGSize, obstacles: [CGRect]? = nil) {
        guard !OverlaySuppression.suppressed else { return }
        labelsView.plates = []
        Self.setPlates([])
        labelsView.items = blocks.compactMap { block in
            let translation = block.translation.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !translation.isEmpty, translation != block.source else { return nil }
            return (bounds: block.bounds, translation: translation, source: block.source)
        }
        labelsView.videoSize = videoSize
        labelsView.obstacleBounds = (obstacles ?? []) + blocks.map(\.bounds)
        labelsView.needsDisplay = true
        orderFrontRegardless()
    }

    /// Renders the chips exactly as drawn on screen, for the snapshot
    /// feature (same approach as the subtitle overlay).
    func snapshotImage() -> NSImage? {
        let bounds = labelsView.bounds
        guard bounds.width > 0, bounds.height > 0,
              let rep = labelsView.bitmapImageRepForCachingDisplay(in: bounds)
        else { return nil }
        labelsView.cacheDisplay(in: bounds, to: rep)
        let image = NSImage(size: bounds.size)
        image.addRepresentation(rep)
        return image
    }
}

final class ReadingLabelsView: NSView {
    var items: [(bounds: CGRect, translation: String, source: String)] = []
    /// P1 (placement research 2026-11-28, adopted 21:5x): where each
    /// chip was last drawn, in video-normalized coordinates, keyed by
    /// its source text and quantized block centre. A chip whose spot
    /// is still free is drawn there again instead of being placed
    /// from scratch, so chips do not jump between redraws when other
    /// chips or obstacles shift slightly (dynamic map labelling's
    /// "no flicker, no jump" requirement; Been et al. 2006).
    private var remembered: [String: (rect: CGRect, wrap: CGFloat, translation: String, seenAt: Date)] = [:]

    private static func placementKey(source: String, bounds: CGRect) -> String {
        let cx = Int((bounds.midX * 20).rounded()), cy = Int((bounds.midY * 20).rounded())
        return "\(source)@\(cx),\(cy)"
    }

    /// P2: a paragraph — a multi-line block, or five or more words
    /// ending a sentence — is placed directly below its source first,
    /// so card text stays on its card (user report 2026-11-28 (Sat)
    /// 19:10: the bodega description chip floated off to the right).
    private static func isParagraph(_ source: String) -> Bool {
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.contains("\n") { return true }
        let words = trimmed.split(separator: " ").count
        guard let last = trimmed.last else { return false }
        return words >= 5 && ".!?…".contains(last)
    }
    /// A chip touches its source text: at most 1.5 % of the picture's
    /// width (and 8 pt) away (note 2352 P0-4).
    static func isNear(_ chip: NSRect, _ block: NSRect, _ video: NSRect) -> Bool {
        let dx = max(0, max(block.minX - chip.maxX, chip.minX - block.maxX))
        let dy = max(0, max(block.minY - chip.maxY, chip.minY - block.maxY))
        return max(dx, dy) <= max(8, video.width * 0.015)
    }

    /// Bounds of every OCR block on the screen, translated or not:
    /// chips must not cover any of this text.
    var obstacleBounds: [CGRect] = []
    var videoSize = CGSize(width: 16, height: 9)
    var plates: [PhonePlates.Plate] = []
    var plateOffset = CGPoint.zero
    override var isFlipped: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        if !plates.isEmpty {
            PhonePlates.draw(plates.map { $0.shifted(plateOffset) },
                             in: AVMakeRect(aspectRatio: videoSize, insideRect: bounds))
            return
        }
        guard !items.isEmpty else { return }
        let videoRect = AVMakeRect(aspectRatio: videoSize, insideRect: bounds)
        guard videoRect.width > 0, videoRect.height > 0 else { return }
        // +0.5 pt over the original scale (user request 2026-11-28:
        // the chips read slightly small at TV distance).
        let font = NSFont.systemFont(ofSize: max(12, min(16.5, bounds.width / 78 + 0.5)) * DisplaySettings.readingScale,
                                     weight: .medium)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font, .foregroundColor: NSColor.white, .paragraphStyle: paragraph
        ]
        // Every OCR block on the screen is an obstacle: a chip may
        // sit beside its own text, never over anyone's text.
        let obstacleRects = obstacleBounds.map { b in
            NSRect(x: videoRect.minX + b.minX * videoRect.width,
                   y: videoRect.minY + b.minY * videoRect.height,
                   width: b.width * videoRect.width,
                   height: b.height * videoRect.height)
        }
        var placed: [NSRect] = []
        let now = Date()
        var drawnKeys: [String: (rect: CGRect, wrap: CGFloat, translation: String, seenAt: Date)] = [:]
        for item in items {
            // Vision and NSView both grow y upward, so the normalized
            // block maps straight into the letterboxed video rect.
            let blockRect = NSRect(
                x: videoRect.minX + item.bounds.minX * videoRect.width,
                y: videoRect.minY + item.bounds.minY * videoRect.height,
                width: item.bounds.width * videoRect.width,
                height: item.bounds.height * videoRect.height)
            let baseWrapWidth = min(max(blockRect.width * 1.7, 110), videoRect.width * 0.52)
            // A wide chip beside a dense column (the in-game
            // phone) clamps back over the very text it must not
            // cover and is dropped whole; a narrower, taller
            // chip often fits the free space beside the column
            // instead. Placement below tries the standard width
            // first, then this narrower one, before giving up
            // on the chip (the panel still lists every line).
            let attributed = NSAttributedString(string: item.translation, attributes: attributes)
            // The source block itself stays in the obstacle set.
            // The beside/below/above candidates never intersect
            // it by construction, but CLAMPING a candidate back
            // into the frame can push the chip onto its own
            // text — and with the block filtered out of the
            // check, that placement passed and the chip covered
            // the very line it translated (user photo,
            // 2026-11-28 (Sat) 18:42: a chip laid over the
            // helmet prompt's first line). Including it only
            // rejects those clamped placements.
            let others = obstacleRects
            func overlapArea(_ rect: NSRect) -> CGFloat {
                var area: CGFloat = 0
                for obstacle in others + placed {
                    let hit = rect.intersection(obstacle)
                    if !hit.isNull { area += hit.width * hit.height }
                }
                return area
            }
            // Placement (user rule, 2026-11-28 (Sat)): beside the
            // source text when a spot beside it is free, otherwise
            // below it, then above it — and never over other UI
            // text or an already-placed chip. Candidates are tried
            // in that order and clamped into the frame; the first
            // one clear of every obstacle wins. When none is fully
            // clear the chip is NOT drawn at all: the old
            // least-overlap fallback deliberately stacked chips
            // over text in dense menus, which is exactly what the
            // user photographed and rejected (2026-11-28 (Sat)
            // 16:17). The side panel still lists every line. The
            // one concession to dense screens is width: the whole
            // placement is retried once at a narrower wrap before
            // the chip is given up (see baseWrapWidth above).
            var chosen: NSRect?
            var chosenWrapWidth = baseWrapWidth
            let key = Self.placementKey(source: item.source, bounds: item.bounds)
            if let previous = remembered[key], previous.translation == item.translation {
                let rect = NSRect(x: videoRect.minX + previous.rect.minX * videoRect.width,
                                  y: videoRect.minY + previous.rect.minY * videoRect.height,
                                  width: previous.rect.width * videoRect.width,
                                  height: previous.rect.height * videoRect.height)
                if videoRect.contains(rect), overlapArea(rect) <= 0, Self.isNear(rect, blockRect, videoRect) {
                    chosen = rect
                    chosenWrapWidth = previous.wrap * videoRect.width
                }
            }
            let paragraph = Self.isParagraph(item.source)
            for wrapWidth in [baseWrapWidth, baseWrapWidth * 0.62] where chosen == nil {
                let measured = attributed.boundingRect(
                    with: NSSize(width: wrapWidth, height: videoRect.height * 0.4),
                    options: [.usesLineFragmentOrigin, .usesFontLeading])
                let chip = NSSize(width: ceil(measured.width) + 14,
                                  height: ceil(measured.height) + 8)
                let right = NSPoint(x: blockRect.maxX + 6, y: blockRect.midY - chip.height / 2)
                let left = NSPoint(x: blockRect.minX - chip.width - 6,
                                   y: blockRect.midY - chip.height / 2)
                let below = NSPoint(x: blockRect.minX, y: blockRect.minY - chip.height - 3)
                let above = NSPoint(x: blockRect.minX, y: blockRect.maxY + 3)
                let candidates: [NSPoint] = paragraph
                    ? [below, right, left, above]
                    : [right, left, below, above]
                for candidate in candidates {
                    var rect = NSRect(origin: candidate, size: chip)
                    rect.origin.x = min(max(rect.origin.x, videoRect.minX + 2),
                                        videoRect.maxX - chip.width - 2)
                    rect.origin.y = min(max(rect.origin.y, videoRect.minY + 2),
                                        videoRect.maxY - chip.height - 2)
                    // Note 2352 P0-4: a chip pushed back into the frame by
                    // more than a few points is no longer beside its text
                    // (the photos showed chips far from their lines); it is
                    // not drawn, and the panel lists the line.
                    let shift = hypot(rect.origin.x - candidate.x, rect.origin.y - candidate.y)
                    if shift > 6 { continue }
                    if overlapArea(rect) <= 0, Self.isNear(rect, blockRect, videoRect) {
                        chosen = rect
                        chosenWrapWidth = wrapWidth
                        break
                    }
                }
                if chosen != nil { break }
            }
            guard let chipRect = chosen else { continue }
            placed.append(chipRect)
            drawnKeys[key] = (rect: CGRect(x: (chipRect.minX - videoRect.minX) / videoRect.width,
                                           y: (chipRect.minY - videoRect.minY) / videoRect.height,
                                           width: chipRect.width / videoRect.width,
                                           height: chipRect.height / videoRect.height),
                              wrap: chosenWrapWidth / videoRect.width,
                              translation: item.translation, seenAt: now)
            NSColor.black.withAlphaComponent(0.85).setFill()
            NSBezierPath(roundedRect: chipRect, xRadius: 6, yRadius: 6).fill()
            attributed.draw(with: NSRect(x: chipRect.minX + 7, y: chipRect.minY + 4,
                                         width: chosenWrapWidth, height: chipRect.height),
                            options: [.usesLineFragmentOrigin, .usesFontLeading])
        }
        // Keep what was drawn now; forget spots unused for a minute.
        remembered = remembered.filter { now.timeIntervalSince($0.value.seenAt) < 60 }
        for (key, value) in drawnKeys { remembered[key] = value }
    }
}
