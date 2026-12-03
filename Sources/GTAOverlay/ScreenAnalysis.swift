import CoreGraphics
import Foundation

/// Cheap whole-frame looks for the reading-mode screen rules (supervisor
/// note 0746). Runs on a 96 x 54 thumbnail with plain arithmetic, no
/// Vision in the app process (Vision stalls are why OCR lives in workers).
enum ScreenAnalysis {
    struct Result: Equatable {
        /// Mostly purple, like the console's settings / store screens.
        var purple: Bool
        /// The in-game phone's lit screen, normalized, Vision-style
        /// (origin bottom-left), when one stands in the frame.
        var phoneRect: CGRect?
    }

    static let gridWidth = 96, gridHeight = 54

    static func analyze(_ image: CGImage) -> Result {
        guard let pixels = thumbnail(image) else { return Result(purple: false, phoneRect: nil) }
        return analyze(pixels: pixels, width: gridWidth, height: gridHeight)
    }

    /// RGBA bytes, top row first.
    static func thumbnail(_ image: CGImage) -> [UInt8]? {
        var data = [UInt8](repeating: 0, count: gridWidth * gridHeight * 4)
        let ok = data.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: gridWidth, height: gridHeight,
                                          bitsPerComponent: 8, bytesPerRow: gridWidth * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: gridWidth, height: gridHeight))
            return true
        }
        return ok ? data : nil
    }

    static func analyze(pixels: [UInt8], width: Int, height: Int) -> Result {
        var purpleCount = 0
        var bright = [Bool](repeating: false, count: width * height)
        for i in 0..<(width * height) {
            let r = Double(pixels[i * 4]) / 255, g = Double(pixels[i * 4 + 1]) / 255, b = Double(pixels[i * 4 + 2]) / 255
            let maxC = max(r, g, b), minC = min(r, g, b)
            let saturation = maxC > 0 ? (maxC - minC) / maxC : 0
            if maxC > 0.12, saturation > 0.22, g == minC, b >= r * 0.75, b > g + 0.06, r > g + 0.03 {
                purpleCount += 1
            }
            let luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
            // 0.6, was 0.68 (note 2352 P0-2: the phone was found once in a
            // whole session; tinted bubbles and the screen glow sit lower).
            bright[i] = luminance > 0.6
        }
        let purple = Double(purpleCount) / Double(width * height) >= 0.45
        return Result(purple: purple, phoneRect: phoneRect(bright: bright, width: width, height: height))
    }

    /// The largest bright region, if it is shaped like a phone screen held
    /// upright: portrait (width/height 0.35-0.75), at least 40 % of the
    /// frame's height, at most 45 % of its width, mostly filled, and with
    /// darker frame (speaker / microphone bezel) above and below it inside
    /// the picture (above it; below, the phone may leave the frame).
    static func phoneRect(bright: [Bool], width: Int, height: Int) -> CGRect? {
        var label = [Int](repeating: -1, count: width * height)
        var best: (count: Int, minX: Int, minY: Int, maxX: Int, maxY: Int)?
        var stack: [Int] = []
        for start in 0..<(width * height) where bright[start] && label[start] < 0 {
            var count = 0, minX = width, minY = height, maxX = 0, maxY = 0
            label[start] = start
            stack.append(start)
            while let index = stack.popLast() {
                count += 1
                let x = index % width, y = index / width
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
                for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                    let nx = x + dx, ny = y + dy
                    guard nx >= 0, nx < width, ny >= 0, ny < height else { continue }
                    let n = ny * width + nx
                    if bright[n], label[n] < 0 { label[n] = start; stack.append(n) }
                }
            }
            if count > (best?.count ?? 0) { best = (count, minX, minY, maxX, maxY) }
        }
        guard let b = best else { return nil }
        let w = b.maxX - b.minX + 1, h = b.maxY - b.minY + 1
        let aspect = Double(w) / Double(h)
        // Relaxed (note 2352 P0-2): 35 % of the height, aspect 0.3-0.8,
        // 45 % filled; the bezel must show above the screen, while the
        // phone may run off the bottom of the picture (held low).
        guard Double(h) >= Double(height) * 0.35, Double(w) <= Double(width) * 0.45,
              (0.3...0.8).contains(aspect),
              Double(b.count) / Double(w * h) >= 0.45,
              b.minY >= 1 else { return nil }
        return CGRect(x: Double(b.minX) / Double(width),
                      y: 1 - Double(b.maxY + 1) / Double(height),
                      width: Double(w) / Double(width),
                      height: Double(h) / Double(height))
    }
}

/// Text cues of the in-game phone (note 2352 P0-2): the image test alone
/// found the phone once in a session. Its control row (SEND / SCROLL /
/// BACK) and list headings only appear there, and its text stands in one
/// narrow column; from those the phone's area is estimated.
enum PhoneCues {
    /// Headings of the phone's message apps: one of these on its own
    /// line is the phone, nothing else in the game uses them.
    static let headings: Set<String> = ["new messages", "messages", "suggested", "contacts", "recent",
                                        "favorites", "conversations", "inbox", "chats"]
    /// The phone's home-screen app names (addendum 3: not found there,
    /// a truck's "BLACK HOLES" was read as 「アホ。」). Addendum 21:
    /// these are also ordinary words on the game's own settings pages
    /// ("Camera" is a settings item), so one stray name proves
    /// nothing — the home screen shows several app labels at once,
    /// so two or more distinct names are required.
    static let appNames: Set<String> = ["notifications", "reminders", "calendar", "camera", "gallery"]

    static func isPhone(_ blocks: [ScreenOCR.Block]) -> Bool {
        let lines = blocks.flatMap { $0.text.components(separatedBy: "\n") }
            .map { line in line.lowercased().split(separator: " ")
                .filter { $0.contains(where: \.isLetter) && $0.count > 1 }.joined(separator: " ") }
        let words = Set(lines.flatMap { $0.split(separator: " ").map(String.init) })
        if lines.contains(where: { headings.contains($0) }) { return true }
        if Set(lines.filter { appNames.contains($0) }).count >= 2 { return true }
        return words.contains("send") && (words.contains("scroll") || words.contains("back"))
    }

    /// The column the phone's text stands in: the blocks around the median
    /// centre, without the control row, as one rectangle (at most 45 % of
    /// the width), or nil.
    static func estimatedRect(_ blocks: [ScreenOCR.Block]) -> CGRect? {
        let content = blocks.filter { block in
            let key = block.text.lowercased().filter { $0.isLetter || $0 == " " }
                .split(separator: " ").joined(separator: " ")
            return !AppDelegate.navigationLabels.contains(key) && !key.isEmpty
                && !["scroll", "send", "back"].contains(where: { key == $0 || key.hasPrefix($0 + " ") })
        }
        guard content.count >= 2 else { return nil }
        let centres = content.map(\.bounds.midX).sorted()
        let median = centres[centres.count / 2]
        let column = content.filter { abs($0.bounds.midX - median) <= 0.16 }
        guard column.count >= 2 else { return nil }
        let union = column.dropFirst().reduce(column[0].bounds) { $0.union($1.bounds) }.insetBy(dx: -0.02, dy: -0.02)
        guard union.width <= 0.45 else { return nil }
        return union.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
    }
}
