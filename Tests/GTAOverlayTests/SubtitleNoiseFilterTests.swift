import XCTest
@testable import GTAOverlay

/// Cases are lines logged live on 2026-11-28 (Sat).
final class SubtitleNoiseFilterTests: XCTestCase {
    func testGarbageLinesAreDropped() {
        for line in ["J26,1B7", "HK 7. 78K", "* 600DTIME STATE.", "HP6, 13S",
                     "CheFt", "GRand", "ReDI", "lICLES",
                     "GOODTIME STATE 4.", "IOUSEHOLD ORDER.", "NERSTERER..",
                     "BIN OPERATIONS INC.", "en GOOOTIME STATE",
                     "YOU FLUSH WE ARE unBuckLED", "QU FLUSH WE ARE unbuckLeD"] {
            XCTAssertTrue(SubtitleNoiseFilter.isGarbageLine(line), line)
        }
    }

    func testDialogueLinesAreKept() {
        for line in ["Locals: Yeah I need police over here,",
                     "I got a runaway crackhead on the loose.",
                     "You know how it goeS...", "AYO!", "Ayo!", "Kingfishers!",
                     "sure.", "trust me,", "multiverse.", "DJ: Turn it UP!",
                     "I'll be there at 10.", "Cops: Fucking stop!"] {
            XCTAssertFalse(SubtitleNoiseFilter.isGarbageLine(line), line)
        }
    }

    /// Live 19:38:58: flickering signage above the subtitle must not
    /// change what the detector sees.
    func testStripKeepsDialogueStableUnderSignageJitter() {
        let frames = ["BE DANYWAYS\nDAMYWAYS\nYOU FLUSH WE ARE UNDUCKLED\nCal: Yeah, me too. It sucks that we're not famous.",
                      "YOU FLUSH WE ARE unBuckLED\nCal: Yeah, me too. It sucks that we're not famous.",
                      "(18S) HONKE\nDAMYWAYS\nOU FLUSH WE ARE UNBUCKLED\nCal: Yeah, me too. It sucks that we're not famous.",
                      "SE pANYWAYS\npAMYWAYS\nCal: Yeah, me too. It sucks that we're not famous."]
        for frame in frames {
            XCTAssertEqual(AppDelegate.stripSubtitleNoise(frame).kept,
                           ["Cal: Yeah, me too. It sucks that we're not famous."], frame)
        }
    }

    func testStrayLines() {
        XCTAssertEqual(SubtitleNoiseFilter.strayLineIndices(["grand", "Cheft", "auto"]), [0, 1, 2])
        XCTAssertEqual(SubtitleNoiseFilter.strayLineIndices(["antrax"]), [0])
        XCTAssertEqual(SubtitleNoiseFilter.strayLineIndices(
            ["marračho", "Bartender: This job can fuck itself!"]), [0])
        XCTAssertEqual(SubtitleNoiseFilter.strayLineIndices(
            ["Tomriete laenna", "Tourists: Jesus Christ! Don't do this, please!"]), [0])
        // Wrapped tails below a speaker line stay.
        XCTAssertEqual(SubtitleNoiseFilter.strayLineIndices(
            ["Ex-CEO: All I need is some spiritual backpropagation and I will", "achieve"]), [])
        // Punctuated or unlabelled dialogue stays.
        XCTAssertEqual(SubtitleNoiseFilter.strayLineIndices(
            ["sure.", "Local: Why are you being like this, man? Come on..."]), [])
        XCTAssertEqual(SubtitleNoiseFilter.strayLineIndices(
            ["I got a runaway crackhead on the loose."]), [])
    }
}
