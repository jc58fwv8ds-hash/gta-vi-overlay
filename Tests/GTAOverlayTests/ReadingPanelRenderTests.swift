import XCTest
import AppKit
@testable import GTAOverlay

/// Note 0108: renders the reading panel off screen (never ordered front)
/// and writes a PNG for a visual check of the left edge and the order.
final class ReadingPanelRenderTests: XCTestCase {
    func testRenderPanel() throws {
        guard let out = ProcessInfo.processInfo.environment["GTA_PANEL_PNG"] else {
            throw XCTSkip("GTA_PANEL_PNG not set")
        }
        let panel = ReadingPanel()
        panel.setBlocks([
            (source: "No problem", translation: "問題ない", bounds: CGRect(x: 0.4, y: 0.30, width: 0.2, height: 0.03)),
            (source: "Her address", translation: "彼女の住所", bounds: CGRect(x: 0.4, y: 0.80, width: 0.2, height: 0.03)),
            (source: "SCROLL", translation: "スクロール", bounds: CGRect(x: 0.1, y: 0.05, width: 0.1, height: 0.03)),
            (source: "Brian business, I'll handle it first.", translation: "ブライアンの仕事、先に片付ける。",
             bounds: CGRect(x: 0.4, y: 0.55, width: 0.3, height: 0.03)),
            (source: "EXIT O", translation: "閉じる", bounds: CGRect(x: 0.8, y: 0.05, width: 0.1, height: 0.03)),
        ])
        let image = try XCTUnwrap(panel.renderContent())
        let rep = try XCTUnwrap(image.representations.first as? NSBitmapImageRep)
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: out))
    }
}
