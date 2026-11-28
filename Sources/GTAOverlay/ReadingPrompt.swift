import Foundation

/// What the reading-mode translation is told about the work (supervisor
/// note 0746, after the misuzu_zip analysis: one model given the work's
/// atmosphere, the speakers, the first-person rule, the tone and the
/// glossary in its prompt). Subtitles keep their own path; only the tone
/// filter on the output applies to both (it is a streaming setting).
struct ReadingPrompt: Sendable {
    enum Tone: String, Sendable { case original, mild }
    /// `bookGemma` (the user's decision, 2026-11-29 after the 0746
    /// measurement): book / magazine pages go to Gemma 4 12B, where the
    /// 0733 progressive display hides its ~5 s per block (the first
    /// paragraph is up in ~3 s); the phone, SNS and menus stay on Plamo,
    /// which they need for speed. The default.
    enum Engine: String, Sendable { case plamo, gemma, bookGemma = "book_gemma" }

    var atmosphere: String
    var tone: Tone
    var engine: Engine

    static let defaultAtmosphere = "舞台は現代アメリカ、架空の州レオナイダ。犯罪アクション。主人公はジェイソンとルシア。ルシアには幼い息子がいて、作中では little man と呼ばれる。visitation は子どもとの面会のこと。"

    static let firstPersonRule = "一人称は、男性と分かる話者のセリフだけ「俺」、それ以外は「私」にする（なるべく省く）。"

    /// Named characters with a known gender, from Rockstar's official
    /// GTA VI material (the same source as PlamoTranslator.femaleSpeakers).
    static let maleCharacters: [(String, String)] = [
        ("Jason", "ジェイソン"), ("Cal", "カル"), ("Boobie", "ブービー"),
        ("Dre'Quan", "ドレクワン"), ("Raul", "ラウル"), ("Brian", "ブライアン"),
    ]
    static let femaleCharacters: [(String, String)] = [
        ("Lucia", "ルシア"), ("Bae-Luxe", "ベイラックス"), ("Roxy", "ロキシー"), ("Lori", "ローリ"),
    ]

    static var characterLine: String {
        let men = maleCharacters.map { "\($0.1)（\($0.0)）" }.joined(separator: "、")
        let women = femaleCharacters.map { "\($0.1)（\($0.0)）" }.joined(separator: "、")
        return "登場人物 — 男性: \(men)。女性: \(women)。"
    }

    // MARK: - Settings

    static let atmosphereKey = "readingAtmosphere"
    static let toneKey = "translationTone"
    static let engineKey = "readingEngine"

    static func current(_ defaults: UserDefaults = .standard) -> ReadingPrompt {
        let text = defaults.string(forKey: atmosphereKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return ReadingPrompt(
            atmosphere: (text?.isEmpty ?? true) ? defaultAtmosphere : text!,
            tone: Tone(rawValue: defaults.string(forKey: toneKey) ?? "") ?? .original,
            engine: Engine(rawValue: defaults.string(forKey: engineKey) ?? "") ?? .bookGemma)
    }

    /// The engine one translation actually uses (plamo or gemma).
    func resolved(book: Bool) -> ReadingPrompt {
        var copy = self
        switch engine {
        case .plamo, .gemma: break
        case .bookGemma: copy.engine = book ? .gemma : .plamo
        }
        return copy
    }

    // MARK: - Prompt text

    /// Key notation kept as written ([E], Shift, …) and mouse buttons
    /// normalised (LMB / RMB), for any of them present in `text`.
    static func keyGlossary(for text: String) -> [(String, String)] {
        var out: [(String, String)] = []
        let mouse = [("LMB", "左クリック"), ("RMB", "右クリック"), ("MMB", "中クリック")]
        for (key, value) in mouse where text.range(of: "\\b\(key)\\b", options: .regularExpression) != nil {
            out.append((key, value))
        }
        if let regex = try? NSRegularExpression(pattern: "\\[[A-Za-z0-9]{1,6}\\]") {
            let range = NSRange(text.startIndex..., in: text)
            var seen = Set<String>()
            for match in regex.matches(in: text, range: range) {
                guard let r = Range(match.range, in: text) else { continue }
                let key = String(text[r])
                if seen.insert(key).inserted { out.append((key, key)) }
            }
        }
        for key in ["Shift", "Ctrl", "Alt", "Tab", "Esc", "Enter", "Space"]
        where text.range(of: "\\b\(key)\\b", options: .regularExpression) != nil {
            out.append((key, key))
        }
        return out
    }

    /// The reference context: atmosphere, characters, first-person rule,
    /// tone, and the context-dependent slang found in `text`.
    func contextText(conditional: [PlamoTranslator.ConditionalSlang]) -> String {
        var lines = [atmosphere, Self.characterLine, Self.firstPersonRule]
        if tone == .mild {
            lines.append("性器などの直接的な表現は婉曲に言い換える（配信向け）。")
        }
        for entry in conditional {
            lines.append("「\(entry.from)」は文脈に合うときだけ「\(entry.meaning)」の意味（\(entry.note)）。")
        }
        return lines.joined(separator: "\n")
    }

    /// Plamo's system message: a [plamo-translate] settings block with
    /// the glossary, then the reference context (Plamo's template).
    func plamoSystemMessage(for text: String, conditional: [PlamoTranslator.ConditionalSlang]) -> String {
        var out = "[plamo-translate]\n"
        for (source, target) in Self.keyGlossary(for: text) {
            out += "glossary=\(source) => \(target)\n"
        }
        out += "---\n" + contextText(conditional: conditional)
        return out.replacingOccurrences(of: "<|plamo:", with: "")
    }

    /// The instruction for a general model (the Gemma engine).
    func gemmaSystemPrompt(for text: String, conditional: [PlamoTranslator.ConditionalSlang]) -> String {
        var out = """
        あなたはゲーム画面の英語を日本語に訳す翻訳者です。訳文だけを出力してください。説明・注釈・原文は書かないこと。
        入力の各行を、同じ順で同じ行数の日本語に訳すこと（1行に1行）。
        人名・店名・商品名はカタカナにする。キー表記（[E]、Shift など）は原文のまま残す。
        作品の雰囲気:
        \(contextText(conditional: conditional))
        """
        let glossary = Self.keyGlossary(for: text).filter { $0.0 != $0.1 }
        if !glossary.isEmpty {
            out += "\n用語: " + glossary.map { "\($0.0)＝\($0.1)" }.joined(separator: "、")
        }
        return out
    }

    // MARK: - Tone

    /// 「控えめ」: direct words for genitals become euphemisms, applied to
    /// the output of every translation (subtitles too) while the setting
    /// is on. Longest first so compounds are caught whole.
    static let mildReplacements: [(String, String)] = [
        ("チンポ", "アレ"), ("ちんぽ", "アレ"), ("チンコ", "アレ"), ("ちんこ", "アレ"),
        ("ペニス", "アレ"), ("陰茎", "アレ"), ("イチモツ", "アレ"),
        ("マンコ", "アソコ"), ("まんこ", "アソコ"), ("ヴァギナ", "アソコ"), ("膣", "アソコ"),
        ("キンタマ", "タマ"), ("金玉", "タマ"), ("睾丸", "タマ"),
    ]

    static func applyTone(_ text: String, tone: Tone) -> String {
        guard tone == .mild else { return text }
        var out = text
        for (word, replacement) in mildReplacements {
            out = out.replacingOccurrences(of: word, with: replacement)
        }
        return out
    }
}
