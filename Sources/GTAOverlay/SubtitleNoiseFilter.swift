import Foundation

/// OCR-garbage rules for the subtitle band (remaining task 2,
/// 2026-11-28 (Sat)). Each rule is a general property of screen text
/// that dialogue does not have, derived from the lines that reached
/// the subtitle translator in the day's sessions — not a list of
/// specific strings. Speaker lines ("Name: ...") are never touched.
///
/// Replay over every logged detection of 2026-11-28: all lines these
/// rules drop are signage, HUD codes, the title logo or OCR scraps;
/// no speaker line and no punctuated dialogue line is dropped.
enum SubtitleNoiseFilter {
    /// A line that starts with a speaker label ("Locals: ...").
    static func hasSpeakerLabel(_ line: String) -> Bool {
        line.trimmingCharacters(in: .whitespaces)
            .range(of: #"^[^:]{1,24}:\s"#, options: .regularExpression) != nil
    }

    /// Per-line garbage: true when the line is screen text, not speech.
    static func isGarbageLine(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !hasSpeakerLabel(trimmed) else { return false }
        return isDigitMixed(trimmed) || isIrregularCase(trimmed) || isCapsSignage(trimmed)
            || isDanglingFragment(trimmed)
    }

    private static let danglingWords: Set<String> = [
        // Not "on", "in", "at", "to": they end real phrases
        // ("Come on", "Hold on", "Get in").
        "the", "a", "an", "of", "and", "with", "for", "my", "your"]

    /// One or two words ending on an article or preposition, with no
    /// punctuation: a sign or a cut-off scrap, not a line of speech
    /// ("Make the" -> 「立てよ。」, "Helen the" -> 「ヘレン・ザ・」,
    /// "lake the", "Hako the"; supervision 2026-11-28 (Sat) 20:39, 21:09).
    /// A wrapped subtitle's first line carries its speaker label, so
    /// it never reaches this rule.
    static func isDanglingFragment(_ line: String) -> Bool {
        guard isBare(line, maxWords: 2) else { return false }
        let words = line.split(separator: " ")
        guard words.count == 2, let last = words.last else { return false }
        return danglingWords.contains(last.lowercased())
    }

    private static func letterTokens(_ line: String) -> [Substring] {
        line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            .filter { $0.contains(where: { $0.isLetter }) }
    }

    /// Half or more of the words mix letters and digits: HUD codes and
    /// misread signage ("J26,1B7", "HK 7. 78K", "* 600DTIME STATE.").
    /// Dialogue spells its numbers apart from its words.
    static func isDigitMixed(_ line: String) -> Bool {
        let tokens = letterTokens(line)
        guard !tokens.isEmpty else { return false }
        let mixed = tokens.filter { $0.contains(where: { $0.isNumber }) }.count
        return mixed * 2 >= tokens.count
    }

    /// Half or more of the words have impossible capitalisation — an
    /// uppercase letter right after a lowercase one ("CheFt", "ReDI",
    /// "lICLES") or two capitals opening a lowercase word ("GRand",
    /// "PRand"). That is what OCR makes of stylised logo lettering.
    static func isIrregularCase(_ line: String) -> Bool {
        let tokens = letterTokens(line)
        guard !tokens.isEmpty else { return false }
        let irregular = tokens.filter { token in
            let letters = String(token.filter { $0.isLetter })
            guard letters.count >= 3 else { return false }
            if letters.range(of: "[a-z][A-Z]", options: .regularExpression) != nil { return true }
            return letters.range(of: "^[A-Z]{2}[a-z]", options: .regularExpression) != nil
        }.count
        return irregular * 2 >= tokens.count
    }

    /// Mostly-uppercase text with no ! or ? is a sign or label even when
    /// it ends in a period ("GOODTIME STATE 4.", "IOUSEHOLD ORDER.",
    /// "NERSTERER.."). The older all-caps rule let these through because
    /// any punctuation exempted a line. Shouted dialogue keeps its ! or ?.
    static func isCapsSignage(_ line: String) -> Bool {
        guard !line.contains("!"), !line.contains("?") else { return false }
        let letters = line.filter { $0.isLetter }
        guard letters.count >= 6 else { return false }
        let upper = letters.filter { $0.isUppercase }.count
        if Double(upper) / Double(letters.count) >= 0.8 { return true }
        // Word-level variant: three or more words, at least 60 % of
        // them fully uppercase. OCR mixes lowercase into one stylised
        // word and the letter ratio drops below 0.8 ("YOU FLUSH WE ARE
        // unBuckLED", 77 %, live 2026-11-28 (Sat) 19:38:59). Replayed
        // over every OCR line of the day: only that sign matches.
        let tokens = letterTokens(line)
        guard tokens.count >= 3 else { return false }
        let capsWords = tokens.filter { token in
            let wordLetters = token.filter { $0.isLetter }
            return wordLetters.count >= 2 && wordLetters.allSatisfy { $0.isUppercase }
        }.count
        return Double(capsWords) / Double(tokens.count) >= 0.6
    }

    /// A bare line: at most `maxWords` words and no sentence
    /// punctuation at all.
    static func isBare(_ line: String, maxWords: Int) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return false }
        if trimmed.contains(where: { ".!?,;:…\"[]()".contains($0) }) { return false }
        let words = trimmed.split(whereSeparator: { $0 == " " || $0 == "\t" })
        return words.count <= maxWords
    }

    /// Block-level scraps, applied after the per-line rules:
    /// - a block of nothing but bare single words is the title logo or
    ///   a label stack ("grand / Cheft / auto", "antrax", "De");
    /// - bare one- or two-word lines ABOVE the first speaker line are
    ///   strays from the scene ("marračho" over "Bartender: ...",
    ///   "Tomriete laenna" over "Tourists: ..."). Bare words BELOW a
    ///   speaker line are kept: they are the wrapped tail of that
    ///   sentence ("...my mentalectual gradient / descent").
    /// Returns the indices of `lines` to drop.
    static func strayLineIndices(_ lines: [String]) -> [Int] {
        guard !lines.isEmpty else { return [] }
        if let firstSpeaker = lines.firstIndex(where: hasSpeakerLabel) {
            return (0..<firstSpeaker).filter { isBare(lines[$0], maxWords: 2) }
        }
        if lines.allSatisfy({ isBare($0, maxWords: 1) }) {
            return Array(lines.indices)
        }
        // A lone label: one line, no speaker, no punctuation, two or
        // three words starting with a capital ("Gambit bay", a map card
        // heading caught in the subtitle band, note 2223). Over every
        // detection of 2026-11-28 the only such blocks were this one
        // and the "Make the" scraps.
        if lines.count == 1, isBare(lines[0], maxWords: 3),
           lines[0].split(separator: " ").count >= 2,
           let first = lines[0].first, first.isUppercase {
            return [0]
        }
        return []
    }
}
