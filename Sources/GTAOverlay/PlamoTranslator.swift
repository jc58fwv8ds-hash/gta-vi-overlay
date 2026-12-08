import Foundation
import QuartzCore

enum TranslationError: LocalizedError {
    case missingModel(String)
    case missingRuntime
    case serverNotReady
    case badResponse(Int, String?)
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
        case .badResponse(let status, let message): "llama-server returned HTTP \(status)." + (message.map { " Server said: \($0)" } ?? "")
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

extension TranslationError {
    /// The `error.message` of a llama-server JSON error body, when the
    /// body has one (addendum 27: an HTTP 400 alone hid a context-size
    /// overflow -- 4,677 prompt tokens against a 4,096 context --
    /// behind an evening of silently untranslated subtitles).
    static func serverMessage(from data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let error = object["error"] as? [String: Any],
              let message = error["message"] as? String else { return nil }
        return message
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
    /// The subtitle shown just before this one (note 1035 A4), for
    /// pronouns and speakers to stay consistent. Subtitles only.
    struct PreviousLine: Sendable { let source: String; let translation: String }
    @TaskLocal static var previousSubtitle: PreviousLine?
    /// A second try without the example pairs (addendum 7, leftover English).
    @TaskLocal static var plainPrompt = false

    /// Ordinary English words of the input that came back untranslated:
    /// words of four or more letters written in lowercase in the input (so
    /// not names), found as Latin words in the output, other than key names.
    static func leftoverEnglish(input: String, output: String) -> [String] {
        let inputWords = Set(input.split(whereSeparator: { !$0.isLetter })
            .map(String.init).filter { $0.count >= 4 && $0 == $0.lowercased() })
        let keys = Set(ReadingRules.current.keyNames.map { $0.lowercased() })
        return output.split(whereSeparator: { !($0.isASCII && $0.isLetter) })
            .map(String.init).filter { $0.count >= 4 }
            .map { $0.lowercased() }
            .filter { inputWords.contains($0) && !keys.contains($0) }
    }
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
        var index: [String: ConditionalSlang] = [:]
        for entry in rules.conditional {
            let key = Self.slangWords(entry.from).joined(separator: " ")
            if !key.isEmpty, index[key] == nil { index[key] = entry }
        }
        self.conditionalIndex = index
        self.conditionalMaxWords = index.keys.map { $0.split(separator: " ").count }.max() ?? 1
    }

    /// `context: true` (note 0746, after misuzu's cap = 嘘／帽子): the word
    /// is NOT rewritten; when it appears, the reading prompt tells the
    /// model the slang meaning applies only where the context fits.
    private struct SlangEntry: Decodable {
        let from: String; let to: String
        let context: Bool?; let note: String?
    }
    struct ConditionalSlang: Sendable, Equatable { let from: String; let meaning: String; let note: String }
    /// Context entries keyed by their normalized word sequence (note 1025:
    /// the DEA list brought ~2,100 of them; a regex per entry per request
    /// would be slow, a lookup of the text's word n-grams is not).
    private let conditionalIndex: [String: ConditionalSlang]
    private let conditionalMaxWords: Int

    static func slangWords(_ text: String) -> [String] {
        text.lowercased().replacingOccurrences(of: "’", with: "'")
            .split(whereSeparator: { !($0.isLetter || $0.isNumber || $0 == "'" || $0 == "-") })
            .map(String.init)
    }

    /// The context entries found in `text`, longest phrase first, at most
    /// `limit` (the prompt stays short even when a line is full of
    /// ordinary words that are also drug slang).
    func conditionalSlang(in text: String, limit: Int = 8) -> [ConditionalSlang] {
        let words = Self.slangWords(text)
        var found: [(Int, ConditionalSlang)] = []
        var seen = Set<String>()
        for length in stride(from: min(conditionalMaxWords, words.count), through: 1, by: -1) {
            for start in 0...(words.count - length) {
                let key = words[start..<(start + length)].joined(separator: " ")
                if let entry = conditionalIndex[key], seen.insert(key).inserted {
                    found.append((length, entry))
                }
            }
        }
        return found.prefix(limit).map(\.1)
    }

    /// Idiom rewrites (slang -> plain English) live outside the repository in
    /// Application Support, like the rest of the local glossary data. The
    /// small translation model mistranslates street idioms literally or even
    /// reversed ("we finna slide on them" came back as "we will be beaten
    /// up"); rewriting them to plain English first keeps the meaning intact.
    /// A missing file simply means no rewrites.
    private static func loadSlangRules() -> (rewrites: [(regex: NSRegularExpression, replacement: String)],
                                             conditional: [ConditionalSlang]) {
        let url = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Application Support/GTAOverlay/slang.json")
        guard let data = try? Data(contentsOf: url),
              let entries = try? JSONDecoder().decode([SlangEntry].self, from: data) else {
            return ([], [])
        }
        let conditional = entries.filter { $0.context == true }.map {
            ConditionalSlang(from: $0.from, meaning: $0.to, note: $0.note ?? "")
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

    func normalizeSlang(_ text: String) -> String {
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
            // 16384 (was 4096): at 143 few-shot pairs the subtitle
            // prompt measured 4,677 tokens -- over the old context, so
            // every request failed HTTP 400 and subtitles silently
            // fell back to untranslated (2026-12-07, addendum 27).
            "-m", modelURL.path, "-c", "16384", "--host", "127.0.0.1", "--port", String(port),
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
        let normalized = normalizeSlang(OCRFixes.apply(text))
        if normalized != text { onNormalized?(text, normalized) }
        let text = normalized
        let inputLines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !inputLines.isEmpty else { throw TranslationError.emptyTranslation }
        let combined = try await requestTranslation(text, maxTokens: maxTokens)
        if Self.coversAllLines(combined, inputLines: inputLines),
           !Self.isEchoedExample(input: text, output: combined) {
            // Addendum 7: an ordinary English word left in the Japanese
            // (「手続きを全部 starting されてるのよ」) is a failed translation;
            // asked once more another way, the better of the two is kept.
            let leftover = Self.leftoverEnglish(input: text, output: combined)
            guard !leftover.isEmpty else { return combined }
            onDiagnostic?("translation_leftover_english", ["words": leftover.joined(separator: " ")])
            if let again = try? await Self.$plainPrompt.withValue(true, operation: {
                try await requestTranslation(text, maxTokens: maxTokens)
            }), Self.coversAllLines(again, inputLines: inputLines),
               Self.leftoverEnglish(input: text, output: again).count < leftover.count {
                return again
            }
            return combined
        }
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
    /// Mandy and Shirley are not in the official material; the user
    /// decided to list them too (2026-12-02 (Wed)).
    static let femaleSpeakers: [String: String] = [
        "Lucia": "ルシア", "Lucia Caminos": "ルシア",
        "Bae-Luxe": "ベイラックス", "Roxy": "ロキシー", "Lori": "ローリ",
        "Mandy": "マンディ", "Shirley": "シャーリー"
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

    /// The fixed example pairs (決まり文句). Since note 1025 they are data:
    /// data/fewshot.json (canonical, in the repository) is synced to
    /// Application Support like the dictionaries and read once at launch,
    /// so a new pair takes effect on the next start without a build. Each
    /// entry is {"user": English, "assistant": Japanese, "note": why}.
    /// The echo guard below sees exactly these pairs.
    static let fewShotURL = URL(fileURLWithPath: NSHomeDirectory())
        .appendingPathComponent("Library/Application Support/GTAOverlay/fewshot.json")
    static let fewShotExamples: [[String: String]] = loadFewShot(from: fewShotURL)

    static func loadFewShot(from url: URL) -> [[String: String]] {
        struct Pair: Decodable { let user: String; let assistant: String }
        guard let data = try? Data(contentsOf: url),
              let pairs = try? JSONDecoder().decode([Pair].self, from: data) else { return [] }
        return pairs.flatMap { [["role": "user", "content": $0.user], ["role": "assistant", "content": $0.assistant]] }
    }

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
        // An input that holds the example's own English is that example in
        // context ("Cal: Yeah. Chicks are all about it, man." for "Chicks are
        // all about it."): its answer is right, not an echo (addendum 7).
        let inputWords = Set(source.lowercased().split(whereSeparator: { !$0.isLetter && $0 != "'" }).map(String.init))
        func contains(_ example: String) -> Bool {
            let words = Set(example.lowercased().split(whereSeparator: { !$0.isLetter && $0 != "'" }).map(String.init))
            guard words.count >= 3 else { return false }
            return Double(words.intersection(inputWords).count) / Double(words.count) >= 0.75
        }
        for (answer, exampleSource) in exampleAnswers where source != exampleSource && !contains(exampleSource) {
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
                if Self.containsJapanese(out), !Self.containsForeignScript(out) {
                    return ReadingPrompt.applyTone(Self.correctKatakana(out), tone: tone)
                }
                onDiagnostic?("gemma_fallback", ["reason": Self.containsJapanese(out) ? "foreign_script" : "no_japanese"])
            } catch {
                onDiagnostic?("gemma_fallback", ["reason": error.localizedDescription])
            }
        }
        // Reading mode (note 0746): the work's atmosphere, the characters,
        // the first-person rule, the tone, context-dependent slang and the
        // key glossary go first, as Plamo's reference context.
        var system: [[String: String]] = prompt.map {
            [["role": "system", "content": $0.plamoSystemMessage(for: text, conditional: conditional)]]
        } ?? []
        if Self.plainPrompt {
            system = [["role": "system", "content": "英語の単語を訳文に残さず、すべて自然な日本語にする。"]]
        }
        // Subtitles (note 1035 A4): the previous line and its translation
        // go in as the last example pair, after the fixed ones. As a
        // system context it changed nothing in 30 real lines and doubled
        // the time (167 -> 348 ms median): the context has to lead the
        // prompt, which voids the server's cached few-shot prefix.
        var previousPair: [[String: String]] = []
        // Only the same speaker going on (or a line with no speaker): across
        // a change of speaker the previous reply leaked in (addendum 7:
        // Brian's line began 「ああ、そうだな」 after Jason's 「ああ、もちろんだ」).
        if prompt == nil, let previous = Self.previousSubtitle,
           Self.speakerOf(text) == nil || Self.speakerOf(text) == Self.speakerOf(previous.source) {
            previousPair = [["role": "user", "content": previous.source],
                            ["role": "assistant", "content": previous.translation]]
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": "plamo-3-translate",
            "messages": system + (Self.plainPrompt ? [] : examples + Self.speakerGenderExamples(for: text) + previousPair)
                + [["role": "user", "content": text]],
            "chat_template_kwargs": ["source_lang": Self.sourceLanguage(for: text),
                                      "target_lang": "ja"],
            "temperature": 0,
            "max_tokens": maxTokens,
            "stop": ["<|plamo:tag|>", "<|plamo:bos|>"]
        ] as [String: Any])
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw TranslationError.badResponse(status, TranslationError.serverMessage(from: data)) }
        let decoded = try JSONDecoder().decode(ChatResponse.self, from: data)
        guard let translation = decoded.choices.first?.message.content?
            .trimmingCharacters(in: .whitespacesAndNewlines), !translation.isEmpty else {
            throw TranslationError.emptyTranslation
        }
        // The previous line's translation echoed back for a different
        // line: ask again without it.
        if let previous = Self.previousSubtitle, prompt == nil, text != previous.source,
           translation == previous.translation || Self.nearlySame(translation, previous.translation) {
            onDiagnostic?("subtitle_context_echo", [:])
            return try await Self.$previousSubtitle.withValue(nil) {
                try await requestTranslation(text, maxTokens: maxTokens)
            }
        }
        return ReadingPrompt.applyTone(Self.fixKnownSpeakers(source: text, output: Self.correctKatakana(translation)), tone: tone)
    }

    /// The speaker label of a subtitle's first line ("Brian: ..." -> "Brian").
    static func speakerOf(_ text: String) -> String? {
        let first = text.components(separatedBy: "\n").first?.trimmingCharacters(in: .whitespaces) ?? ""
        guard let colon = first.range(of: ": ") else { return nil }
        let label = String(first[first.startIndex..<colon.lowerBound])
        return label.count <= 24 ? label : nil
    }

    /// Almost the same text (character pairs, 85 %), for the previous-line echo.
    static func nearlySame(_ a: String, _ b: String) -> Bool {
        func pairs(_ t: String) -> Set<String> {
            let c = Array(t); guard c.count >= 2 else { return [t] }
            return Set((0..<(c.count - 1)).map { String(c[$0...$0 + 1]) })
        }
        let pa = pairs(a), pb = pairs(b)
        guard pa.count >= 6, pb.count >= 6 else { return false }
        return Double(pa.intersection(pb).count) / Double(min(pa.count, pb.count)) >= 0.85
    }

    /// A known character's line keeps that character's Japanese name as its
    /// label (addendum 7: with more example pairs the small model wrote
    /// 「ジェイソン：」 for Brian's lines).
    static let knownSpeakers: [String: String] = {
        var map: [String: String] = [:]
        for (en, ja) in ReadingPrompt.maleCharacters + ReadingPrompt.femaleCharacters { map[en] = ja }
        for (en, ja) in femaleSpeakers { map[en] = ja }
        map["Arnold"] = "アーノルド"; map["Mandy"] = "マンディ"; map["Shirley"] = "シャーリー"; map["Kenton"] = "ケントン"
        return map
    }()

    static func fixKnownSpeakers(source: String, output: String) -> String {
        let sourceLines = source.components(separatedBy: "\n")
        var outLines = output.components(separatedBy: "\n")
        guard sourceLines.count == outLines.count else { return output }
        for index in sourceLines.indices {
            let line = sourceLines[index].trimmingCharacters(in: .whitespaces)
            guard let colon = line.range(of: ": "),
                  let name = knownSpeakers[String(line[line.startIndex..<colon.lowerBound])] else { continue }
            let out = outLines[index]
            if let mark = out.range(of: "："), out.distance(from: out.startIndex, to: mark.lowerBound) <= 12 {
                outLines[index] = name + "：" + out[mark.upperBound...]
            }
        }
        return outLines.joined(separator: "\n")
    }

    /// The 0.8B model misspells established katakana loanwords
    /// (WARDROBE came back ウォードローブ for ワードローブ, live
    /// 2026-11-28 (Sat); the user: 「一般的な外来語」くらいは
    /// 正しく訳してほしい). Established spellings are facts, not
    /// style, so fix the recurring ones deterministically on the
    /// way out. Grow this table from observed misspellings only.
    private static let katakanaCorrections: [(String, String)] = [
        ("ウォードローブ", "ワードローブ"),
        // Addendum 23: Fleeca came back フリーカ from the model
        // while the term dictionary (the user's glossary) fixes
        // Fleeca Bank as フリーサ銀行 — the same bank under two
        // spellings on one screen (user report, 2026-12-03 (Thu)).
        ("フリーカ", "フリーサ")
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
            // Addendum 29: U+FFFD is not alphabetic, so the check below
            // waved it through, and replacement characters were shown
            // in a live subtitle (session CA23E683: \u300c\u30d3\u30fc\uFFFD\uFFFD\uFFFD\u30fb\u30de\u30b7\u30f3\u300d).
            if scalar.value == 0xFFFD { return true }
            guard scalar.properties.isAlphabetic else { return false }
            let v = scalar.value
            // Addendum 29: the distinctively Vietnamese base letters
            // inside the general Latin range (\u0110 \u0111 \u01a0 \u01a1 \u01af \u01b0) have no
            // place in a Japanese rendering of English or Spanish.
            if v == 0x0110 || v == 0x0111 || v == 0x01A0 || v == 0x01A1
                || v == 0x01AF || v == 0x01B0 { return true }
            // Latin Extended Additional (0x1E00...0x1EFF) is no longer
            // allowed: its only living use is precomposed Vietnamese
            // tone letters, which leaked into live translations
            // (\u300cl\u1EA1i\u300d, \u300c\u1EA0\u8cfc\u5165\u6e08\u307f\u300d, session CA23E683).
            return !((0x0000...0x024F).contains(v)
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
