import CoreGraphics
import Foundation

/// Keeps plates on what they translate (supervisor addendum 3, 00:22):
/// the phone is held in hand and moves while its text is translated, so
/// plates laid out on the OCR frame drifted off their bubbles; and plates
/// stayed on the road 23 s after the phone was put away. The region under
/// the plates in the OCR frame is matched against the latest frame on a
/// 192 x 108 grey thumbnail: the best shift moves the plates with it, and
/// when nothing matches (the phone went away, the menu closed) the plates
/// go at once.
enum PlateTracker {
    static let width = 192, height = 108

    static func gray(_ image: CGImage) -> [UInt8]? {
        var pixels = [UInt8](repeating: 0, count: width * height)
        let ok = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width,
                                          space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .low
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return ok ? pixels : nil
    }

    struct Match: Equatable {
        /// Shift of the content, normalized (Vision-style: +y is up).
        let dx: Double, dy: Double
        /// Mean absolute grey difference at that shift (0-255).
        let mad: Double
    }

    /// Mismatch above this means the content under the plates is gone.
    static var goneThreshold: Double = 30

    static func match(reference: [UInt8], current: [UInt8], region: CGRect,
                      maxShift: Double = 0.15) -> Match {
        let W = width, H = height
        let x0 = max(0, Int(region.minX * Double(W))), x1 = min(W, Int(ceil(region.maxX * Double(W))))
        let y0 = max(0, Int((1 - region.maxY) * Double(H))), y1 = min(H, Int(ceil((1 - region.minY) * Double(H))))
        guard x1 - x0 >= 4, y1 - y0 >= 4 else { return Match(dx: 0, dy: 0, mad: 255) }
        let sx = Int(maxShift * Double(W)), sy = Int(maxShift * Double(H))
        func mad(_ dx: Int, _ dy: Int, step: Int) -> Double {
            var total = 0, count = 0
            var y = y0
            while y < y1 {
                let cy = y + dy
                if cy >= 0, cy < H {
                    var x = x0
                    while x < x1 {
                        let cx = x + dx
                        if cx >= 0, cx < W {
                            total += abs(Int(reference[y * W + x]) - Int(current[cy * W + cx]))
                            count += 1
                        }
                        x += step
                    }
                }
                y += step
            }
            return count < 8 ? 255 : Double(total) / Double(count)
        }
        var best = (dx: 0, dy: 0, value: mad(0, 0, step: 2))
        var dy = -sy
        while dy <= sy {
            var dx = -sx
            while dx <= sx {
                let value = mad(dx, dy, step: 2)
                if value < best.value { best = (dx, dy, value) }
                dx += 2
            }
            dy += 2
        }
        var refined = (dx: best.dx, dy: best.dy, value: mad(best.dx, best.dy, step: 1))
        for ddy in -1...1 { for ddx in -1...1 {
            let value = mad(best.dx + ddx, best.dy + ddy, step: 1)
            if value < refined.value { refined = (best.dx + ddx, best.dy + ddy, value) }
        } }
        // Pixel rows grow downward; Vision's y grows upward.
        return Match(dx: Double(refined.dx) / Double(W), dy: -Double(refined.dy) / Double(H), mad: refined.value)
    }
}
