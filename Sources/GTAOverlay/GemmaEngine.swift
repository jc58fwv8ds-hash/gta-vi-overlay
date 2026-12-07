import Foundation
import Darwin

/// The trial reading-mode engine (supervisor note 0746): Gemma 4 12B
/// (instruction-tuned, 4-bit MLX, mlx-community/gemma-4-12B-it-4bit)
/// served by mlx_lm.server from the local mlx-lm environment. Started on
/// first use, only while 「読むモードの翻訳エンジン」 is set to it;
/// subtitles never use it. Any failure falls back to Plamo for that
/// request (the caller's job), so a missing model cannot break reading.
final class GemmaEngine {
    static let modelID = "mlx-community/gemma-4-12B-it-4bit"
    static let serverBinary = URL(fileURLWithPath: NSHomeDirectory())
        .appendingPathComponent("Tools/mlx-lm-venv/bin/mlx_lm.server")

    let port: Int
    private let lock = NSLock()
    private var process: Process?
    private var ready = false
    private var startFailedAt: Date?
    var onDiagnostic: ((String, [String: Any]) -> Void)?

    /// 18094: 18083 is taken on this Mac by another local tool's
    /// mlx_lm.server (LocalCode), which answered the first benchmark in
    /// Gemma's place. Readiness now also checks the model name.
    init(port: Int = 18094) { self.port = port }

    static var isInstalled: Bool {
        let cache = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent(".cache/huggingface/hub/models--mlx-community--gemma-4-12B-it-4bit")
        return FileManager.default.fileExists(atPath: serverBinary.path)
            && FileManager.default.fileExists(atPath: cache.path)
    }

    private var endpoint: URL { URL(string: "http://127.0.0.1:\(port)")! }

    /// Starts the server and runs one short request, so the first book page
    /// does not wait for the model load (note 1035 C9; 3.3 s measured).
    func prewarm() async {
        guard await ensureReady() else { return }
        let started = Date()
        _ = try? await translate("Hello.", system: "英語を日本語に訳す。訳文だけ。", maxTokens: 16)
        onDiagnostic?("gemma_prewarmed", ["ms": Int(Date().timeIntervalSince(started) * 1000)])
    }

    enum Status { case stopped, starting, ready(bytes: UInt64) }

    /// For the control window: whether the server runs and the memory it
    /// holds (physical footprint of our server process, model included).
    var status: Status {
        lock.lock()
        let running = process?.isRunning == true
        let isReady = ready
        let pid = process?.processIdentifier ?? 0
        lock.unlock()
        guard running else { return .stopped }
        guard isReady else { return .starting }
        return .ready(bytes: Self.footprint(pid: pid))
    }

    static func footprint(pid: pid_t) -> UInt64 {
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
            }
        }
        return result == 0 ? info.ri_phys_footprint : 0
    }

    func stop() {
        lock.lock(); defer { lock.unlock() }
        if let process, process.isRunning { process.terminate() }
        process = nil
        ready = false
    }

    private enum LaunchState { case ready, failed, needsLaunch, waiting }

    private func state() -> LaunchState {
        lock.lock(); defer { lock.unlock() }
        if ready, process?.isRunning == true { return .ready }
        if let failed = startFailedAt, Date().timeIntervalSince(failed) < 60 { return .failed }
        if process?.isRunning == true { return .waiting }
        return Self.isInstalled ? .needsLaunch : .failed
    }

    private func ownProcessRunning() -> Bool {
        lock.lock(); defer { lock.unlock() }
        return process?.isRunning == true
    }

    private func launch() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if process?.isRunning == true { return true }
        let p = Process()
        p.executableURL = Self.serverBinary
        p.arguments = ["--model", Self.modelID, "--host", "127.0.0.1", "--port", String(port)]
        var env = ProcessInfo.processInfo.environment
        env["HF_HUB_OFFLINE"] = "1"
        p.environment = env
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch {
            startFailedAt = Date()
            onDiagnostic?("gemma_start_failed", ["error": error.localizedDescription])
            return false
        }
        process = p
        ready = false
        onDiagnostic?("gemma_starting", ["port": port])
        return true
    }

    private func mark(ready value: Bool) {
        lock.lock(); defer { lock.unlock() }
        if value { ready = true } else { startFailedAt = Date() }
    }

    private func answers() async -> Bool {
        var request = URLRequest(url: endpoint.appendingPathComponent("v1/models"))
        request.timeoutInterval = 2
        guard let (_, response) = try? await URLSession.shared.data(for: request) else { return false }
        return (response as? HTTPURLResponse)?.statusCode == 200
    }

    /// Launches the server if needed and waits (up to 120 s, the model
    /// load) for it to answer. Only a server this object launched counts:
    /// the model list cannot tell servers apart (mlx_lm.server lists the
    /// whole model cache), and on this Mac another tool's mlx_lm.server
    /// answered the first benchmark in Gemma's place. So a port that
    /// already answers before the launch is foreign, and the wait ends
    /// when our process exits. A failed start is not retried for a minute.
    func ensureReady() async -> Bool {
        switch state() {
        case .ready: return true
        case .failed: return false
        case .waiting: break
        case .needsLaunch:
            if await answers() {
                mark(ready: false)
                onDiagnostic?("gemma_port_foreign", ["port": port])
                return false
            }
            guard launch() else { return false }
        }
        let started = Date()
        while Date().timeIntervalSince(started) < 120 {
            guard ownProcessRunning() else {
                mark(ready: false)
                onDiagnostic?("gemma_exited_during_start", [:])
                return false
            }
            if await answers() {
                mark(ready: true)
                onDiagnostic?("gemma_ready", ["seconds": Date().timeIntervalSince(started)])
                return true
            }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        mark(ready: false)
        onDiagnostic?("gemma_start_timeout", [:])
        stop()
        return false
    }

    private struct Response: Decodable {
        struct Choice: Decodable { struct Message: Decodable { let content: String? }; let message: Message }
        let choices: [Choice]
    }

    func translate(_ text: String, system: String, maxTokens: Int) async throws -> String {
        guard await ensureReady() else { throw TranslationError.serverNotReady }
        var request = URLRequest(url: endpoint.appendingPathComponent("v1/chat/completions"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 60
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": Self.modelID,
            "messages": [["role": "system", "content": system], ["role": "user", "content": text]],
            "temperature": 0,
            "max_tokens": maxTokens,
            "chat_template_kwargs": ["enable_thinking": false],
        ] as [String: Any])
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw TranslationError.badResponse(status, nil) }
        let decoded = try JSONDecoder().decode(Response.self, from: data)
        guard let content = decoded.choices.first?.message.content else { throw TranslationError.emptyTranslation }
        let cleaned = Self.stripThinking(content).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { throw TranslationError.emptyTranslation }
        return cleaned
    }

    /// Drops a thinking section if the template emitted one anyway, and
    /// stray special tokens (the benchmark got 「盛り<image|>を過ぎた」).
    static func stripThinking(_ text: String) -> String {
        var out = text
        for (open, close) in [("<think>", "</think>"), ("<|channel>", "<channel|>")] {
            while let a = out.range(of: open), let b = out.range(of: close, range: a.upperBound..<out.endIndex) {
                out.removeSubrange(a.lowerBound..<b.upperBound)
            }
        }
        return out.replacingOccurrences(of: "<\\|?[A-Za-z_]+\\|>|<\\|[A-Za-z_]+\\|?>",
                                        with: "", options: .regularExpression)
    }

}
