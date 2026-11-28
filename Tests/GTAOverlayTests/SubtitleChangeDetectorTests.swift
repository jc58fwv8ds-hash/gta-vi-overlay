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

    func testSecondLineAddedAfterFirstLineIsEmitted() {
        var detector = SubtitleChangeDetector()
        XCTAssertNil(detector.observe("A long subtitle line", at: 0))
        XCTAssertEqual(detector.observe("A long subtitle line", at: 0.25), "A long subtitle line")
        XCTAssertNil(detector.observe("A long subtitle line\na short second line", at: 0.5))
        XCTAssertEqual(detector.observe("A long subtitle line\na short second line", at: 0.75),
                       "A long subtitle line\na short second line")
        XCTAssertNil(detector.observe("A long subtitle line", at: 1))
    }

    func testNoisyLongCaptionConfirmsAfterThreeRoughSightings() {
        var detector = SubtitleChangeDetector()
        XCTAssertNil(detector.observe("swas gonna pick up a payment last nigit snamdidnt\nmake IL", at: 0, confidence: 1))
        XCTAssertNil(detector.observe("Tint orwas gonna pick lip a payment last piglin satadidn\nmake IL", at: 0.25, confidence: 1))
        let emitted = detector.observe("as gonna pick up a payment last niel bas asad\nmake it", at: 0.5, confidence: 1)
        XCTAssertNotNil(emitted)
        XCTAssertTrue(emitted?.contains("gonna pick up a payment") ?? false)
    }

    func testDifferentCaptionsDoNotMergeIntoOne() {
        var detector = SubtitleChangeDetector()
        XCTAssertNil(detector.observe("Alpha bravo charlie delta echo", at: 0))
        XCTAssertNil(detector.observe("Foxtrot golf hotel india juliet", at: 0.25))
        XCTAssertNil(detector.observe("Kilo lima mike november oscar", at: 0.5))
    }

    func testBriefSpeakerLineCanBeEmittedFromOneFrame() {
        var detector = SubtitleChangeDetector()
        XCTAssertEqual(detector.observe("Jason: Donnie!", at: 1, confidence: 0.5),
                       "Jason: Donnie!")
        XCTAssertNil(detector.observe("Jason: Donnie!", at: 1.25, confidence: 0.5))
    }
}
