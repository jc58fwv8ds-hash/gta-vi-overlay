import XCTest
@testable import GTAOverlay

/// Speaker gender through the prompt (supervisor note 2148). Compares
/// the same lines under a listed woman's label and an unlisted one on
/// the running Plamo server. Runs only when GTA_PLAMO_LIVE=1.
final class SpeakerGenderLiveTests: XCTestCase {
    func testExamplesOnlyForListedWomen() {
        XCTAssertEqual(PlamoTranslator.speakerGenderExamples(for: "Lucia: Hi.").count, 4)
        XCTAssertEqual(PlamoTranslator.speakerGenderExamples(for: "Jason: Hi.\nLocal: Yo.").count, 0)
        XCTAssertEqual(PlamoTranslator.speakerGenderExamples(for: "Jason: Hi.\nRoxy: Hey.").count, 4)
    }

    func testLiveComparison() async throws {
        guard ProcessInfo.processInfo.environment["GTA_PLAMO_LIVE"] == "1" else {
            throw XCTSkip("GTA_PLAMO_LIVE not set")
        }
        let model = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Models/plamo-3-translate-0.8b-gguf/plamo-3-translate-0.8b-Q4_K_M.gguf")
        let translator = PlamoTranslator(modelURL: model)
        let lines = ["I'm not going back to prison. I'm done with that life.",
                     "My dad taught me how to fight.",
                     "Are you coming with me or not?",
                     "I've been doing all my dishes in my sink, okay?",
                     "Don't tell me what I can't do."]
        for line in lines {
            let female = try await translator.translate("Lucia: \(line)")
            let other = try await translator.translate("Driver: \(line)")
            print("GENDER_LIVE \(line) || Lucia=\(female) || Driver=\(other)")
        }
    }

    func test401KLive() async throws {
        guard ProcessInfo.processInfo.environment["GTA_PLAMO_LIVE"] == "1" else {
            throw XCTSkip("GTA_PLAMO_LIVE not set")
        }
        let model = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Models/plamo-3-translate-0.8b-gguf/plamo-3-translate-0.8b-Q4_K_M.gguf")
        let translator = PlamoTranslator(modelURL: model)
        for line in ["M7: 401K, medical, the works!", "Manager: We got a 401K plan and dental.",
                     "You still paying into your 401K?",
                     "Seafront dive bar in Key Lento, popular with fishermen and locals.",
                     "A dive bar on the edge of town."] {
            print("K401_LIVE \(line) => \(try await translator.translate(line))")
        }
    }
}
