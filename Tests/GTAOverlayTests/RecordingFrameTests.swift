import XCTest
import AVFoundation
import AppKit
@testable import GTAOverlay

/// Pulls frames from a recording for inspection (note 0022): GTA_FRAMES_VIDEO
/// (path), GTA_FRAMES_AT (comma-separated seconds), GTA_FRAMES_OUT (folder).
/// Also prints the phone analysis of each frame.
final class RecordingFrameTests: XCTestCase {
    func testExtractFrames() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let video = env["GTA_FRAMES_VIDEO"], let at = env["GTA_FRAMES_AT"], let out = env["GTA_FRAMES_OUT"] else {
            throw XCTSkip("GTA_FRAMES_* not set")
        }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: URL(fileURLWithPath: video)))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        for seconds in at.split(separator: ",").compactMap({ Double($0) }) {
            guard let image = try? await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image else { continue }
            print("FRAME \(seconds): \(ScreenAnalysis.analyze(image))")
            let rep = NSBitmapImageRep(cgImage: image)
            try rep.representation(using: .jpeg, properties: [.compressionFactor: 0.6])?
                .write(to: URL(fileURLWithPath: out).appendingPathComponent(String(format: "f%05.1f.jpg", seconds)))
        }
    }

    /// Calibrates PlateTracker on recording frames: GTA_TRACK_VIDEO,
    /// GTA_TRACK_REF (seconds), GTA_TRACK_AT (seconds list), GTA_TRACK_REGION "x,y,w,h".
    func testTrackerOnRecording() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let video = env["GTA_TRACK_VIDEO"], let ref = env["GTA_TRACK_REF"].flatMap(Double.init),
              let at = env["GTA_TRACK_AT"], let regionText = env["GTA_TRACK_REGION"] else { throw XCTSkip("GTA_TRACK_* not set") }
        let r = regionText.split(separator: ",").compactMap { Double($0) }
        let region = CGRect(x: r[0], y: r[1], width: r[2], height: r[3])
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: URL(fileURLWithPath: video)))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let refImage = try await generator.image(at: CMTime(seconds: ref, preferredTimescale: 600)).image
        let refGray = try XCTUnwrap(PlateTracker.gray(refImage))
        for seconds in at.split(separator: ",").compactMap({ Double($0) }) {
            let image = try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
            let start = Date()
            let m = PlateTracker.match(reference: refGray, current: try XCTUnwrap(PlateTracker.gray(image)), region: region)
            print(String(format: "TRACK %.1f: dx %.3f dy %.3f mad %.1f (%.1f ms)", seconds, m.dx, m.dy, m.mad,
                         Date().timeIntervalSince(start) * 1000))
        }
    }

    /// The real pipeline on a recorded phone frame: OCR (in process), the
    /// screen rules, anchored plates, then tracking to a later frame and
    /// drawing there. GTA_TRACK_VIDEO, GTA_TRACK_REF, GTA_TRACK_LATER, GTA_FRAMES_OUT.
    func testPhonePlatesOnRecording() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let video = env["GTA_TRACK_VIDEO"], let ref = env["GTA_TRACK_REF"].flatMap(Double.init),
              let later = env["GTA_TRACK_LATER"].flatMap(Double.init), let out = env["GTA_FRAMES_OUT"] else {
            throw XCTSkip("GTA_TRACK_* not set")
        }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: URL(fileURLWithPath: video)))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let first = try await generator.image(at: CMTime(seconds: ref, preferredTimescale: 600)).image
        let second = try await generator.image(at: CMTime(seconds: later, preferredTimescale: 600)).image
        let raw = try ScreenOCR().recognizeBlocks(first)
        let screen = AppDelegate.screenRulesThenJoin(raw, analysis: ScreenAnalysis.analyze(first))
        let blocks = AppDelegate.readableBlocks(screen.blocks, phone: screen.phone)
        print("PHONE \(screen.phone) rect \(String(describing: screen.phoneRect))")
        for b in blocks { print("BLOCK \(b.text.replacingOccurrences(of: "\n", with: " / ")) @ \(b.bounds)") }
        let inputs = blocks.map { CoverPlates.Input(source: $0.text, text: "訳：" + String($0.text.prefix(14)), bounds: $0.bounds) }
        let laid = CoverPlates.layout(inputs, scale: 1)
        let ref0 = try XCTUnwrap(PlateTracker.gray(first)), cur = try XCTUnwrap(PlateTracker.gray(second))
        let region = laid.plates.dropFirst().reduce(laid.plates[0].rect) { $0.union($1.rect) }
        let m = PlateTracker.match(reference: ref0, current: cur, region: region)
        print("PLATES \(laid.plates.count) skipped \(laid.skipped.count) track \(m)")
        for (name, image, offset) in [("ref", first, CGPoint.zero), ("later", second, CGPoint(x: m.dx, y: m.dy))] {
            let canvas = try XCTUnwrap(CaptureSource.renderCanvas(width: image.width, height: image.height) {
                NSGraphicsContext.current?.cgContext.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
                PhonePlates.draw(laid.plates.map { $0.shifted(offset) },
                                 in: CGRect(x: 0, y: 0, width: image.width, height: image.height), scale: 1)
            })
            try XCTUnwrap(NSBitmapImageRep(ciImage: canvas).representation(using: .jpeg, properties: [.compressionFactor: 0.6]))
                .write(to: URL(fileURLWithPath: out).appendingPathComponent("plates-\(name).jpg"))
        }
    }

    /// OCR of a recorded frame: the app's path (1280 wide) and full
    /// resolution, for prompts that go missing. GTA_OCR_VIDEO, GTA_OCR_AT.
    func testOCROnRecordingFrame() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let video = env["GTA_OCR_VIDEO"], let at = env["GTA_OCR_AT"] else { throw XCTSkip("GTA_OCR_* not set") }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: URL(fileURLWithPath: video)))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        for seconds in at.split(separator: ",").compactMap({ Double($0) }) {
            let image = try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
            let blocks = try ScreenOCR().recognizeBlocks(image)
            let side = env["GTA_OCR_ALL"] != nil ? 0.0 : 0.5
            print("OCR \(seconds) app: " + blocks.filter { $0.bounds.minX >= side }.map { "\($0.text.replacingOccurrences(of: "\n", with: "/"))@(\(String(format: "%.3f,%.3f-%.3f", $0.bounds.minX, $0.bounds.minY, $0.bounds.maxY)))" }.joined(separator: " | "))
            if let out = env["GTA_FRAMES_OUT"] {
                try NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.6])?
                    .write(to: URL(fileURLWithPath: out).appendingPathComponent(String(format: "ocr%05.1f.jpg", seconds)))
            }
        }
    }

    /// Addenda 5-6 on a recording: per frame, gameplay or not, phone or not,
    /// and the phone's messages as the reading path would see them.
    /// GTA_SCREENS_VIDEO, GTA_SCREENS_AT.
    func testScreensOnRecording() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let video = env["GTA_SCREENS_VIDEO"], let at = env["GTA_SCREENS_AT"] else { throw XCTSkip("GTA_SCREENS_* not set") }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: URL(fileURLWithPath: video)))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        for seconds in at.split(separator: ",").compactMap({ Double($0) }) {
            let image = try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
            let raw = try ScreenOCR().recognizeBlocks(image)
            let screen = AppDelegate.screenRulesThenJoin(raw, analysis: ScreenAnalysis.analyze(image))
            let gameplay = !screen.phone && AppDelegate.isGameplayScreen(screen.blocks)
            print("SCREEN \(seconds): phone \(screen.phone) gameplay \(gameplay)")
            if screen.phone {
                for b in AppDelegate.readableBlocks(screen.blocks, phone: true) {
                    print("  MSG \(ReadingTranslationCache.key(b.text))")
                }
            } else {
                print("  LINES " + raw.map { $0.text.replacingOccurrences(of: "\n", with: "/") }.joined(separator: " | "))
            }
        }
    }

    /// Addendum 6: messages of later frames mapped onto those remembered from
    /// the first one (GTA_SCREENS_VIDEO, GTA_SCREENS_AT; first time = memory).
    func testPhoneMemoryOnRecording() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let video = env["GTA_SCREENS_VIDEO"], let at = env["GTA_SCREENS_AT"] else { throw XCTSkip("GTA_SCREENS_* not set") }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: URL(fileURLWithPath: video)))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        var memory: [String] = []
        for seconds in at.split(separator: ",").compactMap({ Double($0) }) {
            let image = try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
            let screen = AppDelegate.screenRulesThenJoin(try ScreenOCR().recognizeBlocks(image), analysis: ScreenAnalysis.analyze(image))
            guard screen.phone else { print("MEM \(seconds): no phone"); continue }
            let messages = AppDelegate.readableBlocks(screen.blocks, phone: true)
            var mapped: [String] = []
            for m in messages {
                if let key = AppDelegate.matchMemoryKey(m.text, in: memory) { mapped.append("= " + key) }
                else { let k = ReadingTranslationCache.key(m.text); memory.append(k); mapped.append("NEW " + k) }
            }
            print("MEM \(seconds): " + mapped.joined(separator: " | "))
        }
    }

    /// Addendum 7 item 1: the burned plate above the English subtitle on a
    /// recorded frame. GTA_PLATE_VIDEO, GTA_PLATE_AT, GTA_FRAMES_OUT.
    func testSubtitlePlateAboveEnglish() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let video = env["GTA_PLATE_VIDEO"], let at = env["GTA_PLATE_AT"].flatMap(Double.init),
              let out = env["GTA_FRAMES_OUT"] else { throw XCTSkip("GTA_PLATE_* not set") }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: URL(fileURLWithPath: video)))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let image = try await generator.image(at: CMTime(seconds: at, preferredTimescale: 600)).image
        let result = try SubtitleOCR().recognize(image)
        print("SUB '\(result.text)' top \(result.top)")
        for (name, text) in [("one", "バート：マジで？"), ("two", "ジェイソン：わかった。レジの中身を全部出せ。\nそれから車のキーもだ、急げ。")] {
            let plate = try XCTUnwrap(CaptureSource.renderSubtitlePlate(text: text, frameWidth: image.width,
                                                                       frameHeight: image.height, subtitleTop: result.top))
            let composed = plate.composited(over: CIImage(cgImage: image))
            try XCTUnwrap(NSBitmapImageRep(ciImage: composed).representation(using: .jpeg, properties: [.compressionFactor: 0.6]))
                .write(to: URL(fileURLWithPath: out).appendingPathComponent("plate-\(name).jpg"))
            // The plate's lowest opaque row must be above the English's top.
            let rep = NSBitmapImageRep(ciImage: plate)
            var lowest = image.height
            for y in stride(from: image.height - 1, through: 0, by: -1) {   // rows from the bottom
                if (0..<image.width).contains(where: { x in (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.1 }) { lowest = image.height - 1 - y; break }
            }
            print("PLATE \(name): bottom \(lowest)px from the bottom, English top \(Int(result.top * CGFloat(image.height)))px")
            XCTAssertGreaterThan(CGFloat(lowest), result.top * CGFloat(image.height))
        }
    }
}
