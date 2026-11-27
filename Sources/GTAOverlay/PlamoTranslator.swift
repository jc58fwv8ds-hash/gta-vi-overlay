import Foundation

enum TranslationError: LocalizedError {
    case missingModel(String)
    case missingRuntime
    case serverNotReady
    case badResponse(Int)
    case emptyTranslation
    case untranslatedOutput
    case incompleteTranslation(Int, Int)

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
        }
    }
}

final class PlamoTranslator {
    private let modelURL: URL
    private let endpoint = URL(string: "http://127.0.0.1:18080")!
    private var process: Process?

    init(modelURL: URL) { self.modelURL = modelURL }

    func start() throws {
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
            "-m", modelURL.path, "-c", "2048", "--host", "127.0.0.1", "--port", "18080",
            "--alias", "plamo-3-translate", "--jinja", "--no-prefill-assistant"
        ]
        try process.run()
        self.process = process
    }

    func stop() {
        if let process, process.isRunning { process.terminate() }
        process = nil
    }

    func translate(_ text: String) async throws -> String {
        let inputLines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let combined = try await requestTranslation(text)
        if Self.coversAllLines(combined, inputLines: inputLines) { return combined }
        // Keep multi-line context in the first request. If Plamo drops a line,
        // retry only then as separate lines so none silently disappears.
        if inputLines.count > 1 {
            var translated: [String] = []
            for line in inputLines { translated.append(try await requestTranslation(line)) }
            guard zip(inputLines, translated).allSatisfy({ Self.coversAllLines($0.1, inputLines: [$0.0]) }) else {
                throw TranslationError.incompleteTranslation(inputLines.count,
                    translated.filter { Self.containsJapanese($0) }.count)
            }
            return translated.joined(separator: "\n")
        }
        throw TranslationError.untranslatedOutput
    }

    private func requestTranslation(_ text: String) async throws -> String {
        try await waitUntilReady()
        var request = URLRequest(url: endpoint.appendingPathComponent("v1/chat/completions"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 15
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": "plamo-3-translate",
            "messages": [["role": "user", "content": text]],
            "chat_template_kwargs": ["source_lang": "en", "target_lang": "ja"],
            "temperature": 0,
            "max_tokens": 256,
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
        return translation
    }

    private static func containsJapanese(_ text: String) -> Bool {
        text.unicodeScalars.contains(where: {
            (0x3040...0x30FF).contains($0.value) || (0x4E00...0x9FFF).contains($0.value)
        })
    }

    private static func coversAllLines(_ translation: String, inputLines: [String]) -> Bool {
        let outputLines = translation.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard outputLines.count >= inputLines.count else { return false }
        for (source, target) in zip(inputLines, outputLines) {
            guard containsJapanese(target) else { return false }
            let sourceText = source.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            if sourceText.count >= 4 && target.lowercased().contains(sourceText) { return false }
        }
        return true
    }

    private func waitUntilReady() async throws {
        for _ in 0..<120 {
            var request = URLRequest(url: endpoint.appendingPathComponent("health"))
            request.timeoutInterval = 1
            if let (_, response) = try? await URLSession.shared.data(for: request),
               (response as? HTTPURLResponse)?.statusCode == 200 { return }
            try await Task.sleep(nanoseconds: 250_000_000)
        }
        throw TranslationError.serverNotReady
    }
}

private struct ChatResponse: Decodable {
    struct Choice: Decodable {
        struct Message: Decodable { let content: String? }
        let message: Message
    }
    let choices: [Choice]
}
