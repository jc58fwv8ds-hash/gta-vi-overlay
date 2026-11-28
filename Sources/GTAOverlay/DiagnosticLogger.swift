import Foundation

/// Diagnostic text is game-derived and is written only outside the checkout.
///
/// Writes are serialized on a dedicated queue (review item 14): record()
/// used to write to one FileHandle directly from the main, capture,
/// audio, recorder and translation threads with no ordering guarantee,
/// and the per-record synchronize() could stall whichever thread called
/// it — including the capture pipeline. Callers now only serialize and
/// enqueue; flush() blocks until the queue has drained.
///
/// Backlog and durability (fourth review 4R.1): the queue used to be
/// unbounded and every record paid a synchronize(). The backlog is
/// now capped — past the limit, low-priority records are dropped and
/// counted (logger_dropped reports the running total) instead of
/// piling up behind a stalled disk, while critical phases (the
/// recording lifecycle, failures, the self-relaunch) are never
/// dropped. synchronize() is batched — at most once a second or
/// every 64 records — except critical records, which synchronize
/// immediately. close() ends logging in order: stop accepting,
/// drain, synchronize, close.
final class DiagnosticLogger {
    let url: URL
    private let handle: FileHandle
    private let queue = DispatchQueue(label: "local.gtaoverlay.diagnostics")

    private let stateLock = NSLock()
    private var queuedRecords = 0
    private var droppedRecords = 0
    private var closed = false
    private var handleClosed = false
    // Sync-batching state, confined to the write queue.
    private var recordsSinceSync = 0
    private var lastSyncAt = Date.distantPast

    private static let backlogLimit = 2048

    /// Phases whose loss would blind exactly the investigations
    /// the log exists for: the recording lifecycle, every
    /// failure, the self-relaunch, and the drop reports
    /// themselves.
    private static func isCritical(_ phase: String) -> Bool {
        phase.hasPrefix("recording_") || phase.hasSuffix("_failed")
            || phase == "app_self_relaunch" || phase == "logger_dropped"
    }

    init() throws {
        let directory = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Application Support/GTAOverlay/diagnostics", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        Self.sweepOldSessions(in: directory)
        url = directory.appendingPathComponent("session-\(UUID().uuidString).jsonl")
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        handle = try FileHandle(forWritingTo: url)
    }

    deinit {
        stateLock.lock()
        let shouldClose = !handleClosed
        handleClosed = true
        stateLock.unlock()
        if shouldClose { try? handle.close() }
    }

    /// Session logs are diagnostics, not user data: without a
    /// sweep they accumulated forever (27 files / 16 MB after one
    /// heavy day, and every frame's OCR text is in them). At
    /// startup, before this session's own file exists, keep the
    /// newest 20 sessions and drop anything older than 7 days.
    private static func sweepOldSessions(in directory: URL) {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]) else { return }
        let dated = entries
            .filter { $0.lastPathComponent.hasPrefix("session-")
                && $0.pathExtension == "jsonl" }
            .map { url -> (URL, Date) in
                let date = (try? url.resourceValues(
                    forKeys: [.contentModificationDateKey]))?
                    .contentModificationDate ?? .distantPast
                return (url, date)
            }
            .sorted { $0.1 > $1.1 }
        let cutoff = Date().addingTimeInterval(-7 * 24 * 3600)
        for (index, entry) in dated.enumerated() {
            if index >= 20 || entry.1 < cutoff {
                try? fm.removeItem(at: entry.0)
            }
        }
    }

    func record(_ phase: String, id: Int? = nil, seconds: TimeInterval? = nil,
                fields: [String: Any] = [:]) {
        var value: [String: Any] = ["phase": phase, "at": Date().ISO8601Format()]
        if let id { value["id"] = id }
        if let seconds { value["video_seconds"] = seconds }
        for (key, field) in fields { value[key] = field }
        let data: Data
        do {
            data = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
        } catch {
            fputs("Diagnostic log write failed: \(error.localizedDescription)\n", stderr)
            return
        }
        let critical = Self.isCritical(phase)
        stateLock.lock()
        if closed {
            stateLock.unlock()
            return
        }
        if !critical && queuedRecords >= Self.backlogLimit {
            droppedRecords += 1
            let total = droppedRecords
            stateLock.unlock()
            // Periodic, not per-drop: one report per hundred.
            if total % 100 == 1 {
                record("logger_dropped", fields: ["dropped_total": total])
            }
            return
        }
        queuedRecords += 1
        stateLock.unlock()
        queue.async { [self, handle] in
            defer {
                stateLock.lock()
                queuedRecords -= 1
                stateLock.unlock()
            }
            do {
                try handle.write(contentsOf: data + Data([0x0A]))
                recordsSinceSync += 1
                let now = Date()
                if critical || recordsSinceSync >= 64
                    || now.timeIntervalSince(lastSyncAt) >= 1 {
                    try handle.synchronize()
                    recordsSinceSync = 0
                    lastSyncAt = now
                }
            } catch {
                fputs("Diagnostic log write failed: \(error.localizedDescription)\n", stderr)
            }
        }
    }

    /// Waits until every queued record has been written and the
    /// file synchronized, without ending logging. Called on the
    /// paths that need the tail of the log durable right now
    /// (the self-relaunch records itself before handing over).
    func flush() {
        queue.sync {
            try? handle.synchronize()
            recordsSinceSync = 0
            lastSyncAt = Date()
        }
    }

    /// Ends logging in order (fourth review 4R.1): stop
    /// accepting records, drain the queue, synchronize, close
    /// the file. Idempotent — deinit still closes a logger that
    /// was never closed explicitly.
    func close() {
        stateLock.lock()
        if closed {
            stateLock.unlock()
            return
        }
        closed = true
        stateLock.unlock()
        queue.sync {
            try? handle.synchronize()
            stateLock.lock()
            if !handleClosed {
                handleClosed = true
                try? handle.close()
            }
            stateLock.unlock()
        }
    }
}
