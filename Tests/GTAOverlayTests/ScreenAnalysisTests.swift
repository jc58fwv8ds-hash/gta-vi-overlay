import XCTest
import AVFoundation
import AppKit
@testable import GTAOverlay

/// Note 0746 screen rules.
final class ScreenAnalysisTests: XCTestCase {
    /// A synthetic frame: dark room, a lit portrait phone screen with a
    /// dark bezel above and below it.
    func testPhoneRectOnSyntheticFrame() {
        let w = ScreenAnalysis.gridWidth, h = ScreenAnalysis.gridHeight
        var bright = [Bool](repeating: false, count: w * h)
        for y in 8..<46 { for x in 40..<60 { bright[y * w + x] = true } }
        let rect = ScreenAnalysis.phoneRect(bright: bright, width: w, height: h)
        XCTAssertNotNil(rect)
        XCTAssertEqual(rect?.minX ?? 0, 40.0 / 96, accuracy: 0.001)
        XCTAssertEqual(rect?.maxY ?? 0, 1 - 8.0 / 54, accuracy: 0.001)
        // A wide bright band (a lit wall or sky) is not a phone.
        var band = [Bool](repeating: false, count: w * h)
        for y in 10..<40 { for x in 0..<96 { band[y * w + x] = true } }
        XCTAssertNil(ScreenAnalysis.phoneRect(bright: band, width: w, height: h))
        // Cut by the frame edge (no bezel below): not taken.
        var cut = [Bool](repeating: false, count: w * h)
        for y in 20..<54 { for x in 40..<60 { cut[y * w + x] = true } }
        XCTAssertNil(ScreenAnalysis.phoneRect(bright: cut, width: w, height: h))
    }

    func testPurple() {
        let w = 96, h = 54
        var purple = [UInt8](); var gray = [UInt8]()
        for _ in 0..<(w * h) { purple += [88, 40, 140, 255]; gray += [60, 60, 66, 255] }
        XCTAssertTrue(ScreenAnalysis.analyze(pixels: purple, width: w, height: h).purple)
        XCTAssertFalse(ScreenAnalysis.analyze(pixels: gray, width: w, height: h).purple)
    }

    func testScreenRules() {
        let phone = CGRect(x: 0.4, y: 0.2, width: 0.2, height: 0.7)
        let blocks = [ScreenOCR.Block(text: "Shirley\nSorry Shirley we'll keep it down.", bounds: CGRect(x: 0.42, y: 0.6, width: 0.15, height: 0.05)),
                      ScreenOCR.Block(text: "So is it a party??? Can I come by??", bounds: CGRect(x: 0.42, y: 0.4, width: 0.15, height: 0.08)),
                      ScreenOCR.Block(text: "SCROLL", bounds: CGRect(x: 0.9, y: 0.1, width: 0.05, height: 0.02)),
                      ScreenOCR.Block(text: "$2,480", bounds: CGRect(x: 0.9, y: 0.95, width: 0.05, height: 0.02))]
        let ruled = AppDelegate.applyScreenRules(blocks, analysis: .init(purple: false, phoneRect: phone))
        XCTAssertTrue(ruled.phone)
        XCTAssertEqual(ruled.blocks.count, 2)
        let store = [ScreenOCR.Block(text: "PlayStation Store", bounds: .zero),
                     ScreenOCR.Block(text: "PSS * Extra", bounds: .zero),
                     ScreenOCR.Block(text: "Lkx Qz", bounds: .zero),
                     ScreenOCR.Block(text: "Download the latest system software to keep playing", bounds: .zero)]
        let system = AppDelegate.applyScreenRules(store, analysis: .init(purple: false, phoneRect: nil))
        XCTAssertTrue(system.system)
        // Since note 1035 A3 "PSS" is read as "PS+", a dictionary entry
        // (PS Plus エクストラ), so that scrap is kept; others still go.
        XCTAssertEqual(system.blocks.map(\.text), ["PSS * Extra", "Download the latest system software to keep playing"])
    }

    /// Real frames: the misuzu phone shot and our own recordings. Prints
    /// the analysis; runs only with GTA_SCREEN_SAMPLES set.
    func testRealFrames() async throws {
        guard ProcessInfo.processInfo.environment["GTA_SCREEN_SAMPLES"] != nil else {
            throw XCTSkip("GTA_SCREEN_SAMPLES not set")
        }
        let ref = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("docs/ref-misuzu-phone-messages.jpg")
        if let image = NSImage(contentsOf: ref)?.cgImage(forProposedRect: nil, context: nil, hints: nil),
           let game = image.cropping(to: CGRect(x: 0, y: 948, width: 1179, height: 662)) {
            print("SAMPLE ref-phone:", ScreenAnalysis.analyze(game))
        }
        let dir = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Application Support/GTAOverlay/recordings")
        for name in ["FreeCapture-2026-11-29-022810.mp4", "FreeCapture-2026-11-29-021935.mp4"] {
            let asset = AVURLAsset(url: dir.appendingPathComponent(name))
            let generator = AVAssetImageGenerator(asset: asset)
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            let duration = try await asset.load(.duration).seconds
            for fraction in [0.1, 0.3, 0.5, 0.7, 0.9] {
                let time = CMTime(seconds: duration * fraction, preferredTimescale: 600)
                guard let image = try? await generator.image(at: time).image else { continue }
                print("SAMPLE \(name) @\(Int(duration * fraction))s:", ScreenAnalysis.analyze(image))
                if let out = ProcessInfo.processInfo.environment["GTA_SCREEN_SAMPLES_DIR"] {
                    let rep = NSBitmapImageRep(cgImage: image)
                    try rep.representation(using: .jpeg, properties: [.compressionFactor: 0.5])?
                        .write(to: URL(fileURLWithPath: out).appendingPathComponent("\(name)-\(Int(fraction * 10)).jpg"))
                }
            }
        }
    }
}
