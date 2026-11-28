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
            bright[i] = luminance > 0.68
        }
        let purple = Double(purpleCount) / Double(width * height) >= 0.45
        return Result(purple: purple, phoneRect: phoneRect(bright: bright, width: width, height: height))
    }

    /// The largest bright region, if it is shaped like a phone screen held
    /// upright: portrait (width/height 0.35-0.75), at least 40 % of the
    /// frame's height, at most 45 % of its width, mostly filled, and with
    /// darker frame (speaker / microphone bezel) above and below it inside
    /// the picture.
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
        guard Double(h) >= Double(height) * 0.4, Double(w) <= Double(width) * 0.45,
              (0.35...0.75).contains(aspect),
              Double(b.count) / Double(w * h) >= 0.5,
              b.minY >= 1, b.maxY <= height - 2 else { return nil }
        return CGRect(x: Double(b.minX) / Double(width),
                      y: 1 - Double(b.maxY + 1) / Double(height),
                      width: Double(w) / Double(width),
                      height: Double(h) / Double(height))
    }
}
