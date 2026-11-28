import Foundation
import QuartzCore

enum TranslationError: LocalizedError {
    case missingModel(String)
    case missingRuntime
    case serverNotReady
    case badResponse(Int)
    case emptyTranslation
    case untranslatedOutput
    case incompleteTranslation(Int, Int)
    case garbageInput
    case foreignServer
    case serverTerminated

    var errorDescription: String? {
        switch self {
        case .missingModel(let path): "Plamo GGUF not found: \(path)"
        case .missingRuntime: "llama-server not found. Install llama.cpp with Homebrew."
        case .serverNotReady: "llama-server did not become ready within 30 seconds."
        case .badResponse(let status): "llama-server returned HTTP \(status)."
        case .emptyTranslation: "Plamo returned an empty translation."
        case .untranslatedOutput: "Plamo returned text without Japanese characters."
        case .incompleteTranslation(let expected, let actual):
            "Plamo translated \(actual) of \(expected) subtitle lines."
        case .garbageInput:
            "Input does not look like readable English (likely OCR noise)."
        case .foreignServer:
            "The server answering on port 18082 is not the Plamo translation server."
        case .serverTerminated:
            "The translation server was stopped for shutdown."
        }
    }
}

final class PlamoTranslator {
    /// Called with each input line dropped as OCR noise instead of a subtitle.
    var onDiscardedLine: ((String) -> Void)?
    /// Called with each input line that looked like real English but could
    /// not be translated even after every repair. The rest of its block is
    /// still displayed; only this line is missing.
    var onFailedLine: ((String) -> Void)?

    /// Lines that already failed every repair (note 0233: the same
    /// "L DYNAMIX FITNESS" failed three times in 13 s, because the
    /// block around it changed and missed the block-level cache).
    /// Remembered for ten minutes so the retries and repairs are not
    /// paid again; the failure is logged once per lifetime.
    static let lineFailureLifetime: TimeInterval = 600
    private let failedLinesLock = NSLock()
    private var failedLines: [String: Date] = [:]
    static func lineFailureKey(_ line: String) -> String {
        line.lowercased().filter { $0.isLetter || $0.isNumber }
    }
    func recentlyFailed(_ line: String) -> Bool {
        let key = Self.lineFailureKey(line)
        guard !key.isEmpty else { return false }
        failedLinesLock.lock(); defer { failedLinesLock.unlock() }
        guard let at = failedLines[key] else { return false }
        if Date().timeIntervalSince(at) < Self.lineFailureLifetime { return true }
        failedLines[key] = nil
        return false
    }
    func rememberFailedLine(_ line: String) {
        let key = Self.lineFailureKey(line)
        guard !key.isEmpty else { return }
        failedLinesLock.lock(); defer { failedLinesLock.unlock() }
        if failedLines.count > 500 {
            let now = Date()
            failedLines = failedLines.filter { now.timeIntervalSince($0.value) < Self.lineFailureLifetime }
        }
        failedLines[key] = Date()
    }
    /// Called when slang normalization rewrote a line before translation.
    var onNormalized: ((String, String) -> Void)?
    /// Diagnostics sink for server lifecycle events (identity
    /// mismatches, failed restarts), wired to the session logger by
    /// the app delegate.
    var onDiagnostic: ((String, [String: Any]) -> Void)?

    private let modelURL: URL
    private let endpoint: URL
    let port: Int
    /// The reading-mode prompt for the translation running in this task
    /// (note 0746). Set by the reading path only; subtitles leave it nil.
    @TaskLocal static var readingPrompt: ReadingPrompt?
    /// The trial reading engine (note 0746), used only when the reading
    /// prompt asks for it.
    let gemma = GemmaEngine()
    private var process: Process?
    private var lastRestartAttempt: Date = .distantPast
    /// The one lock for everything that touches the server
    /// process: start/stop, restart claims and the identity
    /// stamp (second review P1-08). The restart claim used to
    /// guard `process` with a second lock while start/stop
    /// wrote it under this one, so the two could interleave.
    private let serverLock = NSLock()
    /// Set by stop(): once shutdown begins the server is never
    /// restarted, so a late ensureServer cannot resurrect it.
    private var terminated = false
    /// When the server on our port last proved it serves the Plamo
    /// model (review item 13), and the server generation that proof
    /// belongs to. A launch does NOT stamp this (third review
    /// P1-09): identity is only ever proven by a /v1/models answer,
    /// and the proof is tied to the generation that was current
    /// when the check began, so a result that returns after the
    /// process was replaced can never be applied to its successor.
    private var identityVerifiedAt: Date?
    private var identityGeneration = 0
    /// Bumped on every launch and every stop (under serverLock).
    private var serverGeneration = 0
    /// The latest identity failure and how many times it has
    /// repeated in a row (under serverLock; fourth review 3R.2).
    /// Kinds: "unverified" — the model list could not be fetched
    /// at all; "mismatch" — the port answered with another
    /// model's list. ensureServer's recovery consults this: a
    /// wedged server of ours can be restarted, a stranger's
    /// cannot.
    private var identityFailureKind: String?
    private var identityFailureCount = 0
    private let slangRules: [(regex: NSRegularExpression, replacement: String)]

    init(modelURL: URL, port: Int = 18082) {
        self.modelURL = modelURL
        self.port = port
        self.endpoint = URL(string: "http://127.0.0.1:\(port)")!
        let rules = Self.loadSlangRules()
        self.slangRules = rules.rewrites
        self.conditionalRules = rules.conditional
    }

    /// `context: true` (note 0746, after misuzu's cap = 嘘／帽子): the word
    /// is NOT rewritten; when it appears, the reading prompt tells the
    /// model the slang meaning applies only where the context fits.
    private struct SlangEntry: Decodable {
        let from: String; let to: String
        let context: Bool?; let note: String?
    }
    struct ConditionalSlang: Sendable, Equatable { let from: String; let meaning: String; let note: String }
    private let conditionalRules: [(regex: NSRegularExpression, entry: ConditionalSlang)]

    func conditionalSlang(in text: String) -> [ConditionalSlang] {
        let range = NSRange(text.startIndex..., in: text)
        return conditionalRules.filter { $0.regex.firstMatch(in: text, range: range) != nil }.map(\.entry)
    }

    /// Idiom rewrites (slang -> plain English) live outside the repository in
    /// Application Support, like the rest of the local glossary data. The
    /// small translation model mistranslates street idioms literally or even
    /// reversed ("we finna slide on them" came back as "we will be beaten
    /// up"); rewriting them to plain English first keeps the meaning intact.
    /// A missing file simply means no rewrites.
    private static func loadSlangRules() -> (rewrites: [(regex: NSRegularExpression, replacement: String)],
                                             conditional: [(regex: NSRegularExpression, entry: ConditionalSlang)]) {
        let url = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Application Support/GTAOverlay/slang.json")
        guard let data = try? Data(contentsOf: url),
              let entries = try? JSONDecoder().decode([SlangEntry].self, from: data) else {
            return ([], [])
        }
        let conditional: [(regex: NSRegularExpression, entry: ConditionalSlang)] = entries
            .filter { $0.context == true }.compactMap { entry in
                let pattern = "(?<![A-Za-z])" + NSRegularExpression.escapedPattern(for: entry.from) + "(?![A-Za-z])"
                guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
                return (regex, ConditionalSlang(from: entry.from, meaning: entry.to, note: entry.note ?? ""))
            }
        let rewrites: [(regex: NSRegularExpression, replacement: String)] = entries.filter { $0.context != true }.compactMap { entry in
            // Match whole phrases only: never inside a longer word, so
            // "foo" cannot corrupt "food".
            let pattern = "(?<![A-Za-z])" +
                NSRegularExpression.escapedPattern(for: entry.from) + "(?![A-Za-z])"
            guard let regex = try? NSRegularExpression(pattern: pattern,
                                                       options: [.caseInsensitive]) else {
                return nil
            }
            return (regex, entry.to)
        }
        return (rewrites, conditional)
    }

    private func normalizeSlang(_ text: String) -> String {
        guard !slangRules.isEmpty else { return text }
        var result = text
        for rule in slangRules {
            result = rule.regex.stringByReplacingMatches(
                in: result,
                range: NSRange(result.startIndex..., in: result),
                withTemplate: NSRegularExpression.escapedTemplate(for: rule.replacement))
        }
        return result
    }

    /// Spanish dialogue is frequent in this game's California setting. Pure
    /// Spanish lines translate fine even as "en", but mixed Spanglish lines
    /// do better with the source language set to Spanish, so detect them:
    /// accented characters or inverted punctuation are decisive, otherwise
    /// count common Spanish words.
    private static func sourceLanguage(for text: String) -> String {
        let lower = text.lowercased()
        let accents = Set("áéíóúñü¿¡".unicodeScalars)
        if lower.unicodeScalars.contains(where: { accents.contains($0) }) { return "es" }
        let spanishWords: Set<String> = ["que", "los", "las", "una", "para", "con",
            "por", "está", "estás", "tienes", "vamos", "policía", "ahora", "aquí",
            "salir", "tenemos", "quiero", "hombre", "calle", "dinero", "gracias",
            "señor", "dónde", "cuándo", "también", "pero", "como", "esto", "esta",
            "este", "ella", "usted", "nosotros", "ellos", "tiene", "hacer", "decir"]
        let words = lower.split(whereSeparator: { !$0.isLetter }).map(String.init)
        return words.filter { spanishWords.contains($0) }.count >= 2 ? "es" : "en"
    }

    func start() throws {
        serverLock.lock()
        defer { serverLock.unlock() }
        guard !terminated else { throw TranslationError.serverTerminated }
        guard FileManager.default.fileExists(atPath: modelURL.path) else {
            throw TranslationError.missingModel(modelURL.path)
        }
        let candidates = ["/opt/homebrew/bin/llama-server", "/usr/local/bin/llama-server"]
        guard let executable = candidates.first(where: FileManager.default.isExecutableFile(atPath:)) else {
            throw TranslationError.missingRuntime
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = [
            // 4096 (was 2048): the example pairs alone are ~1,500
            // tokens now (2026-11-29).
            "-m", modelURL.path, "-c", "4096", "--host", "127.0.0.1", "--port", String(port),
            "--alias", "plamo-3-translate", "--jinja", "--no-prefill-assistant"
        ]
        try process.run()
        self.process = process
        // A fresh launch is a new server generation, and any
        // identity proof from a previous one is void (third review
        // P1-09): the first translation must re-prove identity
        // against /v1/models before it is sent.
        serverGeneration += 1
        identityVerifiedAt = nil
        identityFailureKind = nil
        identityFailureCount = 0
    }

    func stop() {
        gemma.stop()
        serverLock.lock()
        defer { serverLock.unlock() }
        terminated = true
        killOwnedProcessLocked()
        // Shutdown voids any identity proof and closes the
        // generation, so a stamp can never outlive its server.
        serverGeneration += 1
        identityVerifiedAt = nil
        identityFailureKind = nil
        identityFailureCount = 0
    }

    /// Terminates our server process (serverLock held):
    /// SIGTERM, a bounded wait for the exit — terminate()
    /// alone returns instantly and the server could outlive
    /// us, still holding the port and answering health checks
    /// for the next launch — then SIGKILL and one more wait
    /// (second review P1-08). The handle is released only
    /// once the exit is confirmed (third review P1-08): if
    /// the process is somehow still alive after SIGKILL, the
    /// handle stays, so later identity and restart decisions
    /// keep knowing a live process of ours holds the port
    /// instead of being made blind.
    private func killOwnedProcessLocked() {
        if let process, process.isRunning {
            process.terminate()
            let deadline = Date().addingTimeInterval(2)
            while process.isRunning, Date() < deadline {
                Thread.sleep(forTimeInterval: 0.05)
            }
            if process.isRunning {
                kill(process.processIdentifier, SIGKILL)
                let killDeadline = Date().addingTimeInterval(1)
                while process.isRunning, Date() < killDeadline {
                    Thread.sleep(forTimeInterval: 0.05)
                }
            }
            if process.isRunning {
                onDiagnostic?("server_stop_unconfirmed", [:])
            }
        }
        if process?.isRunning == false { process = nil }
    }

    /// Stops our server process for the self-relaunch
    /// handover (fourth review 3R.2): the port must be free
    /// before the successor starts, but unlike stop() this is
    /// not terminal — if the successor fails to launch, this
    /// same process resumes, and ensureServer restarts the
    /// server through the normal restart claim because the
    /// handle is gone and `terminated` was never set.
    func stopForHandover() {
        serverLock.lock()
        defer { serverLock.unlock() }
        killOwnedProcessLocked()
        serverGeneration += 1
        identityVerifiedAt = nil
        identityFailureKind = nil
        identityFailureCount = 0
    }

    func translate(_ text: String, maxTokens: Int = 256) async throws -> String {
        let normalized = normalizeSlang(text)
        if normalized != text { onNormalized?(text, normalized) }
        let text = normalized
        let inputLines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !inputLines.isEmpty else { throw TranslationError.emptyTranslation }
        let combined = try await requestTranslation(text, maxTokens: maxTokens)
        if Self.coversAllLines(combined, inputLines: inputLines),
           !Self.isEchoedExample(input: text, output: combined) { return combined }
        // Keep multi-line context in the first request. If Plamo drops a
        // line, fall back to per-line translation — but never let one bad
        // line take the whole block down with it. Lines that succeed are
        // always returned; a line that still fails gets repairs (sentence
        // split, or rejoined with the previous line when it is a wrapped
        // fragment) and is only then reported: through onFailedLine when
        // it looked like real English, onDiscardedLine when it was OCR
        // noise all along.
        if inputLines.count > 1 {
            var translated: [String?] = []
            var knownFailures = Set<Int>()
            for (index, line) in inputLines.enumerated() {
                if recentlyFailed(line) {
                    knownFailures.insert(index)
                    translated.append(nil)
                    continue
                }
                do {
                    translated.append(try await translateLineWithFallback(line, maxTokens: maxTokens))
                } catch TranslationError.untranslatedOutput {
                    translated.append(nil)
                }
            }
            for index in translated.indices
            where translated[index] == nil && !knownFailures.contains(index) {
                let line = inputLines[index]
                if let joined = try await translateBySentences(line, maxTokens: maxTokens) {
                    translated[index] = joined
                    continue
                }
                // A short failing line is often the tail of a sentence
                // the OCR wrapped onto the next line ("...to steal my" /
                // "DNA?"): translate the rejoined sentence and let it
                // stand in for both lines.
                if index > 0, line.count <= 24 {
                    let rejoined = inputLines[index - 1] + " " + line
                    do {
                        translated[index - 1] = try await translateLineWithFallback(
                            rejoined, maxTokens: maxTokens)
                        translated[index] = ""
                    } catch TranslationError.untranslatedOutput {
                        // Repairs exhausted; reporting happens below.
                    }
                }
            }
            var output: [String] = []
            for (index, line) in inputLines.enumerated() {
                if let value = translated[index] {
                    if !value.isEmpty { output.append(value) }
                } else if knownFailures.contains(index) {
                    onDiagnostic?("translation_line_failed_cached", ["text": line])
                } else if Self.looksLikeEnglish(line), !Self.isNoiseFragment(line) {
                    rememberFailedLine(line)
                    onFailedLine?(line)
                } else {
                    onDiscardedLine?(line)
                }
            }
            guard !output.isEmpty else {
                if inputLines.contains(where: {
                    Self.looksLikeEnglish($0) && !Self.isNoiseFragment($0)
                }) {
                    throw TranslationError.untranslatedOutput
                }
                throw TranslationError.garbageInput
            }
            return output.joined(separator: "\n")
        }
        do {
            return try await translateLineWithFallback(inputLines[0], maxTokens: maxTokens)
        } catch TranslationError.untranslatedOutput {
            if let joined = try await translateBySentences(inputLines[0], maxTokens: maxTokens) {
                return joined
            }
            if Self.looksLikeEnglish(inputLines[0]), !Self.isNoiseFragment(inputLines[0]) {
                throw TranslationError.untranslatedOutput
            }
            onDiscardedLine?(inputLines[0])
            throw TranslationError.garbageInput
        }
    }

    /// One subtitle line: a direct request first, then one retry with OCR
    /// noise stripped. Throws `untranslatedOutput` when Plamo answered but
    /// produced nothing usable; transport errors propagate unchanged.
    private func translateLineWithFallback(_ line: String, maxTokens: Int) async throws -> String {
        if let value = try await attemptLine(line, maxTokens: maxTokens) { return value }
        let cleaned = Self.cleanedForRetry(line)
        if cleaned != line, cleaned.count >= 3,
           let value = try await attemptLine(cleaned, maxTokens: maxTokens) { return value }
        throw TranslationError.untranslatedOutput
    }

    private func attemptLine(_ line: String, maxTokens: Int) async throws -> String? {
        do {
            let value = try await requestTranslation(line, maxTokens: maxTokens)
            guard !Self.isEchoedExample(input: line, output: value) else { return nil }
            return Self.coversAllLines(value, inputLines: [line]) ? value : nil
        } catch TranslationError.emptyTranslation {
            return nil
        }
    }

    /// Last-resort repair for a line Plamo would not translate whole: split
    /// it at sentence boundaries and translate the pieces in order. Returns
    /// nil unless there are at least two sentences and every piece
    /// translated, so a partial result never poses as the whole line.
    private func translateBySentences(_ line: String, maxTokens: Int) async throws -> String? {
        let sentences = Self.splitSentences(line)
        guard sentences.count > 1 else { return nil }
        var parts: [String] = []
        for sentence in sentences {
            do {
                parts.append(try await translateLineWithFallback(sentence, maxTokens: maxTokens))
            } catch TranslationError.untranslatedOutput {
                return nil
            }
        }
        return parts.joined()
    }

    private static func splitSentences(_ line: String) -> [String] {
        var sentences: [String] = []
        var current = ""
        for character in line {
            current.append(character)
            if ".!?".contains(character) {
                let trimmed = current.trimmingCharacters(in: .whitespaces)
                if !trimmed.isEmpty { sentences.append(trimmed) }
                current = ""
            }
        }
        let tail = current.trimmingCharacters(in: .whitespaces)
        if !tail.isEmpty { sentences.append(tail) }
        return sentences
    }

    /// Removes characters OCR noise adds around real text: anything that is
    /// not a letter, digit, space, or basic sentence punctuation.
    private static func cleanedForRetry(_ line: String) -> String {
        let allowed = CharacterSet.letters.union(.decimalDigits)
            .union(CharacterSet(charactersIn: " .,!?;:'\"-"))
        let kept = line.unicodeScalars.filter { allowed.contains($0) }
        return String(String.UnicodeScalarView(kept))
            .components(separatedBy: .whitespaces)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private static let commonWords: Set<String> = ["the", "a", "an", "and", "or", "to", "of", "in", "on",
        "is", "it", "i", "you", "we", "he", "she", "they", "what",
        "this", "that", "with", "for", "are", "was", "be", "have",
        "not", "no", "yes", "do", "go", "get", "im", "dont", "cant",
        "lets", "hey", "oh", "ok", "okay", "my", "me", "at", "by"]

    /// A line counts as plausible English when most of its words contain a
    /// vowel or are common function words. OCR garbage such as "ORTUCNT:"
    /// fails this even though it is made of letters.
    private static func looksLikeEnglish(_ line: String) -> Bool {
        let words = line.lowercased()
            .split(whereSeparator: { !$0.isLetter && $0 != "'" })
            .map(String.init)
        guard !words.isEmpty else { return false }
        var plausible = 0
        for word in words {
            if commonWords.contains(word) || word.contains(where: { "aeiou".contains($0) }) {
                plausible += 1
            }
        }
        return Double(plausible) / Double(words.count) >= 0.6
    }

    /// A lone short token with no sentence punctuation and no match in the
    /// common-word set is an OCR scrap ("tuat", "uGE"), not a subtitle:
    /// real one-word lines carry punctuation ("Shit!") or are real words,
    /// and vowel content alone would wave these scraps through as
    /// "English", letting them fail — and drag their block down with them.
    private static func isNoiseFragment(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        // Prices, clocks and handles are machine tokens, not speech:
        // once digits, currency signs and punctuation are removed, at
        // most one letter remains ("$10,016", "12:27", "$856 C"), and a
        // lone "@handle" is a byline token. Both burned a paid attempt
        // (and a failure count) every time the HUD repainted them.
        let lettersOnly = trimmed.unicodeScalars.filter { CharacterSet.letters.contains($0) }
        if lettersOnly.count <= 1 { return true }
        if trimmed.hasPrefix("@"), !trimmed.contains(" ") { return true }
        guard !trimmed.contains(where: { ".!?;:".contains($0) }) else { return false }
        let words = trimmed.split(whereSeparator: { !$0.isLetter && $0 != "'" })
        guard words.count == 1, let word = words.first else { return false }
        // A bare all-caps token is a brand or label, not speech:
        // the vehicle plate "PFISTER" failed translation eight
        // times in a row (supervision, 2026-11-28 (Sat) 16:52)
        // because Plamo returns a proper noun unchanged, and the
        // plate sits in the subtitle band for a minute. Dialogue's
        // single words carry punctuation or are common words.
        if word.count >= 6, word.allSatisfy({ $0.isUppercase }) { return true }
        guard word.count <= 5 else { return false }
        return !commonWords.contains(word.lowercased())
    }

    /// Named women, from Rockstar's official GTA VI "People & Places"
    /// page (rockstargames.com/VI/only-in-leonida, read 2026-11-28):
    /// Lucia Caminos ("taught her to fight"), Bae-Luxe and Roxy of Real
    /// Dimez ("girls with the savvy…"), and Lori, Brian's "third wife".
    /// Key: the English speaker label; value: the Japanese name.
    /// Unnamed NPCs are out of scope by the user's decision (21:47).
    /// Mandy and Shirley are not in the official material and are not
    /// listed (reported for the user's decision).
    static let femaleSpeakers: [String: String] = [
        "Lucia": "ルシア", "Lucia Caminos": "ルシア",
        "Bae-Luxe": "ベイラックス", "Roxy": "ロキシー", "Lori": "ローリ"
    ]

    /// Speaker gender goes to the model through the prompt, not by
    /// rewriting its output (supervisor note 2148): when a line's
    /// speaker label is a named woman, two example pairs for that very
    /// label, in the register the Japanese edition gives Lucia (私,
    /// casual 〜よ／〜の endings), are placed right before the request.
    /// Written for this purpose — not copied from the Japanese corpus,
    /// which stays out of the repository.
    static func speakerGenderExamples(for text: String) -> [[String: String]] {
        var labels: [String] = []
        for line in text.components(separatedBy: "\n") {
            var trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("- ") { trimmed = String(trimmed.dropFirst(2)) }
            guard let colon = trimmed.range(of: ": ") else { continue }
            let label = String(trimmed[trimmed.startIndex..<colon.lowerBound])
            if femaleSpeakers[label] != nil, !labels.contains(label) { labels.append(label) }
        }
        var pairs: [[String: String]] = []
        for label in labels.prefix(2) {
            let name = femaleSpeakers[label] ?? label
            pairs += [
                ["role": "user", "content": "\(label): Let go of me! I didn't do anything."],
                ["role": "assistant", "content": "\(name)：放してよ！私は何もしてない。"],
                ["role": "user", "content": "\(label): I can handle this myself. You think I'm scared?"],
                ["role": "assistant", "content": "\(name)：これくらい私が自分でやるから。怖がってると思ってるの？"]
            ]
        }
        return pairs
    }

    /// The fixed example pairs (moved here from requestTranslation so
    /// the echo guard below can see them).
    static let fewShotExamples: [[String: String]] = [
            ["role": "user", "content": "Manager: Please, no... don't do this to me!"],
            ["role": "assistant", "content": "店長：お願いだ、やめてくれ…！"],
            ["role": "user", "content": "M7: You wanna mess with me, homie? Say it to my face."],
            ["role": "assistant", "content": "M7：俺に楯突く気か、相棒？ 面と向かって言ってみろ。"],
            ["role": "user", "content": "Kenton: Grab a Fat One!"],
            ["role": "assistant", "content": "ケントン：ファット・ワンを掴め！"],
            ["role": "user", "content": "WARDROBE"],
            ["role": "assistant", "content": "ワードローブ"],
            ["role": "user", "content": "Watches"],
            ["role": "assistant", "content": "時計"],
            ["role": "user", "content": "Exit"],
            ["role": "assistant", "content": "閉じる"],
            ["role": "user", "content": "SET DESTINATION"],
            ["role": "assistant", "content": "目的地を設定"],
            ["role": "user", "content": "QUICK PICKS MINI MART"],
            ["role": "assistant", "content": "クイックピックス・ミニマート"],
            ["role": "user", "content": "Neighborhood bodega selling snacks, drinks, and smokes."],
            ["role": "assistant", "content": "スナック、飲み物、タバコを売る近所のボデガ。"],
            ["role": "user", "content": "Voice: I flushed that toilet by accident!"],
            ["role": "assistant", "content": "声：うっかりあのトイレを流しちゃった！"],
            ["role": "user", "content": "Criminal: Don't let 'em steal nothing!"],
            ["role": "assistant", "content": "犯罪者：何も盗ませるな！"],
            ["role": "user", "content": "You show them what's up!"],
            ["role": "assistant", "content": "あいつらに思い知らせてやれ！"],
            ["role": "user", "content": "Tourist: The cops are a speed dial away!"],
            ["role": "assistant", "content": "観光客：警官はワンコールで来るんだから！"],
            ["role": "user", "content": "Cop: Beat it."],
            ["role": "assistant", "content": "警官：失せろ。"],
            ["role": "user", "content": "Cop: Hey! Wanna stop with the horn?"],
            ["role": "assistant", "content": "警官：おい！クラクション鳴らすのやめろ！"],
            ["role": "user", "content": "That money clean."],
            ["role": "assistant", "content": "その金はクリーンだ。"],
            ["role": "user", "content": "Cluck... cluck-cluck..."],
            ["role": "assistant", "content": "コケコッコー…コケコッコー…"],
            ["role": "user", "content": "He's gotta cluck."],
            ["role": "assistant", "content": "あいつはコケコッコーと鳴かなきゃな。"],
            ["role": "user", "content": "He always had my back for sure."],
            ["role": "assistant", "content": "あいつはいつも俺の味方だった。"],
            ["role": "user", "content": "Kenton: that's not a cat you should cross."],
            ["role": "assistant", "content": "ケントン：あいつは敵に回しちゃいけない奴だ。"],
            ["role": "user", "content": "We pushed it real heavy back then."],
            ["role": "assistant", "content": "あの頃はかなりブツを捌いてた。"],
            ["role": "user", "content": "Jason: Heard, man."],
            ["role": "assistant", "content": "ジェイソン：了解だ。"],
            ["role": "user", "content": "Jason: Alright, have a good one."],
            ["role": "assistant", "content": "ジェイソン：じゃあ、元気で。"],
            ["role": "user", "content": "Hot one today."],
            ["role": "assistant", "content": "今日は暑いな。"],
            ["role": "user", "content": "This the kind of stuff you get off on, huh?"],
            ["role": "assistant", "content": "こういうので興奮するんだな。"],
            ["role": "user", "content": "Jason: Less she knows the better, huh?"],
            ["role": "assistant", "content": "ジェイソン：彼女が知らなければ知らないほどいいだろ？"],
            ["role": "user", "content": "Whatever they gave me."],
            ["role": "assistant", "content": "何をもらったにせよ、"],
            ["role": "user", "content": "On it."],
            ["role": "assistant", "content": "わかった、やるよ。"],
            ["role": "user", "content": "Come on, man, help me up."],
            ["role": "assistant", "content": "なあ、引き上げてくれ。"],
            ["role": "user", "content": "get me up"],
            ["role": "assistant", "content": "引き上げてくれ。"],
            ["role": "user", "content": "Seriously though, fuck those Kingfishers!"],
            ["role": "assistant", "content": "まったく、あのキングフィッシャーズどもはクソくらえだ！"],
            ["role": "user", "content": "And fuck the king fishers. We'll be fine."],
            ["role": "assistant", "content": "それと、キングフィッシャーズはクソくらえ。俺たちは大丈夫だ。"],
            ["role": "user", "content": "Whatever you say, Donnie."],
            ["role": "assistant", "content": "はいはい、あんたの言う通りだよ、ドニー。"],
            // B1-B16 of docs/dictionary-candidates-2026-11-28-2120.md,
            // approved by the user 2026-11-28 (Sat) 21:41 (B8 changed
            // to ストッピングパワー by the user).
            ["role": "user", "content": "I swear on my granny grave."],
            ["role": "assistant", "content": "ばあちゃんの墓に誓って。"],
            ["role": "user", "content": "You don't want these hands."],
            ["role": "assistant", "content": "この拳を食らいたくねえだろ。"],
            ["role": "user", "content": "Defo."],
            ["role": "assistant", "content": "もちろんだ。"],
            ["role": "user", "content": "That was an executive decision."],
            ["role": "assistant", "content": "独断で決めたことだ。"],
            ["role": "user", "content": "Round one! Round one!"],
            ["role": "assistant", "content": "1回戦！1回戦！"],
            ["role": "user", "content": "I went through the trainin'."],
            ["role": "assistant", "content": "訓練は受けたさ。"],
            ["role": "user", "content": "They ran that in the sandbox. All these babies shoot true."],
            ["role": "assistant", "content": "戦地で使われてた代物だ。どれもまっすぐ飛ぶぜ。"],
            ["role": "user", "content": "It's got real stoppin' power."],
            ["role": "assistant", "content": "本物のストッピングパワーがある。"],
            ["role": "user", "content": "You need somethin' that runs clean."],
            ["role": "assistant", "content": "足がつかないやつが要るだろ。"],
            ["role": "user", "content": "That shit you pulled with Donnie."],
            ["role": "assistant", "content": "ドニー相手にやらかしたあの件か。"],
            ["role": "user", "content": "You wanna lay your head here?"],
            ["role": "assistant", "content": "ここに泊まりたいのか？"],
            ["role": "user", "content": "I'm not gonna jump you."],
            ["role": "assistant", "content": "襲ったりしないって。"],
            ["role": "user", "content": "That house is a goddamn revolving door."],
            ["role": "assistant", "content": "あの家は人の出入りがひっきりなしなんだよ。"],
            ["role": "user", "content": "I've been doing all my dishes in the bathroom."],
            ["role": "assistant", "content": "皿洗いはずっと洗面所でやってる。"],
            ["role": "user", "content": "Hot shit!"],
            ["role": "assistant", "content": "すげえ！"],
            ["role": "user", "content": "Secret Stash!"],
            ["role": "assistant", "content": "秘密の隠し場所！"],
            // Supervisor note 2317 / user 2330: "401K" (retirement plan)
            // was rendered as an amount, 「40万1千ドル」.
            ["role": "user", "content": "401K, medical, the works!"],
            ["role": "assistant", "content": "401K、医療保険、全部込みだ！"],
            // Supervisor note 2354: "dive bar" came back as 「回転ドアバー」.
            ["role": "user", "content": "Seafront dive bar in Key Lento."],
            ["role": "assistant", "content": "キー・レントにある海辺の場末のバー。"],
            // Note 0108: the name Cal was read as part of a verb
            // (「次はセンド・カルを。」).
            ["role": "user", "content": "Send Cal next time."],
            ["role": "assistant", "content": "次はカルを寄こしてくれ。"],
            // Note 0116 (the Shirley conversation): errands, not
            // deliveries; "they will be" answers the line before.
            ["role": "user", "content": "Shirley: Did you get my rum?"],
            ["role": "assistant", "content": "シャーリー：私のラム、買ってきてくれた？"],
            ["role": "user", "content": "Shirley: Oh, did you leave it in your car?"],
            ["role": "assistant", "content": "シャーリー：あら、車に置いてきたの？"],
            ["role": "user", "content": "Shirley: You really are a sweetheart, getting me this bottle."],
            ["role": "assistant", "content": "シャーリー：このボトルを買ってきてくれるなんて、本当に優しいのね。"],
            ["role": "user", "content": "Jason: Hope your Mai Tais are good.\nShirley: Oh, they will be for sure!"],
            ["role": "assistant", "content": "ジェイソン：マイタイがうまいといいな。\nシャーリー：ええ、絶対おいしいわよ！"],
            // Note 0213 (phone): a text with the subject dropped is the
            // sender's own action ("(I) left your pay…"), not an order.
            ["role": "user", "content": "Left your pay for those packages in your mailbox."],
            ["role": "assistant", "content": "荷物代は郵便受けに置いといたぞ。"],
            // Note 0215: encouragement, not an errand (「買ってきてくれ。」).
            ["role": "user", "content": "Go get 'em!"],
            ["role": "assistant", "content": "やっちまえ！"]
        ]

    /// Note 0109: the model sometimes answers a line with one of the
    /// example translations verbatim (「キー・レントにある海辺の場末のバー。」
    /// for Mandy's "what does-what does a convict have…"). An output equal
    /// to an example answer, for an input that is not that example's
    /// line, is rejected (it goes to the retry path).
    static let exampleAnswers: [String: String] = {
        var map: [String: String] = [:]
        var lastUser = ""
        for message in fewShotExamples {
            if message["role"] == "user" { lastUser = message["content"] ?? "" }
            else if let answer = message["content"] { map[answer] = lastUser }
        }
        return map
    }()

    static func isEchoedExample(input: String, output: String) -> Bool {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        let source = input.trimmingCharacters(in: .whitespacesAndNewlines)
        func bigrams(_ text: String) -> Set<String> {
            let chars = Array(text)
            guard chars.count >= 2 else { return [text] }
            return Set((0..<(chars.count - 1)).map { String(chars[$0...$0 + 1]) })
        }
        let outputPairs = bigrams(trimmed)
        for (answer, exampleSource) in exampleAnswers where source != exampleSource {
            if answer.count < 10 {
                // Short answers ("閉じる") only by exact match.
                if trimmed == answer { return true }
                continue
            }
            // Overlap of character pairs against the smaller side: the
            // live echo 「キー・レントの海辺の場末のバー。」 scores 0.87 against
            // the example answer, an ordinary translation about 0.02.
            guard trimmed.count >= 10 else { continue }
            let answerPairs = bigrams(answer)
            let shared = Double(outputPairs.intersection(answerPairs).count)
            if shared / Double(min(outputPairs.count, answerPairs.count)) >= 0.8 { return true }
        }
        return false
    }

    private func requestTranslation(_ text: String, maxTokens: Int) async throws -> String {
        try await ensureServer()
        var request = URLRequest(url: endpoint.appendingPathComponent("v1/chat/completions"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 15
        // Fixed example pairs steer the register: plain spoken forms
        // instead of polite です/ます slips in pleading or shouting scenes,
        // one stable rendering per speaker label, and a product name kept
        // as katakana instead of a literal translation ("Fat One" ->
        // ファット・ワン, never デブ). Measured on a 31-line set from live
        // play: polite-form lines 3 -> 0, speaker-label flips eliminated,
        // and a chicken-sound mistranslation (cluck -> カチッ) corrected,
        // at a cost of only ~10-40 ms per request.
        let examples = Self.fewShotExamples
        let tone = ReadingPrompt.current().tone
        let prompt = Self.readingPrompt
        let conditional = prompt == nil ? [] : conditionalSlang(in: text)
        if let prompt, prompt.engine == .gemma {
            do {
                let out = try await gemma.translate(text, system: prompt.gemmaSystemPrompt(for: text, conditional: conditional),
                                                    maxTokens: maxTokens)
                if Self.containsJapanese(out) {
                    return ReadingPrompt.applyTone(Self.correctKatakana(out), tone: tone)
                }
                onDiagnostic?("gemma_fallback", ["reason": "no_japanese"])
            } catch {
                onDiagnostic?("gemma_fallback", ["reason": error.localizedDescription])
            }
        }
        // Reading mode (note 0746): the work's atmosphere, the characters,
        // the first-person rule, the tone, context-dependent slang and the
        // key glossary go first, as Plamo's reference context.
        let system: [[String: String]] = prompt.map {
            [["role": "system", "content": $0.plamoSystemMessage(for: text, conditional: conditional)]]
        } ?? []
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": "plamo-3-translate",
            "messages": system + examples + Self.speakerGenderExamples(for: text)
                + [["role": "user", "content": text]],
            "chat_template_kwargs": ["source_lang": Self.sourceLanguage(for: text),
                                      "target_lang": "ja"],
            "temperature": 0,
            "max_tokens": maxTokens,
            "stop": ["<|plamo:tag|>", "<|plamo:bos|>"]
        ] as [String: Any])
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw TranslationError.badResponse(status) }
        let decoded = try JSONDecoder().decode(ChatResponse.self, from: data)
        guard let translation = decoded.choices.first?.message.content?
            .trimmingCharacters(in: .whitespacesAndNewlines), !translation.isEmpty else {
            throw TranslationError.emptyTranslation
        }
        return ReadingPrompt.applyTone(Self.correctKatakana(translation), tone: tone)
    }

    /// The 0.8B model misspells established katakana loanwords
    /// (WARDROBE came back ウォードローブ for ワードローブ, live
    /// 2026-11-28 (Sat); the user: 「一般的な外来語」くらいは
    /// 正しく訳してほしい). Established spellings are facts, not
    /// style, so fix the recurring ones deterministically on the
    /// way out. Grow this table from observed misspellings only.
    private static let katakanaCorrections: [(String, String)] = [
        ("ウォードローブ", "ワードローブ")
    ]

    private static func correctKatakana(_ text: String) -> String {
        var result = text
        for (wrong, right) in katakanaCorrections {
            result = result.replacingOccurrences(of: wrong, with: right)
        }
        return result
    }

    private static func containsJapanese(_ text: String) -> Bool {
        text.unicodeScalars.contains(where: {
            (0x3040...0x30FF).contains($0.value) || (0x4E00...0x9FFF).contains($0.value)
        })
    }

    /// Letters from a script that has no place in a Japanese
    /// rendering of English or Spanish: "5 O'CLOCK SHADOW" came back as
    /// 「5時ظواهر」 with Arabic in it and was shown (supervision
    /// 2026-11-28 (Sat) 20:39). Latin (with accents), kana, kanji and
    /// full-width forms are allowed; anything else fails the line,
    /// which sends it to the retry and repair paths.
    static func containsForeignScript(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            guard scalar.properties.isAlphabetic else { return false }
            let v = scalar.value
            return !((0x0000...0x024F).contains(v) || (0x1E00...0x1EFF).contains(v)
                || (0x3000...0x30FF).contains(v) || (0x31F0...0x31FF).contains(v)
                || (0x3400...0x9FFF).contains(v) || (0xF900...0xFAFF).contains(v)
                || (0xFF00...0xFFEF).contains(v))
        }
    }

    private static func coversAllLines(_ translation: String, inputLines: [String]) -> Bool {
        let outputLines = translation.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard outputLines.count >= inputLines.count else { return false }
        for (source, target) in zip(inputLines, outputLines) {
            guard containsJapanese(target), !containsForeignScript(target) else { return false }
            let sourceText = source.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            if sourceText.count >= 4 && target.lowercased().contains(sourceText) { return false }
        }
        return true
    }

    /// Makes sure a llama-server is answering before a request goes out.
    /// If the server process died mid-session, every request used to burn
    /// the full 30-second readiness wait and then fail, forever. Now a
    /// dead owned process is restarted (throttled to one attempt per
    /// 10 s) and the request proceeds once the server is back.
    private func ensureServer() async throws {
        if await healthOK() {
            do {
                try await verifyIdentityIfStale()
            } catch {
                // Recovery from fail-closed (fourth review
                // 3R.2): /health answers but the model list
                // keeps failing, so translation used to refuse
                // forever against a server that was merely
                // wedged. After three consecutive failures of
                // the "could not fetch" kind, restart our own
                // process once and verify again. A model-ID
                // mismatch is NOT recovered this way: another
                // server holds the port, and restarting ours
                // would only fight it for the port.
                let failure = identityFailureState()
                guard failure.kind == "unverified", failure.count >= 3,
                      claimIdentityRecovery() else { throw error }
                onDiagnostic?("server_identity_recovery_restart",
                              ["failures": failure.count])
                try restartOwnedProcess()
                try await waitUntilReady()
                try await verifyIdentityIfStale()
            }
            return
        }
        if claimRestart() {
            do {
                try start()
            } catch {
                // A failed restart used to be swallowed whole
                // (review item 26): the caller only saw the later
                // readiness timeout, never the real reason.
                onDiagnostic?("server_restart_failed",
                              ["reason": error.localizedDescription])
                throw error
            }
        }
        try await waitUntilReady()
        try await verifyIdentityIfStale()
    }

    /// Whether the identity stamp is still trusted (under
    /// serverLock; second review P1-08/P1-09). A stamp is only
    /// trusted while the process it describes — the server we
    /// launched — is still the one running: if ours died and
    /// something else took the port, the stamp describes a server
    /// that no longer exists, and identity is re-verified from
    /// scratch however fresh the stamp is.
    private func identityIsFresh() -> Bool {
        serverLock.lock()
        defer { serverLock.unlock() }
        guard let identityVerifiedAt,
              Date().timeIntervalSince(identityVerifiedAt) < 30,
              identityGeneration == serverGeneration,
              process?.isRunning == true else { return false }
        return true
    }

    /// Stamps an identity proof, but only for the generation the
    /// check was started under: if the process was replaced while
    /// the /v1/models request was in flight, the answer describes
    /// a server that may no longer be the one answering, and the
    /// proof is discarded instead of applied to the successor
    /// (third review P1-08/P1-09).
    /// Returns whether the stamp was actually applied (fourth
    /// review 3R.2): a generation that moved on while the check
    /// was in flight means the proof describes a server that
    /// may already be gone, and the caller must know the stamp
    /// did NOT land instead of assuming identity is proven.
    private func stampIdentity(generation: Int) -> Bool {
        serverLock.lock()
        defer { serverLock.unlock() }
        guard serverGeneration == generation else { return false }
        identityVerifiedAt = Date()
        identityGeneration = generation
        return true
    }

    private func currentServerGeneration() -> Int {
        serverLock.lock()
        defer { serverLock.unlock() }
        return serverGeneration
    }

    /// The port is ours by convention, not by guarantee: another
    /// llama-server — or another model entirely — can end up
    /// listening on 18082, and /health alone cannot tell them apart
    /// (review item 13). Our server is launched with
    /// --alias plamo-3-translate, so the model list must name that
    /// exact alias: a partial match would wave through any model
    /// whose id merely contains "plamo" (second review P1-09).
    /// A confirmed mismatch fails the request, and so does a
    /// model list that cannot be fetched (third review P1-09):
    /// identity used to be waived while our own process was
    /// alive, on the theory that the port holder was then ours
    /// by construction — but a live process and a Plamo answer
    /// on the port are not the same fact, so the check is now
    /// fail-closed and every (re)launch must re-prove it.
    private func verifyIdentityIfStale() async throws {
        if identityIsFresh() { return }
        // Cancellation is not an identity failure (fourth review
        // P1-04): the old `try?` swallowed it into the fail-closed
        // path below, so a cancelled check surfaced as a foreign
        // server error and poisoned the caller's retry logic.
        if Task.isCancelled { throw CancellationError() }
        let generation = currentServerGeneration()
        var request = URLRequest(url: endpoint.appendingPathComponent("v1")
            .appendingPathComponent("models"))
        request.timeoutInterval = 2
        let fetched: (Data, URLResponse)
        do {
            fetched = try await URLSession.shared.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            noteIdentityFailure(kind: "unverified")
            onDiagnostic?("server_identity_unverified",
                          ["reason": "model list unavailable"])
            throw TranslationError.foreignServer
        }
        guard (fetched.1 as? HTTPURLResponse)?.statusCode == 200,
              let list = try? JSONDecoder().decode(ModelList.self, from: fetched.0)
        else {
            // Fail closed (third review P1-09): while identity is
            // unproven, no translation request is sent at all. The
            // stamp stays stale, so the next request retries the
            // check instead of trusting the port blindly.
            noteIdentityFailure(kind: "unverified")
            onDiagnostic?("server_identity_unverified",
                          ["reason": "model list unavailable"])
            throw TranslationError.foreignServer
        }
        let ids = list.data.map(\.id)
        guard ids.contains("plamo-3-translate") else {
            noteIdentityFailure(kind: "mismatch")
            onDiagnostic?("server_identity_mismatch",
                          ["models": ids.joined(separator: ",")])
            throw TranslationError.foreignServer
        }
        // The stamp is the proof (fourth review 3R.2): if the
        // generation moved while the model list was in flight,
        // the answer describes a server that may already be
        // gone — fail instead of translating against an
        // unverified port holder.
        guard stampIdentity(generation: generation) else {
            onDiagnostic?("server_identity_stale_generation", [:])
            throw TranslationError.foreignServer
        }
        noteIdentitySuccess()
    }

    /// Decides, under the lock, whether this caller may restart the server
    /// (kept synchronous: NSLock is not usable from async contexts).
    private func claimRestart() -> Bool {
        serverLock.lock()
        defer { serverLock.unlock() }
        guard process == nil || process?.isRunning == false,
              Date().timeIntervalSince(lastRestartAttempt) > 10 else { return false }
        lastRestartAttempt = Date()
        return true
    }

    /// Records an identity failure (under serverLock; fourth
    /// review 3R.2). A different kind restarts the count: only
    /// a run of the SAME failure is evidence about one cause.
    private func noteIdentityFailure(kind: String) {
        serverLock.lock()
        if identityFailureKind == kind {
            identityFailureCount += 1
        } else {
            identityFailureKind = kind
            identityFailureCount = 1
        }
        serverLock.unlock()
    }

    private func noteIdentitySuccess() {
        serverLock.lock()
        identityFailureKind = nil
        identityFailureCount = 0
        serverLock.unlock()
    }

    private func identityFailureState() -> (kind: String?, count: Int) {
        serverLock.lock()
        defer { serverLock.unlock() }
        return (identityFailureKind, identityFailureCount)
    }

    /// Claims the identity-recovery restart slot (fourth review
    /// 3R.2): claimRestart's ten-second throttle, but without
    /// its dead-process condition — the recovery exists
    /// precisely for a process that is alive yet wedged.
    private func claimIdentityRecovery() -> Bool {
        serverLock.lock()
        defer { serverLock.unlock() }
        guard Date().timeIntervalSince(lastRestartAttempt) > 10 else { return false }
        lastRestartAttempt = Date()
        return true
    }

    /// Restarts our own server process in place (fourth review
    /// 3R.2): the fail-closed recovery for a server whose
    /// /health answers but whose model list cannot be fetched.
    /// Unlike stop(), this is not terminal — `terminated` stays
    /// false and a fresh process is launched immediately. The
    /// kill mirrors stop()'s escalation (SIGTERM, a bounded
    /// wait, then SIGKILL), so a wedged process cannot keep
    /// holding the port against its successor.
    private func restartOwnedProcess() throws {
        serverLock.lock()
        killOwnedProcessLocked()
        serverLock.unlock()
        try start()
    }

    private func healthOK() async -> Bool {
        var request = URLRequest(url: endpoint.appendingPathComponent("health"))
        request.timeoutInterval = 1
        guard let (_, response) = try? await URLSession.shared.data(for: request) else {
            return false
        }
        return (response as? HTTPURLResponse)?.statusCode == 200
    }

    private func waitUntilReady() async throws {
        // Absolute deadline (review item 25): the old fixed
        // 120-try loop could wait ~150 s (1 s request timeout plus
        // 0.25 s sleep per try), leaving subtitles stalled long
        // after the moment had passed. Thirty seconds — what the
        // error message always claimed — is generous for a local
        // model load.
        // The deadline rides the monotonic clock (fourth review
        // 4R.1): a wall-clock jump — an NTP sync, a manual
        // change — must not stretch or cut short the wait.
        let deadline = CACurrentMediaTime() + 30
        while CACurrentMediaTime() < deadline {
            // A cancelled wait must end the wait (fourth review
            // P1-04): otherwise a stopped input kept polling the
            // health endpoint for the full 30 seconds.
            if Task.isCancelled { throw CancellationError() }
            var request = URLRequest(url: endpoint.appendingPathComponent("health"))
            request.timeoutInterval = 1
            if let (_, response) = try? await URLSession.shared.data(for: request),
               (response as? HTTPURLResponse)?.statusCode == 200 { return }
            try await Task.sleep(nanoseconds: 250_000_000)
        }
        throw TranslationError.serverNotReady
    }
}

private struct ModelList: Decodable {
    struct Model: Decodable { let id: String }
    let data: [Model]
}

private struct ChatResponse: Decodable {
    struct Choice: Decodable {
        struct Message: Decodable { let content: String? }
        let message: Message
    }
    let choices: [Choice]
}
