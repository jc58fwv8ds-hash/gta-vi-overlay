import XCTest
import CoreImage
import AppKit
@testable import GTAOverlay

/// Note 0140: renders the burned-in reading panel over a plain 1080p frame
/// and writes a PNG for a visual check. Runs only with GTA_BURN_PNG set.
final class PanelBurnInRenderTests: XCTestCase {
    func testRenderBurnedPanel() throws {
        guard let out = ProcessInfo.processInfo.environment["GTA_BURN_PNG"] else {
            throw XCTSkip("GTA_BURN_PNG not set")
        }
        var blocks: [(translation: String, source: String)] = [
            ("モーニング・グローリー", "MORNING GLORY"),
            ("デンスになる / もっとデンスに / スーパーデンスの達成 / 周りもデンスに。",
             "Getting DENSE / Growing DENSER / Achieving SUPERDENSITY / Inspiring DENSITY in others."),
            ("ノーラン・クロケットが朝のトレーニングで君を鍛える", "Nolan Crockett jacks you with his early workout"),
        ]
        for index in 0..<30 { blocks.append(("行 \(index)", "Line \(index)")) }
        let book = ProcessInfo.processInfo.environment["GTA_BURN_BOOK"] == "1"
        let panel = try XCTUnwrap(CaptureSource.renderReadingPanel(blocks, frameWidth: 1920, frameHeight: 1080,
                                                                   book: book))
        let frame = CIImage(color: CIColor(red: 0.3, green: 0.4, blue: 0.5))
            .cropped(to: CGRect(x: 0, y: 0, width: 1920, height: 1080))
        let plate = try XCTUnwrap(CaptureSource.renderSubtitlePlate(
            text: "ジェイソン：わかった。レジの中身を全部出せ。", frameWidth: 1920, frameHeight: 1080))
        let composed = plate.composited(over: panel.composited(over: frame))
        let rep = NSBitmapImageRep(ciImage: composed)
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: out))
    }
}
