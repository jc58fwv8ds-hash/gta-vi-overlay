import XCTest
@testable import GTAOverlay

/// Sends the 19:48:07 phone bubble (supervisor note 19:49) to the
/// running Plamo server both ways: with its OCR line breaks (old
/// reading path) and joined into one string (new path). Runs only
/// when GTA_PLAMO_LIVE=1; it needs the app's llama-server on 18082.
final class ReadingJoinLiveTests: XCTestCase {
    func testBubbleJoinedVersusLineBroken() async throws {
        guard ProcessInfo.processInfo.environment["GTA_PLAMO_LIVE"] == "1" else {
            throw XCTSkip("GTA_PLAMO_LIVE not set")
        }
        let lines = ["Ok. There's some cash in", "the back. You can take it",
                     "for your trouble. And you", "should go to a store or",
                     "something to get a change", "of clothes so the cops",
                     "aren't all over you."]
        let model = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Models/plamo-3-translate-0.8b-gguf/plamo-3-translate-0.8b-Q4_K_M.gguf")
        let translator = PlamoTranslator(modelURL: model)
        let broken = try await translator.translate(lines.joined(separator: "\n"), maxTokens: 1024)
        let joined = lines.dropFirst().reduce(lines[0]) { AppDelegate.joinWrappedLine($0, $1) }
        let whole = try await translator.translate(joined, maxTokens: 1024)
        print("LIVE_JOINED_SOURCE \(joined)")
        print("LIVE_OLD \(broken.replacingOccurrences(of: "\n", with: " / "))")
        print("LIVE_NEW \(whole.replacingOccurrences(of: "\n", with: " / "))")
        XCTAssertFalse(whole.contains("\n"))
    }
}
