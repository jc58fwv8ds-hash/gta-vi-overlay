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
        // Note 2352 P0-2: a phone held low may leave the bottom of the
        // picture (taken); one cut at the top (no bezel above) is not.
        var cut = [Bool](repeating: false, count: w * h)
        for y in 20..<54 { for x in 40..<60 { cut[y * w + x] = true } }
        XCTAssertNotNil(ScreenAnalysis.phoneRect(bright: cut, width: w, height: h))
        var top = [Bool](repeating: false, count: w * h)
        for y in 0..<30 { for x in 40..<60 { top[y * w + x] = true } }
        XCTAssertNil(ScreenAnalysis.phoneRect(bright: top, width: w, height: h))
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
        XCTAssertNotNil(ruled.phoneRect)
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

    /// Note 2352 P0-2 / addendum 2026-12-01: the phone from its text, its
    /// blocks made ready, and plates on its screen.
    func testPhoneTextCuesBlocksAndPlates() {
        // The 14:46 Cal conversation, as the OCR gave it.
        let blocks = [
            ScreenOCR.Block(text: "Casa De Duval", bounds: CGRect(x: 0.40, y: 0.86, width: 0.12, height: 0.03)),
            ScreenOCR.Block(text: "Beers in your fridge and me", bounds: CGRect(x: 0.38, y: 0.70, width: 0.18, height: 0.03)),
            ScreenOCR.Block(text: "in your pad.", bounds: CGRect(x: 0.38, y: 0.665, width: 0.08, height: 0.03)),
            ScreenOCR.Block(text: "Don't clog the toilet", bounds: CGRect(x: 0.45, y: 0.55, width: 0.14, height: 0.03)),
            ScreenOCR.Block(text: "SCROLL B", bounds: CGRect(x: 0.90, y: 0.10, width: 0.05, height: 0.02)),
            ScreenOCR.Block(text: "SEND ×", bounds: CGRect(x: 0.90, y: 0.07, width: 0.05, height: 0.02)),
            ScreenOCR.Block(text: "BACK O", bounds: CGRect(x: 0.90, y: 0.04, width: 0.05, height: 0.02)),
        ]
        XCTAssertTrue(PhoneCues.isPhone(blocks))
        let ruled = AppDelegate.applyScreenRules(blocks, analysis: .init(purple: false, phoneRect: nil))
        XCTAssertTrue(ruled.phone)
        let rect = try! XCTUnwrap(ruled.phoneRect)
        XCTAssertLessThan(rect.width, 0.45)
        // Control row gone; the bubble cut in two is one block again.
        XCTAssertFalse(ruled.blocks.contains { $0.text.contains("SEND") })
        XCTAssertTrue(ruled.blocks.contains { $0.text == "Beers in your fridge and me\nin your pad." })
        // A list block holding the next person's name is split there.
        let split = AppDelegate.phoneBlocks([ScreenOCR.Block(text: "Donnie\nGo get em\nKenton\nWork for you",
                                                             bounds: CGRect(x: 0.4, y: 0.5, width: 0.2, height: 0.12))])
        XCTAssertEqual(split.map(\.text), ["Donnie\nGo get em", "Kenton\nWork for you"])
        // Plates: below the bubble when free, inside the phone, in order.
        let phone = CGRect(x: 0.36, y: 0.15, width: 0.26, height: 0.75)
        let inputs = [PhonePlates.Input(source: "a", text: "カル：冷蔵庫にビールがあるぞ。",
                                        bounds: CGRect(x: 0.38, y: 0.70, width: 0.18, height: 0.05)),
                      PhonePlates.Input(source: "b", text: "トイレを詰まらせるなよ。",
                                        bounds: CGRect(x: 0.45, y: 0.45, width: 0.14, height: 0.04))]
        let laid = PhonePlates.layout(inputs, phone: phone, scale: 1)
        XCTAssertEqual(laid.plates.count, 2)
        XCTAssertTrue(laid.overflow.isEmpty)
        for plate in laid.plates { XCTAssertTrue(phone.contains(plate.rect)) }
        XCTAssertLessThanOrEqual(laid.plates[0].rect.maxY, 0.70)   // right below its bubble
        XCTAssertFalse(laid.plates[0].rect.intersects(laid.plates[1].rect))
        // A bubble with no room at all overflows to the panel.
        let crowded = (0..<12).map { i in
            PhonePlates.Input(source: "\(i)", text: String(repeating: "長い訳文です。", count: 6),
                              bounds: CGRect(x: 0.38, y: 0.85 - Double(i) * 0.06, width: 0.2, height: 0.05))
        }
        XCTAssertFalse(PhonePlates.layout(crowded, phone: phone, scale: 1).overflow.isEmpty)
        // Speaker: the contact on the left, the player (right) without a name.
        XCTAssertEqual(PhonePlates.plateText(source: "Beers", translation: "ビール", bounds: CGRect(x: 0.38, y: 0.5, width: 0.1, height: 0.03),
                                             phone: phone, contact: "カル"), "カル：ビール")
        XCTAssertEqual(PhonePlates.plateText(source: "Ok", translation: "了解", bounds: CGRect(x: 0.52, y: 0.5, width: 0.08, height: 0.03),
                                             phone: phone, contact: "カル"), "了解")
    }

    /// Renders plates over the reference phone shot (GTA_BURN_PNG prefix).
    func testRenderPhonePlates() throws {
        guard let prefix = ProcessInfo.processInfo.environment["GTA_BURN_PNG"] else { throw XCTSkip("GTA_BURN_PNG not set") }
        let ref = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("docs/ref-misuzu-phone-messages.jpg")
        let image = try XCTUnwrap(NSImage(contentsOf: ref)?.cgImage(forProposedRect: nil, context: nil, hints: nil)?
            .cropping(to: CGRect(x: 0, y: 948, width: 1179, height: 662)))
        let phone = try XCTUnwrap(ScreenAnalysis.analyze(image).phoneRect)
        // Bubble positions read off the shot (normalized, origin bottom-left).
        let inputs = [
            PhonePlates.Input(source: "1", text: "シャーリー：お隣さん？パーティーでもしてるの？", bounds: CGRect(x: 0.43, y: 0.70, width: 0.15, height: 0.05)),
            PhonePlates.Input(source: "2", text: "ごめん、シャーリー。静かにするよ。", bounds: CGRect(x: 0.45, y: 0.61, width: 0.13, height: 0.05)),
            PhonePlates.Input(source: "3", text: "シャーリー：じゃあパーティーなのね？寄ってもいい？", bounds: CGRect(x: 0.42, y: 0.43, width: 0.15, height: 0.14)),
            PhonePlates.Input(source: "4", text: "いや、友達のカルとゲームしてるだけ。", bounds: CGRect(x: 0.45, y: 0.30, width: 0.13, height: 0.06)),
            PhonePlates.Input(source: "5", text: "シャーリー：あら素敵。ちょっと年じゃない？", bounds: CGRect(x: 0.42, y: 0.17, width: 0.15, height: 0.07)),
        ]
        let laid = PhonePlates.layout(inputs, phone: phone, scale: 1)
        let w = 1920, h = 1080
        let canvas = try XCTUnwrap(CaptureSource.renderCanvas(width: w, height: h) {
            NSGraphicsContext.current?.cgContext.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            PhonePlates.draw(laid.plates, in: CGRect(x: 0, y: 0, width: w, height: h), scale: 1)
        })
        let rep = NSBitmapImageRep(ciImage: canvas)
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: prefix + "-phone-plates.png"))
        print("PLATES \(laid.plates.count) overflow \(laid.overflow.count) phone \(phone)")
    }

    /// Addendum 2 (2026-12-01 00:19): menus are covered in place.
    func testCoverPlates() {
        let items = [CoverPlates.Input(source: "SETTINGS", text: "設定", bounds: CGRect(x: 0.10, y: 0.60, width: 0.12, height: 0.04)),
                     CoverPlates.Input(source: "PHOTO STUDIO", text: "フォトスタジオ", bounds: CGRect(x: 0.10, y: 0.55, width: 0.16, height: 0.04)),
                     CoverPlates.Input(source: "Help", text: "ヘルプ", bounds: CGRect(x: 0.10, y: 0.50, width: 0.06, height: 0.04))]
        let laid = CoverPlates.layout(items, scale: 1)
        XCTAssertEqual(laid.plates.count, 3)
        XCTAssertTrue(laid.skipped.isEmpty)
        for (plate, item) in zip(laid.plates.sorted { $0.source < $1.source }, items.sorted { $0.source < $1.source }) {
            // Over the block itself: it covers the English, at most a hair larger.
            XCTAssertTrue(plate.rect.insetBy(dx: -0.0001, dy: -0.0001).contains(item.bounds))
            XCTAssertLessThan(plate.rect.width - item.bounds.width, 0.005)
            XCTAssertTrue(plate.opaque)
        }
        // Overlapping blocks: the second is not shown (never moved aside).
        let overlap = CoverPlates.layout([
            CoverPlates.Input(source: "A long menu item", text: "長いメニュー項目", bounds: CGRect(x: 0.1, y: 0.5, width: 0.2, height: 0.05)),
            CoverPlates.Input(source: "x", text: "重なり", bounds: CGRect(x: 0.15, y: 0.51, width: 0.05, height: 0.02))], scale: 1)
        XCTAssertEqual(overlap.plates.count, 1)
        XCTAssertEqual(overlap.skipped.map(\.source), ["x"])
        // Too long to fit at the floor size: not shown.
        let tooLong = CoverPlates.layout([CoverPlates.Input(source: "OK", text: String(repeating: "とても長い訳文", count: 12),
                                                            bounds: CGRect(x: 0.1, y: 0.5, width: 0.03, height: 0.02))], scale: 1)
        XCTAssertTrue(tooLong.plates.isEmpty)
        // The footer of controls is not read; real menu items are.
        XCTAssertTrue(AppDelegate.isMostlyControlRow("PHOTO STUDIO • SELECT X BACK"))
        XCTAssertTrue(AppDelegate.isReadingScrap("PHOTO STUDIO • SELECT X BACK"))
        XCTAssertFalse(AppDelegate.isMostlyControlRow("PHOTO STUDIO"))
        XCTAssertFalse(AppDelegate.isMostlyControlRow("STOW STASH BAG • TAKE AMMO PACK"))
    }

    /// Renders a made-up pause menu with its items covered (GTA_BURN_PNG).
    func testRenderCoverPlates() throws {
        guard let prefix = ProcessInfo.processInfo.environment["GTA_BURN_PNG"] else { throw XCTSkip("GTA_BURN_PNG not set") }
        let w = 1920, h = 1080
        let items: [(String, String, CGRect)] = [
            ("MAP", "マップ", CGRect(x: 0.08, y: 0.70, width: 0.06, height: 0.035)),
            ("BRIEF", "ブリーフ", CGRect(x: 0.08, y: 0.64, width: 0.075, height: 0.035)),
            ("STATS", "統計", CGRect(x: 0.08, y: 0.58, width: 0.075, height: 0.035)),
            ("SETTINGS", "設定", CGRect(x: 0.08, y: 0.52, width: 0.11, height: 0.035)),
            ("PHOTO STUDIO", "フォトスタジオ", CGRect(x: 0.08, y: 0.46, width: 0.16, height: 0.035)),
            ("Adjust the brightness until the logo is barely visible.",
             "ロゴがかろうじて見える程度まで明るさを調整してください。", CGRect(x: 0.40, y: 0.30, width: 0.40, height: 0.06)),
        ]
        let inputs = items.map { CoverPlates.Input(source: $0.0, text: $0.1, bounds: $0.2) }
        let laid = CoverPlates.layout(inputs, scale: 1)
        let canvas = try XCTUnwrap(CaptureSource.renderCanvas(width: w, height: h) {
            NSColor(calibratedRed: 0.12, green: 0.14, blue: 0.2, alpha: 1).setFill()
            NSRect(x: 0, y: 0, width: w, height: h).fill()
            for (english, _, r) in items {   // the "game" text underneath
                let rect = NSRect(x: r.minX * Double(w), y: r.minY * Double(h), width: r.width * Double(w), height: r.height * Double(h))
                (english as NSString).draw(with: rect, options: [.usesLineFragmentOrigin],
                                           attributes: [.font: NSFont.systemFont(ofSize: 26, weight: .bold), .foregroundColor: NSColor.white])
            }
            PhonePlates.draw(laid.plates, in: CGRect(x: 0, y: 0, width: w, height: h), scale: 1)
        })
        try XCTUnwrap(NSBitmapImageRep(ciImage: canvas).representation(using: .png, properties: [:]))
            .write(to: URL(fileURLWithPath: prefix + "-menu-cover.png"))
        print("COVER \(laid.plates.count) skipped \(laid.skipped.count)")
    }

    /// Addendum 3: tracking, occupied plates, no joining across bubbles.
    func testAddendum3TrackingAndAnchors() {
        // Tracker: a patch moved by 4 pixels is found; a blanked one is gone.
        let w = PlateTracker.width, h = PlateTracker.height
        var reference = [UInt8](repeating: 40, count: w * h)
        for y in 30..<60 { for x in 60..<100 { reference[y * w + x] = UInt8((x * 7 + y * 13) % 200 + 40) } }
        var moved = [UInt8](repeating: 40, count: w * h)
        for y in 30..<60 { for x in 60..<100 { moved[(y + 2) * w + x + 4] = reference[y * w + x] } }
        let region = CGRect(x: 60.0 / Double(w), y: 1 - 60.0 / Double(h), width: 40.0 / Double(w), height: 30.0 / Double(h))
        let match = PlateTracker.match(reference: reference, current: moved, region: region)
        XCTAssertEqual(match.dx, 4.0 / Double(w), accuracy: 0.0001)
        XCTAssertEqual(match.dy, -2.0 / Double(h), accuracy: 0.0001)
        XCTAssertLessThan(match.mad, PlateTracker.goneThreshold)
        let gone = PlateTracker.match(reference: reference, current: [UInt8](repeating: 200, count: w * h), region: region)
        XCTAssertGreaterThan(gone.mad, PlateTracker.goneThreshold)
        // New plates never overlap the ones already shown.
        let shown = CGRect(x: 0.1, y: 0.5, width: 0.2, height: 0.05)
        let added = CoverPlates.layout([CoverPlates.Input(source: "a", text: "重なる", bounds: CGRect(x: 0.12, y: 0.51, width: 0.1, height: 0.03)),
                                        CoverPlates.Input(source: "b", text: "空いている", bounds: CGRect(x: 0.1, y: 0.3, width: 0.12, height: 0.04))],
                                       scale: 1, occupied: [shown])
        XCTAssertEqual(added.plates.map(\.source), ["b"])
        // Separate bubbles are not joined on the phone (00:21:52 case).
        let phoneLines = [
            ScreenOCR.Block(text: "Don't clog the toilet", bounds: CGRect(x: 0.26, y: 0.295, width: 0.12, height: 0.026)),
            ScreenOCR.Block(text: "again", bounds: CGRect(x: 0.26, y: 0.262, width: 0.05, height: 0.026)),
            ScreenOCR.Block(text: "Get there when I get", bounds: CGRect(x: 0.28, y: 0.208, width: 0.12, height: 0.026)),
            ScreenOCR.Block(text: "there", bounds: CGRect(x: 0.28, y: 0.176, width: 0.04, height: 0.026)),
        ]
        XCTAssertEqual(AppDelegate.phoneBlocks(phoneLines).map(\.text),
                       ["Don't clog the toilet\nagain", "Get there when I get\nthere"])
        // Addendum 21: one app name alone no longer proves the phone
        // (a settings page holds a "Camera" item); the home screen
        // shows several app labels at once.
        XCTAssertTrue(PhoneCues.isPhone([ScreenOCR.Block(text: "5 Notifications", bounds: .zero),
                                         ScreenOCR.Block(text: "Camera", bounds: .zero)]))
        XCTAssertEqual(AppDelegate.lookupTermForTest("MOVE C"), "移動")
        XCTAssertEqual(AppDelegate.lookupTermForTest("REST"), "休む")
        XCTAssertEqual(AppDelegate.lookupTermForTest("OBJECTIVE / MINIMAP"), "目標 / ミニマップ")
    }

    /// Addendum 21 (2026-12-03 (Thu), live): the game's own settings
    /// screen is purple end to end, holds a "Camera" item and a BACK
    /// prompt, and its left column fits the text-cue phone shape — it
    /// was laid out as phone plates, alternating with the book view.
    /// A purple screen is a system / menu screen: text cues may not
    /// claim the phone there, and a single app name proves nothing
    /// anywhere. The image test (a bright portrait rectangle) still
    /// claims the phone on a purple scene.
    func testAddendum21SettingsScreenIsNotPhone() {
        let settings = [
            ScreenOCR.Block(text: "SETTINGS", bounds: CGRect(x: 0.08, y: 0.88, width: 0.20, height: 0.03)),
            ScreenOCR.Block(text: "GAMEPLAY", bounds: CGRect(x: 0.30, y: 0.88, width: 0.12, height: 0.03)),
            ScreenOCR.Block(text: "Aim Assist Strength", bounds: CGRect(x: 0.08, y: 0.62, width: 0.25, height: 0.03)),
            ScreenOCR.Block(text: "Camera", bounds: CGRect(x: 0.08, y: 0.55, width: 0.15, height: 0.03)),
            ScreenOCR.Block(text: "Shooting Assist", bounds: CGRect(x: 0.08, y: 0.48, width: 0.20, height: 0.03)),
            ScreenOCR.Block(text: "RESTORE DEFAULT • BACK", bounds: CGRect(x: 0.55, y: 0.05, width: 0.35, height: 0.03)),
        ]
        let ruled = AppDelegate.applyScreenRules(settings, analysis: .init(purple: true, phoneRect: nil))
        XCTAssertFalse(ruled.phone)
        XCTAssertTrue(ruled.system)
        XCTAssertNil(ruled.phoneRect)
        // The same blocks off a purple scene: a lone "Camera" is not
        // the phone either (addendum 21 cue hardening).
        XCTAssertFalse(PhoneCues.isPhone(settings))
        XCTAssertFalse(PhoneCues.isPhone([ScreenOCR.Block(text: "Camera", bounds: .zero)]))
        XCTAssertTrue(PhoneCues.isPhone([ScreenOCR.Block(text: "Camera", bounds: .zero),
                                         ScreenOCR.Block(text: "Gallery", bounds: .zero)]))
        XCTAssertTrue(PhoneCues.isPhone([ScreenOCR.Block(text: "Messages", bounds: .zero)]))
        XCTAssertTrue(PhoneCues.isPhone([ScreenOCR.Block(text: "SEND", bounds: .zero),
                                         ScreenOCR.Block(text: "SCROLL", bounds: .zero)]))
        // The image test still wins on a purple scene.
        let phone = CGRect(x: 0.4, y: 0.2, width: 0.2, height: 0.7)
        let held = [ScreenOCR.Block(text: "Shirley\nSorry Shirley we'll keep it down.", bounds: CGRect(x: 0.42, y: 0.6, width: 0.15, height: 0.05)),
                    ScreenOCR.Block(text: "So is it a party??? Can I come by??", bounds: CGRect(x: 0.42, y: 0.4, width: 0.15, height: 0.08))]
        let byImage = AppDelegate.applyScreenRules(held, analysis: .init(purple: true, phoneRect: phone))
        XCTAssertTrue(byImage.phone)
        XCTAssertNotNil(byImage.phoneRect)
    }
}
