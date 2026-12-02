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

    /// The rule text lives in data/reading-rules.txt since note 1025.
    static var firstPersonRule: String { ReadingRules.current.firstPerson }

    /// Named characters with a known gender, from Rockstar's official
    /// GTA VI material (the same source as PlamoTranslator.femaleSpeakers).
    static let maleCharacters: [(String, String)] = [
        ("Jason", "ジェイソン"), ("Cal", "カル"), ("Boobie", "ブービー"),
        ("Dre'Quan", "ドレクワン"), ("Raul", "ラウル"), ("Brian", "ブライアン"),
    ]
    static let femaleCharacters: [(String, String)] = [
        ("Lucia", "ルシア"), ("Bae-Luxe", "ベイラックス"), ("Roxy", "ロキシー"), ("Lori", "ローリ"),
        ("Mandy", "マンディ"), ("Shirley", "シャーリー"),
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
    static func keyGlossary(for text: String, rules: ReadingRules = .current) -> [(String, String)] {
        var out: [(String, String)] = []
        for (key, value) in rules.mouse where text.range(of: "\\b\(key)\\b", options: .regularExpression) != nil {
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
        for key in rules.keyNames
        where text.range(of: "\\b\(key)\\b", options: .regularExpression) != nil {
            out.append((key, key))
        }
        return out
    }

    /// The reference context: atmosphere, characters, first-person rule,
    /// tone, and the context-dependent slang found in `text`.
    func contextText(conditional: [PlamoTranslator.ConditionalSlang], rules: ReadingRules = .current) -> String {
        var lines = [atmosphere, Self.characterLine, rules.priorities, rules.firstPerson]
        if tone == .mild, !rules.mildNote.isEmpty {
            lines.append(rules.mildNote)
        }
        for entry in conditional {
            lines.append(rules.conditionalFormat
                .replacingOccurrences(of: "{from}", with: entry.from)
                .replacingOccurrences(of: "{meaning}", with: entry.meaning)
                .replacingOccurrences(of: "{note}", with: entry.note))
        }
        return lines.filter { !$0.isEmpty }.joined(separator: "\n")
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
    func gemmaSystemPrompt(for text: String, conditional: [PlamoTranslator.ConditionalSlang],
                           rules: ReadingRules = .current) -> String {
        var out = rules.gemmaInstruction
            .replacingOccurrences(of: "{context}", with: contextText(conditional: conditional, rules: rules))
        let glossary = Self.keyGlossary(for: text, rules: rules).filter { $0.0 != $0.1 }
        if !glossary.isEmpty {
            out += "\n" + rules.gemmaGlossaryPrefix + glossary.map { "\($0.0)＝\($0.1)" }.joined(separator: "、")
        }
        return out
    }

    // MARK: - Tone

    /// 「控えめ」: direct words for genitals become euphemisms, applied to
    /// the output of every translation (subtitles too) while the setting
    /// is on. Longest first so compounds are caught whole.
    static func applyTone(_ text: String, tone: Tone, rules: ReadingRules = .current) -> String {
        guard tone == .mild else { return text }
        var out = text
        for (word, replacement) in rules.mildReplacements {
            out = out.replacingOccurrences(of: word, with: replacement)
        }
        return out
    }
}

/// The reading-mode rulebook (supervisor note 1025, after misuzu's design:
/// rules are data, one more line takes effect on the next start). Read
/// from Application Support/GTAOverlay/reading-rules.txt, whose canonical
/// copy is data/reading-rules.txt. `[見出し]` sections; `#` lines are notes.
struct ReadingRules: Sendable {
    var priorities = ""
    var firstPerson = ""
    var mildNote = ""
    var mildReplacements: [(String, String)] = []
    var conditionalFormat = "「{from}」は文脈に合うときだけ「{meaning}」の意味（{note}）。"
    var mouse: [(String, String)] = []
    var keyNames: [String] = []
    var gemmaInstruction = "{context}"
    var gemmaGlossaryPrefix = ""

    static let fileURL = URL(fileURLWithPath: NSHomeDirectory())
        .appendingPathComponent("Library/Application Support/GTAOverlay/reading-rules.txt")
    static let current = ReadingRules.load(from: fileURL)

    static func load(from url: URL) -> ReadingRules {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return ReadingRules() }
        return parse(text)
    }

    static func parse(_ text: String) -> ReadingRules {
        var sections: [String: [String]] = [:]
        var current: String?
        for raw in text.components(separatedBy: "\n") {
            let line = raw.hasSuffix("\r") ? String(raw.dropLast()) : raw
            if line.hasPrefix("#") { continue }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("["), trimmed.hasSuffix("]"), trimmed.count > 2,
               !trimmed.dropFirst().dropLast().contains("[") {
                current = String(trimmed.dropFirst().dropLast())
                sections[current!] = []
                continue
            }
            if let current { sections[current, default: []].append(line) }
        }
        func body(_ name: String) -> [String] {
            var lines = sections[name] ?? []
            while let last = lines.last, last.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeLast() }
            while let first = lines.first, first.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeFirst() }
            return lines
        }
        func pairs(_ name: String) -> [(String, String)] {
            body(name).compactMap { line in
                let parts = line.components(separatedBy: "=>")
                guard parts.count == 2 else { return nil }
                let a = parts[0].trimmingCharacters(in: .whitespaces), b = parts[1].trimmingCharacters(in: .whitespaces)
                return a.isEmpty || b.isEmpty ? nil : (a, b)
            }
        }
        var rules = ReadingRules()
        rules.priorities = body("優先順位").joined(separator: "\n")
        rules.firstPerson = body("一人称").joined(separator: "\n")
        rules.mildNote = body("控えめトーン").joined(separator: "\n")
        rules.mildReplacements = pairs("控えめ置換")
        if let format = body("文脈スラング").first { rules.conditionalFormat = format }
        rules.mouse = pairs("マウス表記")
        rules.keyNames = body("キー名").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let gemma = body("Gemma指示")
        if !gemma.isEmpty { rules.gemmaInstruction = gemma.joined(separator: "\n") }
        rules.gemmaGlossaryPrefix = body("Gemma用語").first ?? ""
        return rules
    }
}
