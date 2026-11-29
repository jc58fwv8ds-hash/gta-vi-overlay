import Foundation

/// `--reading-engine-bench <blocks.json> <out.json>` (supervisor note 0746):
/// translates real reading blocks ([{"kind","text"}]) three ways — Plamo as
/// in production before 0746 (no reading prompt), Plamo with the reading
/// prompt, and Gemma 4 12B with the reading prompt — timing each, and
/// writes the parallel results. Lines are cleaned as the reading path
/// cleans them. Runs its own servers (Plamo on 18092, Gemma on 18094), so
/// a running app's translation server is not touched.
func runReadingEngineBench(input: String, output: String) -> Never {
    struct Block: Decodable { let kind: String; let text: String }
    let semaphore = DispatchSemaphore(value: 0)
    Task {
        defer { semaphore.signal() }
        guard let data = FileManager.default.contents(atPath: input),
              let blocks = try? JSONDecoder().decode([Block].self, from: data) else {
            print("bench: cannot read \(input)"); return
        }
        let model = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Models/plamo-3-translate-0.8b-gguf/plamo-3-translate-0.8b-Q4_K_M.gguf")
        let translator = PlamoTranslator(modelURL: model, port: 18092)
        do { try translator.start() } catch { print("bench: plamo start failed: \(error)"); return }
        defer { translator.stop() }
        let prompt = ReadingPrompt(atmosphere: ReadingPrompt.defaultAtmosphere, tone: .original, engine: .plamo)
        var gemmaPrompt = prompt
        gemmaPrompt.engine = .gemma
        // Cleaned and joined into units as the reading path does (note
        // 1035 C11): wrapped prose lines become one sentence; a line that
        // ends a sentence, or a standalone label, closes its unit. Sent
        // with its OCR line breaks, a page came back with a different
        // line count and fell into the per-line retries (43 s).
        func clean(_ text: String) -> String {
            var units: [String] = []
            var open = false
            for line in text.components(separatedBy: .newlines).map(AppDelegate.cleanReadingLine) where !line.isEmpty {
                let label = AppDelegate.isStandaloneLabelForBench(line)
                if open, !label, let last = units.last, !".!?…".contains(last.last ?? " ") {
                    units[units.count - 1] = last + " " + line
                } else {
                    units.append(line)
                }
                open = !label
            }
            return units.joined(separator: "\n")
        }
        func timed(_ text: String, _ prompt: ReadingPrompt?) async -> (String, Int) {
            let start = Date()
            let out = await PlamoTranslator.$readingPrompt.withValue(prompt) {
                (try? await translator.translate(text, maxTokens: AppDelegate.readingTokenLimit(for: text))) ?? "（失敗）"
            }
            return (out, Int(Date().timeIntervalSince(start) * 1000))
        }
        // Warm Plamo once so its load is not charged to the first block.
        _ = await timed("Hello.", nil)
        var rows: [[String: Any]] = []
        for block in blocks {
            let text = clean(block.text)
            guard !text.isEmpty else { continue }
            let base = await timed(text, nil)
            let withPrompt = await timed(text, prompt)
            rows.append(["kind": block.kind, "source": text,
                         "plamo_base": base.0, "plamo_base_ms": base.1,
                         "plamo_prompt": withPrompt.0, "plamo_prompt_ms": withPrompt.1])
            print("plamo \(block.kind) \(base.1) ms / \(withPrompt.1) ms")
        }
        translator.gemma.onDiagnostic = { phase, fields in print("gemma event: \(phase) \(fields)") }
        let loadStart = Date()
        let ready = await translator.gemma.ensureReady()
        let loadSeconds = Date().timeIntervalSince(loadStart)
        print("gemma ready=\(ready) load \(String(format: "%.1f", loadSeconds)) s")
        if ready {
            // One warm-up request (first-call compile) before timing.
            _ = await timed("Hello.", gemmaPrompt)
            for index in rows.indices {
                let text = rows[index]["source"] as! String
                let result = await timed(text, gemmaPrompt)
                rows[index]["gemma"] = result.0
                rows[index]["gemma_ms"] = result.1
                print("gemma \(rows[index]["kind"]!) \(result.1) ms")
            }
        }
        translator.gemma.stop()
        let report: [String: Any] = ["gemma_load_seconds": loadSeconds, "gemma_ready": ready, "rows": rows]
        if let json = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
            FileManager.default.createFile(atPath: output, contents: json)
        }
        print("bench: wrote \(output)")
    }
    semaphore.wait()
    exit(0)
}

/// `--subtitle-context-bench <lines.json> <out.json>` (note 1035 A4): the
/// same consecutive subtitle lines translated without and with the
/// previous line as context, timed, on a private Plamo (port 18092).
func runSubtitleContextBench(input: String, output: String) -> Never {
    let semaphore = DispatchSemaphore(value: 0)
    Task {
        defer { semaphore.signal() }
        guard let data = FileManager.default.contents(atPath: input),
              let lines = try? JSONDecoder().decode([String].self, from: data) else { print("bench: bad input"); return }
        let model = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Models/plamo-3-translate-0.8b-gguf/plamo-3-translate-0.8b-Q4_K_M.gguf")
        let translator = PlamoTranslator(modelURL: model, port: 18092)
        do { try translator.start() } catch { print("bench: plamo start failed"); return }
        defer { translator.stop() }
        _ = try? await translator.translate("Hello.")
        var rows: [[String: Any]] = []
        var previous: PlamoTranslator.PreviousLine?
        for line in lines {
            var start = Date()
            let base = (try? await translator.translate(line)) ?? "（失敗）"
            let baseMs = Int(Date().timeIntervalSince(start) * 1000)
            start = Date()
            let withContext = await PlamoTranslator.$previousSubtitle.withValue(previous) {
                (try? await translator.translate(line)) ?? "（失敗）"
            }
            let contextMs = Int(Date().timeIntervalSince(start) * 1000)
            rows.append(["source": line, "base": base, "base_ms": baseMs, "context": withContext, "context_ms": contextMs])
            previous = PlamoTranslator.PreviousLine(source: line, translation: withContext)
        }
        if let json = try? JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted]) {
            FileManager.default.createFile(atPath: output, contents: json)
        }
        print("bench: \(rows.count) lines")
    }
    semaphore.wait()
    exit(0)
}
