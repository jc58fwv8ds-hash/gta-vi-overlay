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
        // Addendum 29: replacement characters and Vietnamese tone
        // letters that reached the screen in session CA23E683.
        XCTAssertTrue(PlamoTranslator.containsForeignScript("ビー\u{FFFD}\u{FFFD}\u{FFFD}・マシン"))
        XCTAssertTrue(PlamoTranslator.containsForeignScript("聞きたくなくて、l\u{1EA1}i 断らなきゃ"))
        XCTAssertTrue(PlamoTranslator.containsForeignScript("\u{1EA0}購入済み"))
        XCTAssertTrue(PlamoTranslator.containsForeignScript("俺はモヴィニ\u{1ECB}"))
        XCTAssertFalse(PlamoTranslator.containsForeignScript("ブッシュワッカー（カクテル）"))
    }

    func testAddendum33Duration() {
        XCTAssertEqual(AppDelegate.recordingDurationSeconds(raw: "30", hours: false), 1800)
        XCTAssertEqual(AppDelegate.recordingDurationSeconds(raw: "2", hours: true), 7200)
        XCTAssertEqual(AppDelegate.recordingDurationSeconds(raw: "", hours: true), 1800)
        XCTAssertEqual(AppDelegate.recordingDurationSeconds(raw: " 90 ", hours: false), 5400)
        XCTAssertEqual(AppDelegate.recordingDurationSeconds(raw: "100", hours: true), 86400)
        XCTAssertNil(AppDelegate.recordingDurationSeconds(raw: "abc", hours: false))
        XCTAssertNil(AppDelegate.recordingDurationSeconds(raw: "0", hours: false))
        XCTAssertNil(AppDelegate.recordingDurationSeconds(raw: "-5", hours: true))
    }

    func testAddendum32ContextPrompt() {
        XCTAssertEqual(AppDelegate.contextPromptAction("Talk to Brian"), "Talk to Brian")
        XCTAssertEqual(AppDelegate.contextPromptAction("Open the door"), "Open the door")
        XCTAssertNil(AppDelegate.contextPromptAction("Talk to Brian."))
        XCTAssertNil(AppDelegate.contextPromptAction("Jason: Talk to Brian"))
        XCTAssertNil(AppDelegate.contextPromptAction("TALK TO BRIAN"))
        XCTAssertNil(AppDelegate.contextPromptAction("South Vice-Dale County"))
        XCTAssertNil(AppDelegate.contextPromptAction("Talk"))
        XCTAssertNil(AppDelegate.contextPromptAction("Go to the store and buy some milk"))
        XCTAssertNil(AppDelegate.contextPromptAction("Enter Vehicle"))
    }

    func testAddendum31TokenLimit() {
        XCTAssertGreaterThanOrEqual(AppDelegate.readingTokenLimit(for: String(repeating: "a", count: 194)), 300)
        XCTAssertLessThanOrEqual(AppDelegate.readingTokenLimit(for: String(repeating: "a", count: 5000)), 1024)
        XCTAssertGreaterThanOrEqual(AppDelegate.readingTokenLimit(for: "Hi"), 64)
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

    /// Notes 2215 / 2223.
    func testNotes2215And2223() {
        XCTAssertEqual(AppDelegate.cleanReadingLine("II Map"), "Map")
        XCTAssertEqual(AppDelegate.cleanReadingLine("I Settings"), "Settings")
        XCTAssertEqual(AppDelegate.cleanReadingLine("I Love You"), "I Love You")
        XCTAssertEqual(AppDelegate.cleanReadingLine("12 scored P"), "")
        XCTAssertEqual(AppDelegate.cleanReadingLine("$1,153 sag SO"), "")
        XCTAssertEqual(AppDelegate.cleanReadingLine("VONEENGINEERE"), "")
        XCTAssertEqual(AppDelegate.cleanReadingLine("NOTIFICATIONS"), "NOTIFICATIONS")
        XCTAssertEqual(AppDelegate.cleanReadingLine("$59"), "$59")
        XCTAssertEqual(AppDelegate.translateButtonRow("SELECT X BACK"), "選択 X 戻る")
        XCTAssertNil(AppDelegate.translateButtonRow("WE SELL BATTERIES"))
        XCTAssertEqual(SubtitleNoiseFilter.strayLineIndices(["Gambit bay"]), [0])
        XCTAssertEqual(SubtitleNoiseFilter.strayLineIndices(["Thank you."]), [])
        XCTAssertEqual(SubtitleNoiseFilter.strayLineIndices(["Lucia: Come on"]), [])
    }

    /// Note 2231: a cut sentence joined across a block sorted between.
    func testSentenceJoinedAcrossInterleavedBlock() {
        let blocks = [
            ScreenOCR.Block(text: "A flyer from a man named Kirk asked",
                            bounds: CGRect(x: 0.10, y: 0.50, width: 0.30, height: 0.03)),
            ScreenOCR.Block(text: "MARIANA COUNTY",
                            bounds: CGRect(x: 0.60, y: 0.49, width: 0.15, height: 0.03)),
            ScreenOCR.Block(text: "for information about something called a skunk ape.",
                            bounds: CGRect(x: 0.10, y: 0.44, width: 0.32, height: 0.03)),
        ]
        let merged = ScreenOCR.mergeSentenceBlocks(blocks)
        XCTAssertEqual(merged.count, 2)
        XCTAssertEqual(merged[0].text,
                       "A flyer from a man named Kirk asked for information about something called a skunk ape.")
        XCTAssertEqual(merged[1].text, "MARIANA COUNTY")
    }

    /// Note 2241: prices keep their amount, scraps after them go.
    func testPriceLines() {
        XCTAssertEqual(AppDelegate.cleanReadingLine("$1,153 b"), "$1,153")
        XCTAssertEqual(AppDelegate.cleanReadingLine("$3,024 €"), "$3,024")
        XCTAssertEqual(AppDelegate.cleanReadingLine("12 scored P"), "")
        XCTAssertTrue(AppDelegate.isPriceToken("$1,153"))
        XCTAssertFalse(AppDelegate.isPriceToken("L3"))
    }

    /// Note 2259.
    func testNote2259() {
        XCTAssertEqual(AppDelegate.scrubEmbeddedProfanity(source: "SOULEY KANTÉ", translation: "ソウルイー クソッ！"), "ソウルイー")
        XCTAssertEqual(AppDelegate.scrubEmbeddedProfanity(source: "Shit, man", translation: "クソッ、おい"), "クソッ、おい")
        XCTAssertEqual(AppDelegate.tidyLabelTranslation(source: "VEHICLE", translation: "車！"), "車")
        XCTAssertEqual(AppDelegate.tidyLabelTranslation(source: "MILITARY PISTOL", translation: "ミリタリー ピストル！"), "ミリタリー ピストル")
        XCTAssertEqual(AppDelegate.tidyLabelTranslation(source: "Get down!", translation: "伏せろ！"), "伏せろ！")
        XCTAssertEqual(AppDelegate.cleanReadingLine("Collectible cards can be sold at pawn shops g"),
                       "Collectible cards can be sold at pawn shops")
        let a = AppDelegate.readingTextSet([ScreenOCR.Block(text: "RESUME\nSETTINGS\n$1,153", bounds: .zero)])
        let b = AppDelegate.readingTextSet([ScreenOCR.Block(text: "RESUME\nSETTINGS\n$2,000", bounds: .zero)])
        XCTAssertEqual(AppDelegate.overlap(a, b), 1.0)
    }

    /// Note 2317.
    func testNote2317() {
        XCTAssertEqual(AppDelegate.cleanReadingLine("TEL: 305-555-0156îŚ"), "TEL: 305-555-0156")
        XCTAssertEqual(AppDelegate.cleanReadingLine("#I Map m Game"), "Map / Game")
        XCTAssertEqual(AppDelegate.cleanReadingLine("Café Olé"), "Café Olé")
        XCTAssertTrue(AppDelegate.isSpuriousProfanity(source: "SURDAS", translation: "クソッ"))
    }

    /// Notes 2339 / 2354 / 0009 (code side).
    func testNote0009() {
        XCTAssertEqual(AppDelegate.cleanReadingLine("•O PROTEIN SHAKE"), "PROTEIN SHAKE")
        XCTAssertEqual(AppDelegate.cleanReadingLine("Hi Settings"), "Settings")
        XCTAssertEqual(AppDelegate.cleanReadingLine("Photo Studio di Settings"), "Photo Studio / Settings")
        XCTAssertEqual(AppDelegate.cleanReadingLine("ED AT"), "")
        XCTAssertEqual(AppDelegate.cleanReadingLine("IPPED AT"), "")
        XCTAssertEqual(AppDelegate.cleanReadingLine("Hi there"), "Hi there")
        XCTAssertTrue(AppDelegate.isGarbledPrice("$Ч,660"))
        XCTAssertFalse(AppDelegate.isGarbledPrice("$ABC"))
        XCTAssertEqual(AppDelegate.translateButtonRow("SELECT X BACK"), "選択 X 戻る")
    }

    /// Lines from notes 2339 / 2354 / 0009 against the live dictionary file.
    func testNote0009AgainstDictionary() {
        func resolve(_ raw: String) -> String {
            let cleaned = AppDelegate.cleanReadingLine(raw)
            return AppDelegate.lookupTermForTest(cleaned) ?? AppDelegate.translateButtonRow(cleaned) ?? "<model> \(cleaned)"
        }
        for raw in ["E REMOVE X EXIT O", "A CLOSE", "PUT DOWN O", "PUT DOWN C", "HIDE TEXT A", "SHOOT R2",
                    "› × TURN OFF", "Photo Studio di Settings", "[•] Photo Studio di Settings", "Hi Settings",
                    "LOTTERY", "Juega hoy", "• HOT DOG", "THE RUSTY ANCHOR", "JOYERIA", "EMPEÑOS",
                    "ZEKES GADGETS", "¡TIEMPO DE CERVEZA!", "SO •", "$Ч,660"] {
            print("RESOLVE \(raw) => \(resolve(raw))")
        }
    }

    /// Note 0108: a four-line bubble, one block per line, must join in order.
    func testBubbleLinesJoinInOrder() {
        let lines = ["Mandy's rent just came", "through. See that? I knew",
                     "you could charm her, you", "salty dog!"]
        let geometry = lines.enumerated().map { index, text in
            ScreenOCR.Block(text: text, bounds: CGRect(x: 0.40, y: 0.70 - Double(index) * 0.035,
                                                       width: 0.25, height: 0.03))
        }
        // Reading order that does not follow the lines (as on the phone).
        let blocks = [geometry[0], geometry[2], geometry[1], geometry[3]]
        let merged = ScreenOCR.mergeSentenceBlocks(blocks)
        XCTAssertEqual(merged.map(\.text),
                       ["Mandy's rent just came through. See that? I knew you could charm her, you salty dog!"])
    }

    /// Notes 0109 / 0116 / 0054 (code side).
    func testNote0109() {
        XCTAssertTrue(PlamoTranslator.isEchoedExample(
            input: "Mandy: what does-what does a convict have that I don't have?",
            output: "キー・レントの海辺の場末のバー。"))
        XCTAssertFalse(PlamoTranslator.isEchoedExample(
            input: "Seafront dive bar in Key Lento.", output: "キー・レントにある海辺の場末のバー。"))
        XCTAssertFalse(PlamoTranslator.isEchoedExample(input: "Close the door", output: "ドアを閉じる"))
        XCTAssertEqual(AppDelegate.cleanReadingLine("GIeft"), "")
        XCTAssertEqual(AppDelegate.cleanReadingLine("gRand SETTINGS"), "")
        XCTAssertEqual(AppDelegate.stripSubtitleNoise("Mandy: No! I-I have to know. o").kept,
                       ["Mandy: No! I-I have to know."])
    }

    /// Note 0139.
    func testNote0139() {
        XCTAssertEqual(AppDelegate.translateButtonRow("A SAVE CURRENT OUTFIT A BACK"), "A 今の衣装を保存 A 戻る")
        XCTAssertEqual(AppDelegate.translateButtonRow("WEAR X BACK"), "着る X 戻る")
        XCTAssertEqual(AppDelegate.translateButtonRow("ADD TO TRUNK (1/5) • WEAR X EXIT"),
                       "トランクに入れる (1/5) • 着る X 閉じる")
        XCTAssertEqual(ReadingTranslationCache.key("another ounce of bitch leaves my body."),
                       ReadingTranslationCache.key("Another ounce of  bitch leaves my body"))
    }

    /// Note 0154.
    func testNote0154() {
        XCTAssertEqual(AppDelegate.cleanReadingLine("TO GET"), "")
        let blocks = [
            ScreenOCR.Block(text: "or any Ammu-", bounds: CGRect(x: 0.2, y: 0.50, width: 0.2, height: 0.03)),
            ScreenOCR.Block(text: "Nation • ahead of a job.", bounds: CGRect(x: 0.2, y: 0.45, width: 0.25, height: 0.03)),
        ]
        XCTAssertEqual(ScreenOCR.mergeSentenceBlocks(blocks).map(\.text), ["or any Ammu-Nation • ahead of a job."])
    }

    /// Note 0213: failures are cached, near matches reuse translations.
    func testReadingCacheFailuresAndNearMatches() {
        let cache = ReadingTranslationCache()
        cache.store("", for: "BODY COPY - ISSUE 79")
        XCTAssertEqual(cache.value(for: "BODY COPY - ISSUE 79"), "")
        cache.store("ノーラン・クロケットが早めのワークアウトで気分を盛り上げる。",
                    for: "Nolan Crockett jacks you up with his early morning workout")
        XCTAssertNotNil(cache.value(for: "Nolan Crockett jacks you up with his early mornng workout"))
        XCTAssertNotNil(cache.value(for: "Nolan Crockett jacks you up with his early morning workout."))
        XCTAssertNil(cache.value(for: "Completely different sentence here today"))
    }

    /// Note 0213: panel drops failures, untranslated lines and scraps.
    func testPanelBlocks() {
        let shown = ReadingPanel.panelBlocks([
            (source: "BODY COPY - ISSUE 79", translation: "", bounds: .zero),
            (source: "$569", translation: "$569", bounds: .zero),
            (source: "NG GLORY", translation: "NG 栄光", bounds: .zero),
            (source: "MORNING GLORY", translation: "モーニング・グローリー", bounds: .zero),
            (source: "Hold to quickly view nearby tasks", translation: "長押しで近くのタスクを表示", bounds: .zero),
        ])
        XCTAssertEqual(shown.map(\.translation), ["モーニング・グローリー", "長押しで近くのタスクを表示"])
    }

    /// Note 0213: sound descriptions leave subtitles.
    func testSoundDescriptions() {
        XCTAssertEqual(AppDelegate.stripSubtitleNoise("[glass shatters]\nJason: Get down!").kept, ["Jason: Get down!"])
        XCTAssertEqual(AppDelegate.stripSubtitleNoise("Lucia: Move! [gunshots]").kept, ["Lucia: Move!"])
    }

    /// Notes 0215 / 0227 / 0232.
    func testNotes0215And0227() {
        XCTAssertEqual(AppDelegate.translateButtonRow(
            AppDelegate.cleanReadingLine("STOW LONGARMS • TAKE AMMO PACK (0/3) & TAKE EXPLOSIVES PACK (0/3) O")),
            "長物をしまう • 弾薬パックを取る (0/3) & 爆発物パックを取る (0/3)")
        XCTAssertEqual(AppDelegate.lookupTermForTest(AppDelegate.cleanReadingLine("• O THROB PROTEIN BAR")),
                       "THROB プロテインバー")
        let page = [ScreenOCR.Block(text: "MORNING GLORY", bounds: .zero),
                    ScreenOCR.Block(text: "Nolan Crockett jacks you with his early workout", bounds: .zero),
                    ScreenOCR.Block(text: "CLOSE\nNEXT PAGE", bounds: .zero),
                    ScreenOCR.Block(text: "SCROLL • HIDE TEXT • PUT BACK O", bounds: .zero),
                    ScreenOCR.Block(text: "$569", bounds: .zero)]
        XCTAssertTrue(AppDelegate.isBookScreen(page))
        XCTAssertEqual(AppDelegate.bookContentBlocks(page).map(\.text),
                       ["MORNING GLORY", "Nolan Crockett jacks you with his early workout"])
        XCTAssertFalse(AppDelegate.isBookScreen([ScreenOCR.Block(text: "SETTINGS\nBACK", bounds: .zero)]))
        XCTAssertFalse(AppDelegate.worthShowing([(source: "Alliste", translation: "アリステ", bounds: .zero)]))
        XCTAssertTrue(AppDelegate.worthShowing([(source: "Hold to quickly view nearby tasks", translation: "長押しで…", bounds: .zero)]))
        // Addendum 9: a column of three short menu labels is a menu,
        // not fragments; two labels alone still are not enough.
        XCTAssertTrue(AppDelegate.worthShowing([(source: "Game", translation: "ゲーム", bounds: .zero),
                                                (source: "Store", translation: "店", bounds: .zero),
                                                (source: "Help", translation: "ヘルプ", bounds: .zero)]))
        XCTAssertFalse(AppDelegate.worthShowing([(source: "Game", translation: "ゲーム", bounds: .zero),
                                                 (source: "Store", translation: "店", bounds: .zero)]))
    }

    /// Note 0233.
    func testNote0233Terms() {
        let cases = ["HOTTEST GYM": "最高にホットなジム", "BODY COPY": "ボディ・コピー", "SELFIE (R3": "セルフィー",
                     "SKINDECENT": "スキンデセント", "L DYNAMIX FITNESS": "ダイナミクス・フィットネス",
                     "LaRouche on Giving Geriatrics a Glow-Up": "ラルーシュ、お年寄りを輝かせる"]
        for (source, expected) in cases {
            XCTAssertEqual(AppDelegate.lookupTermForTest(AppDelegate.cleanReadingLine(source)), expected, source)
        }
    }

    func testLineFailureMemory() {
        let t = PlamoTranslator(modelURL: URL(fileURLWithPath: "/nonexistent"))
        XCTAssertFalse(t.recentlyFailed("L DYNAMIX FITNESS"))
        t.rememberFailedLine("L DYNAMIX FITNESS")
        XCTAssertTrue(t.recentlyFailed("l dynamix  fitness"))
        XCTAssertFalse(t.recentlyFailed("..."))
    }

    /// Note 0733 (misuzu layout).
    func testMisuzuLayoutRules() {
        XCTAssertEqual(ReadingLayout.panelLine(source: "Cal\nKeep it down. 10 more minutes.",
                                               translation: "カル\n控えめに。あと10分。"),
                       "カル：控えめに。あと10分。")
        XCTAssertEqual(ReadingLayout.panelLine(source: "Keep it down.\nTen more minutes.",
                                               translation: "静かに。\nあと10分。"),
                       "静かに。 あと10分。")
        XCTAssertTrue(ReadingLayout.looksLikeName("Lucia (Yolanda's phone)"))
        XCTAssertFalse(ReadingLayout.looksLikeName("Sorry Shirley we'll keep it down."))
        let sns = ["Comments", "@fitnesswithkevin\nFUCK YEAH!!", "@ALPHABOLIC_OFFICIAL\nYou guys, please calm down."]
        XCTAssertEqual(AppDelegate.readingLayoutKind(sns), .snsChips)
        XCTAssertEqual(AppDelegate.readingLayoutKind(["Messages", "Cal\nKeep it down."]), .messagesPanel)
        XCTAssertEqual(AppDelegate.readingLayoutKind(["Donnie\nWe hate it.", "Cal\nKeep it down."]), .messagesPanel)
        XCTAssertEqual(AppDelegate.readingLayoutKind(["SETTINGS", "Audio and Display options"]), .panelAndChips)
        XCTAssertEqual(ReadingLayout.withoutHandles("@mikey_fits\n筋肉こそ正義！！"), "筋肉こそ正義！！")
        // A full page fits the two columns at a reading size, nothing cut.
        let layout = ReadingLayout.bookLayout(paragraphs: PanelBurnInRenderTests.bookPage, pending: false,
                                              box: NSSize(width: 1830, height: 1004), growRight: false)
        XCTAssertTrue(layout.fits)
        XCTAssertGreaterThanOrEqual(layout.fontSize, 22)
        // A page too long even at the floor size runs on (window scrolls).
        let long = ReadingLayout.bookLayout(paragraphs: Array(repeating: PanelBurnInRenderTests.bookPage, count: 8).flatMap { $0 },
                                            pending: true, box: NSSize(width: 900, height: 500), growRight: true)
        XCTAssertGreaterThan(long.neededHeight, 500)
    }

    /// Note 0746: reading prompt, tone, keys, icon lines, context slang.
    func testNote0746PromptAndRules() {
        let prompt = ReadingPrompt(atmosphere: ReadingPrompt.defaultAtmosphere, tone: .mild, engine: .plamo)
        let system = prompt.plamoSystemMessage(for: "Hold LMB and press [E] with Shift", conditional: [
            PlamoTranslator.ConditionalSlang(from: "cap", meaning: "嘘", note: "帽子なら帽子")])
        XCTAssertTrue(system.hasPrefix("[plamo-translate]\n"))
        XCTAssertTrue(system.contains("glossary=LMB => 左クリック\n"))
        XCTAssertTrue(system.contains("glossary=[E] => [E]\n"))
        XCTAssertTrue(system.contains("glossary=Shift => Shift\n"))
        XCTAssertTrue(system.contains("\n---\n舞台は現代アメリカ"))
        XCTAssertTrue(system.contains("little man"))
        XCTAssertTrue(system.contains("「cap」は文脈に合うときだけ「嘘」の意味"))
        XCTAssertTrue(system.contains("一人称は、男性と分かる話者のセリフだけ「俺」"))
        XCTAssertTrue(system.contains("ジェイソン（Jason）"))
        XCTAssertFalse(ReadingPrompt.keyGlossary(for: "Shifty guy").contains { $0.0 == "Shift" })
        XCTAssertEqual(ReadingPrompt.applyTone("そのチンコをしまえ", tone: .mild), "そのアレをしまえ")
        XCTAssertEqual(ReadingPrompt.applyTone("そのチンコをしまえ", tone: .original), "そのチンコをしまえ")
        XCTAssertEqual(AppDelegate.cleanReadingLine("★"), "")
        XCTAssertEqual(AppDelegate.cleanReadingLine("Q"), "")
        XCTAssertEqual(AppDelegate.cleanReadingLine("[E]"), "[E]")
        XCTAssertEqual(AppDelegate.lookupTermForTest("[E]"), "[E]")
        XCTAssertEqual(AppDelegate.lookupTermForTest("LMB"), "左クリック")
        XCTAssertEqual(AppDelegate.lookupTermForTest("RMB"), "右クリック")
        let translator = PlamoTranslator(modelURL: URL(fileURLWithPath: "/nonexistent"))
        XCTAssertEqual(translator.conditionalSlang(in: "No more cap, man").map(\.from), ["cap"])
        XCTAssertEqual(translator.conditionalSlang(in: "Call the twelve").map(\.from), ["twelve"])
        XCTAssertTrue(translator.conditionalSlang(in: "Capital city").isEmpty)
    }

    func testGemmaOutputCleanup() {
        XCTAssertEqual(GemmaEngine.stripThinking("人生の盛り<image|>を過ぎた"), "人生の盛りを過ぎた")
        XCTAssertEqual(GemmaEngine.stripThinking("<|channel>考え中<channel|>訳文"), "訳文")
        XCTAssertEqual(GemmaEngine.stripThinking("A<B と C>D"), "A<B と C>D")
    }

    /// The user's engine decision after 0746: books on Gemma, the rest on Plamo, by default.
    func testBookGemmaDefault() {
        let defaults = UserDefaults(suiteName: "engine-test-\(UUID().uuidString)")!
        let prompt = ReadingPrompt.current(defaults)
        XCTAssertEqual(prompt.engine, .bookGemma)
        XCTAssertEqual(prompt.resolved(book: true).engine, .gemma)
        XCTAssertEqual(prompt.resolved(book: false).engine, .plamo)
        defaults.set("plamo", forKey: ReadingPrompt.engineKey)
        XCTAssertEqual(ReadingPrompt.current(defaults).resolved(book: true).engine, .plamo)
        defaults.set("gemma", forKey: ReadingPrompt.engineKey)
        XCTAssertEqual(ReadingPrompt.current(defaults).resolved(book: false).engine, .gemma)
    }

    /// Note 1025: few-shot pairs and the rulebook are data; DEA slang.
    func testNote1025DataFiles() throws {
        let data = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("data")
        let pairs = PlamoTranslator.loadFewShot(from: data.appendingPathComponent("fewshot.json"))
        XCTAssertEqual(pairs.count, 328)   // 58 pairs at 1025, +2 at 2352 P1-9, +18 at addendum 7, +1 at addendum 8, +1 at addendum 11, +3 at addendum 20, +5 live fixes 2026-12-03 (Thu), +1 at addendum 23 follow-up, +1 Mattia live fix 2026-12-03 (Thu), +19 review fixes 2026-12-08 (Tue), +2 at addendum 34
        // Addendum 27 tripwire: the subtitle prompt is every pair,
        // templated -- 286 messages measured 4,677 tokens (~16/message).
        // The Plamo server context is 16,384 (PlamoTranslator.start);
        // 800 messages is roughly 13,000 tokens, leaving room for the
        // input line and the reply. If this fires, raise the context
        // there instead of letting subtitles fail silently again.
        XCTAssertLessThanOrEqual(pairs.count, 800)
        XCTAssertEqual(pairs.first?["content"], "Manager: Please, no... don't do this to me!")
        XCTAssertTrue(pairs.contains { $0["content"] == "スキューバ一式、船に置いてきたぜ。いい狩りをな！" })
        XCTAssertTrue(pairs.contains { $0["content"] == "ジェイソン：文句なしだろ。" })
        XCTAssertTrue(pairs.contains { $0["content"] == "ブライアン：やあ……今日の主役は君だな。ルシアだろ？" })
        XCTAssertTrue(pairs.contains { $0["content"] == "ルシア：もうやめて……銀行で待ち合わせして、いい？ハイウェイ沿いにフリーサがあるわ。" })
        XCTAssertEqual(pairs.last?["content"], "ジェイソン：おはよう。")
        // The synced copy the app reads is the same file.
        XCTAssertEqual(PlamoTranslator.fewShotExamples, pairs)

        let rules = ReadingRules.load(from: data.appendingPathComponent("reading-rules.txt"))
        XCTAssertEqual(rules.firstPerson, "一人称は、男性と分かる話者のセリフだけ「俺」、それ以外は「私」にする（なるべく省く）。")
        XCTAssertEqual(rules.mildReplacements.count, 14)
        XCTAssertEqual(rules.mouse.map(\.0), ["LMB", "RMB", "MMB"])
        XCTAssertEqual(rules.keyNames, ["Shift", "Ctrl", "Alt", "Tab", "Esc", "Enter", "Space"])
        // The Gemma prompt is byte-for-byte what the code produced before 1025.
        let prompt = ReadingPrompt(atmosphere: "雰囲気", tone: .mild, engine: .gemma)
        let cap = PlamoTranslator.ConditionalSlang(from: "cap", meaning: "嘘", note: "帽子")
        let before = """
        あなたはゲーム画面の英語を日本語に訳す翻訳者です。訳文だけを出力してください。説明・注釈・原文は書かないこと。
        入力の各行を、同じ順で同じ行数の日本語に訳すこと（1行に1行）。
        人名・店名・商品名はカタカナにする。キー表記（[E]、Shift など）は原文のまま残す。
        作品の雰囲気:
        雰囲気
        \(ReadingPrompt.characterLine)
        \(rules.priorities)
        一人称は、男性と分かる話者のセリフだけ「俺」、それ以外は「私」にする（なるべく省く）。
        性器などの直接的な表現は婉曲に言い換える（配信向け）。
        「cap」は文脈に合うときだけ「嘘」の意味（帽子）。
        """ + "\n用語: LMB＝左クリック"
        XCTAssertEqual(prompt.gemmaSystemPrompt(for: "Hold LMB", conditional: [cap], rules: rules), before)
        XCTAssertEqual(ReadingPrompt.applyTone("チンコ", tone: .mild, rules: rules), "アレ")

        let translator = PlamoTranslator(modelURL: URL(fileURLWithPath: "/nonexistent"))
        let found = translator.conditionalSlang(in: "We moving two bricks of Snow, and a brick wall.")
        XCTAssertTrue(found.contains { $0.from == "bricks" })
        XCTAssertTrue(found.contains { $0.from == "Brick" && $0.meaning == "麻薬のブロック（1kg分）" })
        XCTAssertTrue(found.contains { $0.from == "Snow" })
        XCTAssertLessThanOrEqual(translator.conditionalSlang(in: String(repeating: "work girl boy white candy food love ", count: 5)).count, 8)
        // Speed: the ~2,100-entry lookup on a long line.
        let line = "Hey Jason. You good? I saw those assholes come at you outside the store and just wanted to say I'll go on record."
        let start = Date()
        for _ in 0..<200 { _ = translator.conditionalSlang(in: line) }
        XCTAssertLessThan(Date().timeIntervalSince(start) / 200, 0.002)
    }

    /// Note 1035 A1/A3/B8.
    func testNote1035Rules() {
        XCTAssertEqual(AppDelegate.lookupTermForTest(AppDelegate.cleanReadingLine("EXIT ONLY")), "出口専用")
        XCTAssertEqual(AppDelegate.lookupTermForTest(AppDelegate.cleanReadingLine("EXIT")), "閉じる")
        XCTAssertEqual(AppDelegate.lookupTermForTest(AppDelegate.cleanReadingLine("PARK HERE")), "ここに駐車")
        XCTAssertEqual(AppDelegate.lookupTermForTest(AppDelegate.cleanReadingLine("NO PARKING")), "駐車禁止")
        XCTAssertEqual(AppDelegate.lookupTermForTest(AppDelegate.cleanReadingLine("WORK FOR KENTON")), "ケントンの仕事をする")
        XCTAssertEqual(AppDelegate.lookupTermForTest(AppDelegate.cleanReadingLine("DISABLE AUTO DRIVE O")), "自動運転をオフ")
        XCTAssertEqual(AppDelegate.lookupTermForTest(AppDelegate.cleanReadingLine("CARL CHANT")), "カール・チャント")
        XCTAssertEqual(AppDelegate.lookupTermForTest(AppDelegate.cleanReadingLine("South Vice-Dale County")), "サウス・ヴァイスデール郡")
        XCTAssertEqual(AppDelegate.lookupTermForTest("new levels of leonida unlocked"), "レオナイダの新境地、解禁")
        XCTAssertEqual(AppDelegate.lookupTermForTest("WANTED FOR SHITTING EVERYWHERE 'THE SHIT BEAST' 999-BAD-GUYS"),
                       "指名手配：所かまわずクソをした罪で「クソの獣」 999-BAD-GUYS")
        // OCR fixes (data/ocr-fixes.json), whole tokens only.
        XCTAssertEqual(OCRFixes.apply("PSS * Extra", table: ["PSS": "PS+", "NARNING": "WARNING"]), "PS+ * Extra")
        XCTAssertEqual(OCRFixes.apply("NARNING!", table: ["NARNING": "WARNING"]), "WARNING!")
        XCTAssertEqual(OCRFixes.apply("PSSST", table: ["PSS": "PS+"]), "PSSST")
        XCTAssertEqual(AppDelegate.lookupTermForTest(AppDelegate.cleanReadingLine("PSS * Extra")), "PS Plus エクストラ")
        XCTAssertEqual(AppDelegate.cleanReadingLine("NARNING"), "WARNING")
        // B8: the 07:48 sign screen is not a message screen; phone threads still are.
        XCTAssertEqual(AppDelegate.readingLayoutKind(["NARNING\nPARK HERE® DO NOT", "NO\nSMOKING"]), .panelAndChips)
        XCTAssertEqual(AppDelegate.readingLayoutKind(["Donnie\nWe hate it.", "Cal\nKeep it down."]), .messagesPanel)
        // A2: normalization for the subtitle cache.
        XCTAssertEqual(SubtitleTranslationCache.key("Cal: So, uh -- why?"), SubtitleTranslationCache.key("cal so uh why"))
    }

    /// Note 1113: youth and gang slang.
    func testNote1113YouthAndGangSlang() {
        let translator = PlamoTranslator(modelURL: URL(fileURLWithPath: "/nonexistent"))
        XCTAssertEqual(translator.normalizeSlang("Bro got the rizz, icl."), "Bro got the charm, I can't lie.")
        XCTAssertEqual(translator.normalizeSlang("bffr"), "be for real")
        let found = translator.conditionalSlang(in: "He packing a gat in the hood, that fit is fire")
        XCTAssertTrue(found.contains { $0.from == "packing" && $0.meaning == "銃を持っている" })
        XCTAssertTrue(found.contains { $0.from == "hood" })
        let fire = translator.conditionalSlang(in: "fire").first
        XCTAssertTrue(fire?.note.contains("若者言葉では「最高・イケてる」") ?? false)
        // One- and two-letter forms are not taken (L, W, OG would match everywhere).
        XCTAssertTrue(translator.conditionalSlang(in: "W L OG").isEmpty)
        // Ordinary text is left alone.
        XCTAssertEqual(translator.normalizeSlang("The baddie is in the house."), "The baddie is in the house.")
    }

    /// Note 2352: control window, prompts, prices, scraps, controls, chips.
    func testNote2352Rules() {
        // P0-1: a saved frame taller than the screen is brought inside it.
        let visible = NSRect(x: 0, y: 25, width: 1440, height: 875)
        let f = AppDelegate.clampedFrame(NSRect(x: 100, y: -200, width: 520, height: 1400), to: visible)
        XCTAssertTrue(visible.contains(f))
        XCTAssertEqual(f.height, 875)
        // P0-6: button prompts anywhere; navigation is not a prompt.
        XCTAssertEqual(AppDelegate.buttonPromptAction("A CLOSE", standalone: true), "CLOSE")
        XCTAssertEqual(AppDelegate.buttonPromptAction("□ STOW BAG", standalone: false), "STOW BAG")
        XCTAssertEqual(AppDelegate.buttonPromptAction("STOW BAG", standalone: true), "STOW BAG")
        XCTAssertNil(AppDelegate.buttonPromptAction("SEND ×", standalone: true))
        XCTAssertNil(AppDelegate.buttonPromptAction("SCROLL B", standalone: true))
        XCTAssertNil(AppDelegate.buttonPromptAction("Close the door now please", standalone: true))
        XCTAssertNil(AppDelegate.buttonPromptAction("TAKE STASH BAG ($8,240) AND MORE", standalone: false))
        // P1-9: priced labels, demand, lockup.
        XCTAssertEqual(AppDelegate.lookupTermForTest("STOW STASH BAG ($1,280)"), "スタッシュバッグをしまう ($1,280)")
        XCTAssertEqual(AppDelegate.lookupTermForTest("TAKE STASH BAG ($8,240)"), "スタッシュバッグを取る ($8,240)")
        XCTAssertEqual(AppDelegate.lookupTermForTest("$1,280 VERY LOW"), "$1,280 需要：非常に低い")
        XCTAssertEqual(AppDelegate.lookupTermForTest("VERY LOW"), "需要：非常に低い")
        XCTAssertEqual(AppDelegate.lookupTermForTest("Brian's lockup"), "ブライアンの保管庫")
        XCTAssertTrue(PlamoTranslator.fewShotExamples.contains { $0["content"] == "よう、ジェイソン！調子はどうだ？" })
        // P1-7: scraps out, real lines in.
        XCTAssertTrue(AppDelegate.isReadingScrap("my rum i..."))
        XCTAssertTrue(AppDelegate.isReadingScrap("Cal up the kusty wnen sne's out."))
        XCTAssertTrue(AppDelegate.isReadingScrap("( lai) 123 km"))
        XCTAssertTrue(AppDelegate.isReadingScrap("cottoniou"))
        XCTAssertFalse(AppDelegate.isReadingScrap("Don't clog the toilet"))
        XCTAssertFalse(AppDelegate.isReadingScrap("We finna slide on them tonight"))
        XCTAssertFalse(AppDelegate.isReadingScrap("I know her name bro! Yo, is just reading about it! Leonida Governor...", phone: true))
        XCTAssertTrue(AppDelegate.isReadingScrap("I know her name bro! Yo, is just reading about it! Leonida Governor..."))
        XCTAssertTrue(AppDelegate.isCutPreviewLine("my rum i..."))
        XCTAssertFalse(AppDelegate.isCutPreviewLine("Jason: Not goin'... anywhere..."))
        // P1-8: controls are not read.
        XCTAssertTrue(AppDelegate.isControlLabelBlock("SCROLL B"))
        XCTAssertTrue(AppDelegate.isControlLabelBlock("SEND ×\nBACK O"))
        XCTAssertTrue(AppDelegate.isControlLabelBlock("SET DESTINATION ×"))
        XCTAssertFalse(AppDelegate.isControlLabelBlock("New messages"))
        let readable = AppDelegate.readableBlocks([
            ScreenOCR.Block(text: "SCROLL B", bounds: CGRect(x: 0.9, y: 0.1, width: 0.05, height: 0.02)),
            ScreenOCR.Block(text: "Don't clog the toilet", bounds: CGRect(x: 0.4, y: 0.5, width: 0.1, height: 0.02)),
            ScreenOCR.Block(text: "Edge cut line", bounds: CGRect(x: 0.0, y: 0.5, width: 0.1, height: 0.02))])
        XCTAssertEqual(readable.map(\.text), ["Don't clog the toilet"])
        // P0-3: a screen that only grew is the same screen.
        XCTAssertEqual(AppDelegate.containment(["a", "b", "c"], in: ["a", "b", "c", "d", "e"]), 1)
        // P0-4: a chip must touch its text.
        let video = NSRect(x: 0, y: 0, width: 1600, height: 900)
        XCTAssertTrue(ReadingOverlayWindow.isNearForTest(NSRect(x: 106, y: 100, width: 50, height: 20), NSRect(x: 0, y: 100, width: 100, height: 20), video))
        XCTAssertFalse(ReadingOverlayWindow.isNearForTest(NSRect(x: 600, y: 100, width: 50, height: 20), NSRect(x: 0, y: 100, width: 100, height: 20), video))
    }

    /// Addendum 4 (00:32): every line of a prompt stack, no empty lines.
    func testAddendum4Prompts() {
        // TAUNT under TALK: a prompt whether its glyph was read as a symbol or not.
        XCTAssertEqual(AppDelegate.buttonPromptAction("TAUNT ○", standalone: false), "TAUNT")
        XCTAssertEqual(AppDelegate.buttonPromptAction("TAUNT Y", standalone: false), "TAUNT")
        XCTAssertEqual(AppDelegate.buttonPromptAction("TALK 8", standalone: false), "TALK")
        XCTAssertEqual(AppDelegate.buttonPromptAction("TALK &", standalone: false), "TALK")
        XCTAssertEqual(AppDelegate.buttonPromptAction("DECLINE C", standalone: false), "DECLINE")
        // An unknown word next to a real symbol is still a prompt; a name with L2 is not.
        XCTAssertEqual(AppDelegate.buttonPromptAction("SERENADE ×", standalone: false), "SERENADE")
        XCTAssertNil(AppDelegate.buttonPromptAction("MANDY (L2)", standalone: false))
        // Addendum 9: BACK beside a real glyph is a prompt too (the
        // pause menu's bottom-right cluster, user photo 2026-12-02).
        XCTAssertEqual(AppDelegate.buttonPromptAction("BACK ○", standalone: false), "BACK")
        // Addendum 9: dialogue choices are sentences/names with a hint.
        XCTAssertEqual(AppDelegate.dialogueChoiceText("HOW YOU BEEN? ✕"), "HOW YOU BEEN?")
        XCTAssertEqual(AppDelegate.dialogueChoiceText("HOW YOU BEEN? X"), "HOW YOU BEEN?")
        XCTAssertEqual(AppDelegate.dialogueChoiceText("THINK IT'LL SELL? □"), "THINK IT'LL SELL?")
        XCTAssertEqual(AppDelegate.dialogueChoiceText("MS. SHARLEEN L2"), "MS. SHARLEEN")
        XCTAssertNil(AppDelegate.dialogueChoiceText("LEONIDA STRAITS"))
        XCTAssertNil(AppDelegate.dialogueChoiceText("How you been? ✕"))
        // Addendum 8: on the phone, SELECT/EXIT beside real glyphs are prompts.
        XCTAssertEqual(AppDelegate.buttonPromptAction("SELECT ✕", standalone: false), "SELECT")
        XCTAssertEqual(AppDelegate.buttonPromptAction("EXIT ○", standalone: false), "EXIT")
        XCTAssertNil(AppDelegate.buttonPromptAction("SELECT", standalone: false))
        XCTAssertEqual(AppDelegate.promptCore("TALK Y"), "TALK")
        XCTAssertEqual(AppDelegate.promptCore("DECLINE C"), "DECLINE")
        // Prompt words fixed in the dictionary.
        XCTAssertEqual(AppDelegate.lookupTermForTest("TAUNT"), "挑発する")
        XCTAssertEqual(AppDelegate.lookupTermForTest("DROP"), "落とす")
        XCTAssertEqual(AppDelegate.lookupTermForTest("LOOT"), "奪う")
        XCTAssertEqual(AppDelegate.lookupTermForTest("PICK UP"), "拾う")
        XCTAssertEqual(AppDelegate.lookupTermForTest("TALK"), "トーク")
        XCTAssertEqual(AppDelegate.lookupTermForTest("DECLINE"), "断る")
        XCTAssertEqual(AppDelegate.lookupTermForTest("PUT DOWN"), "置く")
        XCTAssertEqual(AppDelegate.lookupTermForTest("CLOSE"), "閉じる")
    }

    /// Addendum 5 (01:00): training HUD, counters, units, workout prompts.
    func testAddendum5Gameplay() {
        XCTAssertTrue(AppDelegate.isCounterLine("REPS 1/3"))
        XCTAssertTrue(AppDelegate.isCounterLine("REPS"))
        XCTAssertTrue(AppDelegate.isCounterLine("+1 rep ++"))
        XCTAssertFalse(AppDelegate.isCounterLine("Report to the gym"))
        // The 00:58 training frame (as the OCR read it) is gameplay; a pause menu is not.
        let training = ["1.41 km", "REPS", "+1 rep ++ gr", "LOWER 12) 12)", "PUT DOWN O"]
            .map { ScreenOCR.Block(text: $0, bounds: .zero) }
        XCTAssertTrue(AppDelegate.isGameplayScreen(training))
        let pause = ["MAP", "BRIEF", "STATS", "SETTINGS", "PHOTO STUDIO", "Help"].map { ScreenOCR.Block(text: $0, bounds: .zero) }
        XCTAssertFalse(AppDelegate.isGameplayScreen(pause))
        XCTAssertEqual(AppDelegate.buttonPromptAction("LOWER 12) 12)", standalone: false), "LOWER")
        XCTAssertEqual(AppDelegate.buttonPromptAction("LIFT • ®", standalone: false), "LIFT")
        XCTAssertEqual(AppDelegate.cleanReadingLine("1.41 km"), "1.41 km")
        XCTAssertEqual(AppDelegate.lookupTermForTest("LOWER"), "下ろす")
        XCTAssertEqual(AppDelegate.lookupTermForTest("RELEASE"), "離す")
        XCTAssertEqual(AppDelegate.lookupTermForTest("LIFT"), "持ち上げる")
        XCTAssertEqual(AppDelegate.lookupTermForTest("GET UP"), "起き上がる")
        XCTAssertEqual(AppDelegate.lookupTermForTest("PULL-UPS"), "懸垂")
        XCTAssertTrue(AppDelegate.isReadingScrap("REPS 2/3"))
    }

    /// Addendum 6 (01:04): the phone's messages split the same way each time.
    func testAddendum6PhoneMessages() {
        // Andy's message as lines: the heading stays apart, the fragment joins.
        let lines = [
            ScreenOCR.Block(text: "New message", bounds: CGRect(x: 0.40, y: 0.60, width: 0.10, height: 0.025)),
            ScreenOCR.Block(text: "hey it's andy. just ask for", bounds: CGRect(x: 0.40, y: 0.565, width: 0.16, height: 0.025)),
            ScreenOCR.Block(text: "me when u get here and", bounds: CGRect(x: 0.40, y: 0.532, width: 0.16, height: 0.025)),
            ScreenOCR.Block(text: "we'll grab the clothes from", bounds: CGRect(x: 0.40, y: 0.499, width: 0.16, height: 0.025)),
            ScreenOCR.Block(text: "my car.", bounds: CGRect(x: 0.40, y: 0.466, width: 0.05, height: 0.025)),
        ]
        let messages = AppDelegate.phoneBlocks(lines).map(\.text)
        XCTAssertEqual(messages, ["New message",
                                  "hey it's andy. just ask for\nme when u get here and\nwe'll grab the clothes from\nmy car."])
        // The fragment "my car." alone, a little further down, still joins its message.
        let gapped = AppDelegate.phoneBlocks([
            ScreenOCR.Block(text: "we'll grab the clothes from", bounds: CGRect(x: 0.40, y: 0.50, width: 0.16, height: 0.025)),
            ScreenOCR.Block(text: "my car.", bounds: CGRect(x: 0.40, y: 0.455, width: 0.05, height: 0.025))])
        XCTAssertEqual(gapped.count, 1)
        XCTAssertEqual(AppDelegate.lookupTermForTest("A Messages encrypted"), "メッセージは暗号化されています")
        XCTAssertEqual(AppDelegate.lookupTermForTest("& Messages encrypted"), "メッセージは暗号化されています")
    }

    /// Addendum 6: a message read slightly differently keeps its memory.
    func testPhoneMemoryMatching() {
        let memory = ["hey it s andy just ask for me when u get here and", "we ll grab the clothes from my car", "manatee s rest"]
        XCTAssertEqual(AppDelegate.matchMemoryKey("cy is andy just ask for me when u get here and", in: memory), memory[0])
        XCTAssertEqual(AppDelegate.matchMemoryKey("hey it's andy. just ask for me wh", in: memory), memory[0])
        XCTAssertEqual(AppDelegate.matchMemoryKey("do the clothes from my car", in: memory), memory[1])
        XCTAssertNil(AppDelegate.matchMemoryKey("see you at the gym tomorrow", in: memory))
        XCTAssertTrue(AppDelegate.overlapsVertically(CGRect(x: 0.4, y: 0.5, width: 0.2, height: 0.06),
                                                     CGRect(x: 0.42, y: 0.52, width: 0.05, height: 0.025)))
        XCTAssertFalse(AppDelegate.overlapsVertically(CGRect(x: 0.4, y: 0.5, width: 0.2, height: 0.06),
                                                      CGRect(x: 0.42, y: 0.40, width: 0.05, height: 0.025)))
    }

    /// Addendum 7.
    func testAddendum7() {
        // Item 1: the plate above the English, and at least 2.5 s on screen.
        XCTAssertGreaterThan(OverlayWindow.plateBottom(subtitleTop: 0.12, height: 1080), 0.12 * 1080)
        XCTAssertEqual(DisplaySettings.minimumHold(for: "はい", factor: 1), 2.5)
        XCTAssertGreaterThan(DisplaySettings.minimumHold(for: String(repeating: "あ", count: 40), factor: 1), 2.5)
        // Item 2: sound descriptions and credits are not subtitles.
        XCTAssertTrue(AppDelegate.isSoundDescription("[♪ Had a Dad - Jane's Addiction ♪]"))
        XCTAssertTrue(AppDelegate.isSoundDescription("♪ Had a Dad - Jane's Addiction"))
        XCTAssertTrue(AppDelegate.isSoundDescription("[music ends"))
        XCTAssertTrue(AppDelegate.isSoundDescription("urinating"))
        XCTAssertFalse(AppDelegate.isSoundDescription("Cal: Music ends when the cops show up."))
        XCTAssertTrue(AppDelegate.isCreditLine("Based on an original idea by"))
        XCTAssertTrue(AppDelegate.isCreditLine("Directed by Johannes Zuch"))
        let credits = AppDelegate.stripSubtitleNoise("Based on an original idea by\nJOHANNES ZUCH")
        XCTAssertTrue(credits.kept.isEmpty)
        let speech = AppDelegate.stripSubtitleNoise("Jason: [sighs] Let's go.\n[♪ music ♪]")
        XCTAssertEqual(speech.kept, ["Jason: Let's go."])
        // Item 3: English left in the Japanese is caught; names and keys are not.
        XCTAssertEqual(PlamoTranslator.leftoverEnglish(input: "starting all the paperwork", output: "手続きを全部 starting されてるのよ"), ["starting"])
        XCTAssertTrue(PlamoTranslator.leftoverEnglish(input: "Meet Brian at Shift", output: "Brian に Shift で会え").isEmpty)
        XCTAssertEqual(PlamoTranslator.fixKnownSpeakers(source: "Brian: You got your gun on you?", output: "ジェイソン：銃を持ってるのか？"),
                       "ブライアン：銃を持ってるのか？")
        XCTAssertEqual(PlamoTranslator.speakerOf("Brian: Do what now?"), "Brian")
        XCTAssertNil(PlamoTranslator.speakerOf("and then one day"))
        XCTAssertTrue(PlamoTranslator.nearlySame("ブライアン：ああ、もちろんだ。", "ブライアン：ああ、もちろんだ！"))
        // Item 4: the priorities are in the rulebook and the reading context.
        XCTAssertTrue(ReadingRules.current.priorities.contains("辞書"))
        XCTAssertEqual(AppDelegate.lookupTermForTest("Poverty Flippers"), "ポバティ・フリッパーズ")
    }

    /// Addendum 10 (2026-12-02 (Wed) evening): the phone display.
    func testAddendum10Phone() {
        // Separator and contact-header shapes.
        XCTAssertTrue(AppDelegate.isPhoneSeparator("New message"))
        XCTAssertTrue(AppDelegate.isPhoneSeparator("New message:"))
        XCTAssertFalse(AppDelegate.isPhoneSeparator("A new message from Cal"))
        XCTAssertTrue(AppDelegate.isContactHeaderLine("Lucia (Yolanda phone)"))
        XCTAssertTrue(AppDelegate.isContactHeaderLine("Mandy"))
        XCTAssertFalse(AppDelegate.isContactHeaderLine("Jason called me"))
        XCTAssertFalse(AppDelegate.isContactHeaderLine("Outside living better than"))
        XCTAssertFalse(AppDelegate.isContactHeaderLine("PERSON unlike you. Just"))
        // A contact header glued to a message splits off as its own block.
        let glued = AppDelegate.phoneBlocks([
            ScreenOCR.Block(text: "Lucia (Yolanda phone)\nOutside living better than\nmost people I know",
                            bounds: CGRect(x: 0.40, y: 0.55, width: 0.16, height: 0.075))])
        XCTAssertEqual(glued.map(\.text), ["Lucia (Yolanda phone)",
                                           "Outside living better than\nmost people I know"])
        // A separator line inside a message block is removed.
        let withSeparator = AppDelegate.phoneBlocks([
            ScreenOCR.Block(text: "New message\nMe again. Can't wait to get\ntf out of here!!!",
                            bounds: CGRect(x: 0.40, y: 0.45, width: 0.16, height: 0.075))])
        XCTAssertEqual(withSeparator.map(\.text), ["Me again. Can't wait to get\ntf out of here!!!"])
        // A bubble cut in two that resumes in emphasis caps is one
        // bubble again (Mandy, live 2026-12-02 (Wed)).
        let cut = AppDelegate.phoneBlocks([
            ScreenOCR.Block(text: "You think you're a nice guy\nbecause you do the bare\nminimum but you're actually\nan insecure evil weirdo. If\nyou weren't such a loser I'd\ncut all your fingers off so\nI'm a GOOD",
                            bounds: CGRect(x: 0.40, y: 0.42, width: 0.16, height: 0.20)),
            ScreenOCR.Block(text: "PERSON unlike you. Just\nlet it go. You already lost\nme",
                            bounds: CGRect(x: 0.40, y: 0.345, width: 0.16, height: 0.07))])
        XCTAssertEqual(cut.count, 1)
        XCTAssertTrue(cut[0].text.contains("PERSON unlike you."))
        XCTAssertTrue(cut[0].text.hasSuffix("me"))
        // Two real bubbles a full line apart stay two.
        let two = AppDelegate.phoneBlocks([
            ScreenOCR.Block(text: "See you at the gym",
                            bounds: CGRect(x: 0.40, y: 0.55, width: 0.16, height: 0.025)),
            ScreenOCR.Block(text: "Bring the thing tomorrow morning",
                            bounds: CGRect(x: 0.40, y: 0.475, width: 0.16, height: 0.025))])
        XCTAssertEqual(two.count, 2)
        // Translation residue: a trailing source scrap is dropped;
        // a clean translation is untouched.
        XCTAssertEqual(AppDelegate.cleanReadingTranslation("お前とは違う人間だ。もういい。\nme"),
                       "お前とは違う人間だ。もういい。")
        XCTAssertEqual(AppDelegate.cleanReadingTranslation("ピニャ・コラーダ ($14)"), "ピニャ・コラーダ ($14)")
        XCTAssertEqual(AppDelegate.cleanReadingTranslation("了解。"), "了解。")
    }

    // Addendum 11 (2026-12-02 (Wed)): icon OCR noise on prompt
    // lines, and the prompt shape that must survive the subtitle
    // exclusion even when the dialogue shares its words.
    func testAddendum11Prompts() {
        XCTAssertEqual(AppDelegate.promptCore("KF* KENTON"), "KENTON")
        XCTAssertEqual(AppDelegate.promptCore("L TREASURE HUNTING"), "TREASURE HUNTING")
        XCTAssertEqual(AppDelegate.promptCore("TREASURE HUNTING"), "TREASURE HUNTING")
        XCTAssertEqual(AppDelegate.promptCore("SELL"), "SELL")
        XCTAssertTrue(AppDelegate.isPromptShaped("L TREASURE HUNTING"))
        XCTAssertTrue(AppDelegate.isPromptShaped("SELL\nL TREASURE HUNTING"))
        XCTAssertTrue(AppDelegate.isPromptShaped("KF* KENTON\nSELL"))
        XCTAssertFalse(AppDelegate.isPromptShaped("Kenton: Get to it, eh? All the riches of the world"))
        XCTAssertFalse(AppDelegate.isPromptShaped("Jason: Can't be mad at that."))
    }

    // Addendum 15 (2026-12-02 (Wed)): a sentence tail that looks
    // like a name ("Kenny.") stays with its bubble — inside one
    // OCR block and across two (recording 214221, Brian's message:
    // the tail was exiled to the side panel as 「ケニー。」).
    func testAddendum15PhoneTail() {
        let inOne = AppDelegate.phoneBlocks([
            ScreenOCR.Block(text: "One more thing, left your\npay for those packages and\nthat Mandy and Arnold\nbusiness in your mailbox.\nLmk how it goes with\nKenny.",
                            bounds: CGRect(x: 0.40, y: 0.42, width: 0.16, height: 0.15))])
        XCTAssertEqual(inOne.count, 1)
        XCTAssertTrue(inOne[0].text.hasSuffix("Kenny."))
        let inTwo = AppDelegate.phoneBlocks([
            ScreenOCR.Block(text: "One more thing, left your\npay for those packages and\nthat Mandy and Arnold\nbusiness in your mailbox.\nLmk how it goes with",
                            bounds: CGRect(x: 0.40, y: 0.42, width: 0.16, height: 0.125)),
            ScreenOCR.Block(text: "Kenny.",
                            bounds: CGRect(x: 0.40, y: 0.402, width: 0.16, height: 0.0125))])
        XCTAssertEqual(inTwo.count, 1)
        XCTAssertTrue(inTwo[0].text.hasSuffix("Kenny."))
        // A real name heading still splits a message block.
        let list = AppDelegate.phoneBlocks([
            ScreenOCR.Block(text: "First line of a long\nmessage that keeps going\nBrian\nSecond message starts",
                            bounds: CGRect(x: 0.40, y: 0.42, width: 0.16, height: 0.10))])
        XCTAssertEqual(list.count, 2)
    }

    // Addendum 16 (2026-12-02 (Wed)): letter+digit scraps off
    // plates and textures are OCR noise, not reading blocks.
    func testAddendum16NoiseBlocks() {
        XCTAssertTrue(AppDelegate.isNoiseBlock("DIT1&NOT"))
        XCTAssertTrue(AppDelegate.isNoiseBlock("NO71-"))
        XCTAssertTrue(AppDelegate.isNoiseBlock("DADR. E7K"))
        XCTAssertFalse(AppDelegate.isNoiseBlock("WASH HANDS"))
        XCTAssertFalse(AppDelegate.isNoiseBlock("COMING HOME"))
        XCTAssertFalse(AppDelegate.isNoiseBlock("CHAPTER 1"))
        XCTAssertFalse(AppDelegate.isNoiseBlock("SPEED 1/2/3 L2 R2"))
        XCTAssertFalse(AppDelegate.isNoiseBlock("ELITE"))
        XCTAssertFalse(AppDelegate.isNoiseBlock("CHAPTER 1\nCOMING HOME"))
    }

    // Addendum 19 (2026-12-02 (Wed)): the floating message card from
    // the bar cutscene (recording 215935) — a known character's name
    // over a sentence, mid-screen — is detected; signage, strangers
    // and the subtitle band are not.
    func testAddendum23PhoneListHeadings() {
        // The message list's section headings are separators:
        // glued onto a row they were translated as part of it and
        // the plate came out as 「メッセージ：…」 (addendum 23).
        XCTAssertTrue(AppDelegate.isPhoneSeparator("Messages"))
        XCTAssertTrue(AppDelegate.isPhoneSeparator("Suggested"))
        XCTAssertFalse(AppDelegate.isPhoneSeparator("Messages from Cal"))
        // A list row block loses its heading line and keeps
        // name + preview together for its plate.
        let rows = AppDelegate.phoneBlocks([
            ScreenOCR.Block(text: "Suggested\nLucia\nTired af, literally just h...",
                            bounds: CGRect(x: 0.36, y: 0.62, width: 0.26, height: 0.09)),
            ScreenOCR.Block(text: "Messages\nRusty Anchor\nGot it. Won't happen a...",
                            bounds: CGRect(x: 0.36, y: 0.50, width: 0.26, height: 0.09))]).map(\.text)
        XCTAssertFalse(rows.contains { $0.contains("Suggested") })
        XCTAssertFalse(rows.contains { $0.contains("Messages") })
        XCTAssertTrue(rows.contains { $0.contains("Lucia") && $0.contains("Tired af") })
        XCTAssertTrue(rows.contains { $0.contains("Rusty Anchor") && $0.contains("Got it") })
    }

    func testAddendum19MessageCard() {
        let card = AppDelegate.messageCardBlocks([
            ScreenOCR.Block(text: "Lucia\nHey babe! This my new number\n– Lucia Caminos.",
                            bounds: CGRect(x: 0.36, y: 0.44, width: 0.28, height: 0.12))])
        XCTAssertEqual(card.count, 2)
        XCTAssertEqual(card[0].text, "Lucia")
        XCTAssertEqual(card[1].text, "Hey babe! This my new number")
        // Two-block form: the name stands alone over the body.
        let split = AppDelegate.messageCardBlocks([
            ScreenOCR.Block(text: "Lucia",
                            bounds: CGRect(x: 0.37, y: 0.545, width: 0.10, height: 0.03)),
            ScreenOCR.Block(text: "Hey babe! This my new number",
                            bounds: CGRect(x: 0.36, y: 0.47, width: 0.28, height: 0.06))])
        XCTAssertEqual(split.count, 2)
        XCTAssertEqual(split[1].text, "Hey babe! This my new number")
        // An unknown name is not a card.
        XCTAssertTrue(AppDelegate.messageCardBlocks([
            ScreenOCR.Block(text: "Stranger\nHey babe! This my new number",
                            bounds: CGRect(x: 0.36, y: 0.44, width: 0.28, height: 0.12))]).isEmpty)
        // Bar signage with a sentence under it is not a card.
        XCTAssertTrue(AppDelegate.messageCardBlocks([
            ScreenOCR.Block(text: "RUSTY ANCHOR\nCold beer here tonight",
                            bounds: CGRect(x: 0.36, y: 0.44, width: 0.28, height: 0.12))]).isEmpty)
        // The same shape down in the subtitle band is dialogue's job.
        XCTAssertTrue(AppDelegate.messageCardBlocks([
            ScreenOCR.Block(text: "Lucia\nHey babe! This my new number",
                            bounds: CGRect(x: 0.36, y: 0.05, width: 0.28, height: 0.12))]).isEmpty)
        // A two-word body is not a message.
        XCTAssertTrue(AppDelegate.messageCardBlocks([
            ScreenOCR.Block(text: "Lucia\nHey babe!",
                            bounds: CGRect(x: 0.36, y: 0.44, width: 0.28, height: 0.08))]).isEmpty)
    }
}
