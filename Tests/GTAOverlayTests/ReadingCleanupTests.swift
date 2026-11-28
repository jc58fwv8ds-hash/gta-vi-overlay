import XCTest
@testable import GTAOverlay

/// C1-C5 of the 2026-11-28 (Sat) 21:2x candidate list; cases are lines
/// logged live that day.
final class ReadingCleanupTests: XCTestCase {
    func testCleanReadingLine() {
        XCTAssertEqual(AppDelegate.cleanReadingLine("BUY X BACK O"), "BUY X BACK")
        XCTAssertEqual(AppDelegate.cleanReadingLine("REMOVE DESTINATION O"), "REMOVE DESTINATION")
        XCTAssertEqual(AppDelegate.cleanReadingLine("1 Help"), "Help")
        XCTAssertEqual(AppDelegate.cleanReadingLine("Wi Settings"), "Settings")
        XCTAssertEqual(AppDelegate.cleanReadingLine("m Game"), "Game")
        XCTAssertEqual(AppDelegate.cleanReadingLine("• Store"), "Store")
        XCTAssertEqual(AppDelegate.cleanReadingLine("[6] Photo Studio"), "Photo Studio")
        XCTAssertEqual(AppDelegate.cleanReadingLine("O"), "")
        // Kept as they are.
        XCTAssertEqual(AppDelegate.cleanReadingLine("DJ Kenton"), "DJ Kenton")
        XCTAssertEqual(AppDelegate.cleanReadingLine("2D VIEW R3"), "2D VIEW")
        XCTAssertEqual(AppDelegate.cleanReadingLine("'84 REBEL"), "'84 REBEL")
        XCTAssertEqual(AppDelegate.cleanReadingLine("Ni Settings"), "Settings")
        XCTAssertEqual(AppDelegate.cleanReadingLine("1i Settings"), "Settings")
        XCTAssertEqual(AppDelegate.cleanReadingLine("#I Map"), "Map")
        XCTAssertEqual(AppDelegate.cleanReadingLine("3 AXLES"), "3 AXLES")
        XCTAssertEqual(AppDelegate.cleanReadingLine("5 O'CLOCK SHADOW"), "5 O'CLOCK SHADOW")
        XCTAssertEqual(AppDelegate.cleanReadingLine("La Medusa"), "La Medusa")
        XCTAssertEqual(AppDelegate.cleanReadingLine("1 Vesper Rooftop Bar"), "1 Vesper Rooftop Bar")
        XCTAssertEqual(AppDelegate.cleanReadingLine("Dr Smith"), "Dr Smith")
        XCTAssertEqual(AppDelegate.cleanReadingLine("No Smoking"), "No Smoking")
        XCTAssertEqual(AppDelegate.cleanReadingLine("Collect the cash"), "Collect the cash")
        XCTAssertEqual(AppDelegate.cleanReadingLine("I got a runaway crackhead on the loose."),
                       "I got a runaway crackhead on the loose.")
    }

    func testSpuriousProfanity() {
        XCTAssertTrue(AppDelegate.isSpuriousProfanity(source: "THIEVES", translation: "クソッ！"))
        XCTAssertTrue(AppDelegate.isSpuriousProfanity(source: "gurt", translation: "クソッ"))
        XCTAssertFalse(AppDelegate.isSpuriousProfanity(source: "Shit!", translation: "クソッ！"))
        XCTAssertFalse(AppDelegate.isSpuriousProfanity(source: "ICE COLD", translation: "キンキンに冷えた"))
        XCTAssertFalse(AppDelegate.isSpuriousProfanity(
            source: "Damn, that is a long sentence here", translation: "クソッ"))
    }

    func testForeignScript() {
        XCTAssertTrue(PlamoTranslator.containsForeignScript("5時ظواهر"))
        XCTAssertFalse(PlamoTranslator.containsForeignScript("ジェイソン：おい、二人とも。"))
        XCTAssertFalse(PlamoTranslator.containsForeignScript("ラ・カンティーナ（スペイン語）"))
        XCTAssertFalse(PlamoTranslator.containsForeignScript("ÉL dijo café"))
    }

    func testDanglingFragment() {
        for line in ["Make the", "Hake the", "Helen the", "lake the"] {
            XCTAssertTrue(SubtitleNoiseFilter.isGarbageLine(line), line)
        }
        for line in ["Thank you.", "Come on", "Lucia: Get in the", "Hold on"] {
            XCTAssertFalse(SubtitleNoiseFilter.isGarbageLine(line), line)
        }
    }

    func testSpanishCue() {
        XCTAssertEqual(AppDelegate.normalizeSpanishCue("地元の連中：スペイン語で：運転がクソだな！"),
                       "地元の連中：（スペイン語）運転がクソだな！")
        XCTAssertEqual(AppDelegate.normalizeSpanishCue("地元の奴：よし、マジで話そう。スペイン語で：来いよ。"),
                       "地元の奴：よし、マジで話そう。（スペイン語）来いよ。")
        XCTAssertEqual(AppDelegate.normalizeSpanishCue("スペイン語で話してくれ"), "スペイン語で話してくれ")
    }
}
