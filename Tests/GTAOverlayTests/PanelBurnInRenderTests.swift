import XCTest
import CoreImage
import AppKit
@testable import GTAOverlay

/// Notes 0140 / 0733: renders the burned-in reading displays over a plain
/// 1080p frame and writes PNGs for a visual check against
/// docs/ref-misuzu-*.jpg. Runs only with GTA_BURN_PNG set (a path prefix).
final class PanelBurnInRenderTests: XCTestCase {
    static let bookPage = [
        "溝で若い娼婦たちがジョンをボコボコにしてるのを見て、一瞬見入って思わず「俺にもできるかも」なんて考えてしまった。",
        "出版社が何ヶ月もかけて「人種なんて関係ない」って説得した、とんでもない奴の保護観察官を紹介された。そいつならいい仕事に就けると思ってたんだ。ホワイトカラーの、金融系の管理職か、あるいは法律事務所のジュニア・アソシエイトとかさ。ところが、あいつの薄汚いオフィスに座った時、あいつが聞いたのはフライヤーかドライブスルーで働きたいかってことだけだった。……それで終わりかよ、と思ったよ。",
        "何年も油まみれで働いた末に、冷凍のハッシュブラウンの中に顔を突っ込んだ状態で発見されるってわけか。クソッ、俺はありえない。「もっと犯罪」だ。",
        "もし知らなかったとしても、今この瞬間には確実に分かっていた。俺は一人なんだ。自分の人生を立て直すのは俺の責任だ。正しい道を見つけるのは、俺だけの問題だ。だが、それを見つけるにはまず金が必要だった。そんなに多くはなくていい、屋根のある場所を確保し、腹を満たし、中級から高級の服を新調するのに十分な額だ。",
        "たとえ準備はできていたとしても、まだ始まってはいなかった。だが、俺には大きな口と、ウィリス・パフォーミング・アーツ・センターで受けた数時間の演技レッスンという武器があった。",
    ]

    private func write(_ image: CIImage, suffix: String) throws {
        guard let prefix = ProcessInfo.processInfo.environment["GTA_BURN_PNG"] else { return }
        let frame = CIImage(color: CIColor(red: 0.3, green: 0.4, blue: 0.5))
            .cropped(to: CGRect(x: 0, y: 0, width: 1920, height: 1080))
        let rep = NSBitmapImageRep(ciImage: image.composited(over: frame))
        try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            .write(to: URL(fileURLWithPath: prefix + suffix + ".png"))
    }

    func testRenderBurnedBookAndPanel() throws {
        guard ProcessInfo.processInfo.environment["GTA_BURN_PNG"] != nil else {
            throw XCTSkip("GTA_BURN_PNG not set")
        }
        let pending = Self.bookPage.map { (translation: $0, source: "x") } + [(translation: "", source: "")]
        try write(XCTUnwrap(CaptureSource.renderReadingPanel(pending, frameWidth: 1920, frameHeight: 1080,
                                                             book: true)), suffix: "-book")
        let lines = ["ブライアン・カルの釣りスポット", "メッセージ", "カル：控えめに。あと10分。",
                     "ドニー：俺たちが嫌悪する。俺たちの再会を祝おうぜ、今度の週末にでも。",
                     "ルシア（ヨランダの電話）：外で暮らす方がいいって言ったでしょ、何度も。",
                     "シャーリー：それはいいわね。あなたちょっと年じゃない？", "ラスティ・アンカー"]
        let panel = try XCTUnwrap(CaptureSource.renderReadingPanel(lines.map { (translation: $0, source: "x") },
                                                                   frameWidth: 1920, frameHeight: 1080))
        let plate = try XCTUnwrap(CaptureSource.renderSubtitlePlate(
            text: "ジェイソン：わかった。レジの中身を全部出せ。", frameWidth: 1920, frameHeight: 1080))
        try write(plate.composited(over: panel), suffix: "-panel")
    }

    /// The on-screen windows, drawn off screen at a 1280x720 preview.
    func testRenderWindows() throws {
        guard let prefix = ProcessInfo.processInfo.environment["GTA_BURN_PNG"] else {
            throw XCTSkip("GTA_BURN_PNG not set")
        }
        let preview = NSRect(x: 0, y: 0, width: 1280, height: 720)
        let book = BookReaderWindow()
        book.align(to: preview)
        book.beginPage(expectedBlocks: Self.bookPage.count + 2)
        for paragraph in Self.bookPage { book.append(translation: paragraph, source: "x") }
        let bookImage = try XCTUnwrap(book.renderContent())
        try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(bookImage.tiffRepresentation))?
            .representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: prefix + "-window-book.png"))
        let panel = ReadingPanel()
        panel.align(to: preview)
        panel.setBlocks([(source: "Messages", translation: "メッセージ", bounds: CGRect(x: 0.6, y: 0.9, width: 0.1, height: 0.02)),
                         (source: "Cal\nKeep it down. 10 more minutes.", translation: "カル\n控えめに。あと10分。",
                          bounds: CGRect(x: 0.6, y: 0.8, width: 0.2, height: 0.05)),
                         (source: "Donnie\nWe hate it. Let's celebrate our reunion next weekend.",
                          translation: "ドニー\n俺たちが嫌悪する。俺たちの再会を今度の週末に祝おうぜ。",
                          bounds: CGRect(x: 0.6, y: 0.7, width: 0.2, height: 0.05))])
        let panelImage = try XCTUnwrap(panel.renderContent())
        try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(panelImage.tiffRepresentation))?
            .representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: prefix + "-window-panel.png"))
    }
}
