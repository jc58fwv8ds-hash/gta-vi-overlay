import XCTest
@testable import GTAOverlay

final class SubtitleChangeDetectorTests: XCTestCase {
    func testNewBlockNeedsTwoObservationsAndDuplicatesDoNotRepeat() {
        var detector = SubtitleChangeDetector()
        XCTAssertNil(detector.observe("Hello\nthere", at: 0))
        XCTAssertEqual(detector.observe("Hello\nthere", at: 0.25), "Hello\nthere")
        XCTAssertNil(detector.observe("Hello\nthere", at: 0.5))
        XCTAssertNil(detector.observe("Hello\nthere", at: 0.75))
        XCTAssertNil(detector.observe("Goodbye", at: 1))
        XCTAssertEqual(detector.observe("Goodbye", at: 1.25), "Goodbye")
    }

    func testBriefBlankDoesNotClearCurrentSubtitle() {
        var detector = SubtitleChangeDetector()
        _ = detector.observe("Stay", at: 0)
        _ = detector.observe("Stay", at: 0.25)
        XCTAssertNil(detector.observe("", at: 0.5))
        XCTAssertEqual(detector.current, "Stay")
        XCTAssertNil(detector.observe("Stay", at: 0.75))
    }

    func testTrailingPunctuationFlickerDoesNotRetranslate() {
        var detector = SubtitleChangeDetector()
        XCTAssertNil(detector.observe("Stranger: Okay...", at: 0))
        XCTAssertEqual(detector.observe("Stranger: Okay...", at: 0.25), "Stranger: Okay...")
        XCTAssertNil(detector.observe("Stranger: Okay.", at: 0.5))
        XCTAssertNil(detector.observe("Stranger: Okay.", at: 0.75))
    }

    func testOneCharacterOCRJitterStillConfirmsNewSubtitle() {
        var detector = SubtitleChangeDetector()
        XCTAssertNil(detector.observe("Brian: Seriously, dude, you got some time on your hands.", at: 0))
        XCTAssertEqual(detector.observe("Brian: Seriously, dude, you got some time on your hand.", at: 0.25),
                       "Brian: Seriously, dude, you got some time on your hand.")
    }

    func testDistinctShortLinesAreNotCollapsed() {
        var detector = SubtitleChangeDetector()
        XCTAssertNil(detector.observe("Go!", at: 0))
        XCTAssertEqual(detector.observe("Go!", at: 0.25), "Go!")
        XCTAssertNil(detector.observe("No!", at: 0.5))
        XCTAssertEqual(detector.observe("No!", at: 0.75), "No!")
    }
}
