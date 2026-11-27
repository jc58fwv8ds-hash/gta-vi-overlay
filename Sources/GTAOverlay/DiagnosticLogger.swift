import Foundation

/// Diagnostic text is game-derived and is written only outside the checkout.
final class DiagnosticLogger {
    let url: URL
    private let handle: FileHandle

    init() throws {
        let directory = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Application Support/GTAOverlay/diagnostics", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        url = directory.appendingPathComponent("session-\(UUID().uuidString).jsonl")
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        handle = try FileHandle(forWritingTo: url)
    }

    deinit { try? handle.close() }

    func record(_ phase: String, id: Int? = nil, seconds: TimeInterval? = nil,
                fields: [String: Any] = [:]) {
        var value: [String: Any] = ["phase": phase, "at": Date().ISO8601Format()]
        if let id { value["id"] = id }
        if let seconds { value["video_seconds"] = seconds }
        for (key, field) in fields { value[key] = field }
        do {
            let data = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
            try handle.write(contentsOf: data + Data([0x0A]))
            try handle.synchronize()
        } catch {
            fputs("Diagnostic log write failed: \(error.localizedDescription)\n", stderr)
        }
    }
}
