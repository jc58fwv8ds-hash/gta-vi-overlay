import Foundation
import CoreGraphics
import AVFoundation
import Darwin

/// Phase 5W-1: Vision text recognition in a separate process.
///
/// The app's own executable runs as the worker when launched with
/// `--ocr-worker <kind>` (kind: subtitle, subtitle-ja, screen). It never
/// starts AppKit and never touches the camera, so it needs no TCC grant,
/// and it carries the app's signature. Each worker owns its own Vision
/// state: a wedge in Vision's process-wide capacity queue
/// (VNControlledCapacityTasksQueue, the 2026-11-28 sample) stays inside
/// that worker, and killing the worker clears it — the app keeps its
/// capture, recording and windows. Design: docs/ocr-worker-design-2026-11-28.md.
///
/// Wire format (little endian), one request in flight per worker:
///   request : "OCRQ" u32 id, u8 op, u32 width, u32 height, u32 bytesPerRow,
///             u32 bitmapInfo, u32 colorSpaceNameLength, u32 payloadLength,
///             colorSpaceName (UTF-8), payload (the source image's own bytes)
/// The pixels travel unconverted, with their format and colour space,
/// so the worker sees the same image the app holds: a redraw into
/// device RGB shifted recorded frames (CoreMedia 709) just enough to
/// change borderline OCR results (bench, 2026-11-28 (Sat)).
///   response: "OCRA" u32 id, u32 jsonLength, JSON
/// op: 0 recognize, 1 ping, 2 hang (debug: never answers; used to test
/// the client's kill-and-replace path).
enum OCRWorkerWire {
    static let requestMagic: [UInt8] = Array("OCRQ".utf8)
    static let responseMagic: [UInt8] = Array("OCRA".utf8)
    enum Op: UInt8 { case recognize = 0, ping = 1, hang = 2 }

    static func appendU32(_ value: UInt32, to data: inout Data) {
        var little = value.littleEndian
        withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
    }

    static func u32(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        UInt32(bytes[offset]) | UInt32(bytes[offset + 1]) << 8
            | UInt32(bytes[offset + 2]) << 16 | UInt32(bytes[offset + 3]) << 24
    }

    /// Reads exactly `count` bytes; nil on EOF or error.
    static func readExactly(_ fd: Int32, _ count: Int) -> [UInt8]? {
        var buffer = [UInt8](repeating: 0, count: count)
        var filled = 0
        while filled < count {
            let n = buffer.withUnsafeMutableBytes {
                read(fd, $0.baseAddress! + filled, count - filled)
            }
            if n > 0 { filled += n; continue }
            if n < 0, errno == EINTR { continue }
            return nil
        }
        return buffer
    }

    /// Writes everything before `deadline` (CFAbsoluteTime) on a
    /// non-blocking descriptor, waiting with poll() when the pipe is
    /// full. A worker that stops reading (frozen, wedged before it
    /// reads the next request) fills the 64 KB pipe within one frame;
    /// a plain blocking write then hung the client forever and every
    /// later frame queued behind its lock (live test 2026-11-28 (Sat)
    /// 21:55: SIGSTOP on the subtitle worker stopped subtitles for
    /// good, because only the reply wait had a deadline).
    static func writeAll(_ fd: Int32, _ data: Data, deadline: CFAbsoluteTime) -> Bool {
        data.withUnsafeBytes { raw -> Bool in
            var offset = 0
            while offset < raw.count {
                let n = write(fd, raw.baseAddress! + offset, raw.count - offset)
                if n > 0 { offset += n; continue }
                if n < 0, errno == EINTR { continue }
                guard n < 0, errno == EAGAIN else { return false }
                let remaining = Int32(max(0, (deadline - CFAbsoluteTimeGetCurrent()) * 1_000))
                guard remaining > 0 else { return false }
                var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                let ready = poll(&pfd, 1, remaining)
                if ready < 0, errno == EINTR { continue }
                if ready <= 0 { return false }
            }
            return true
        }
    }

    static func writeAll(_ fd: Int32, _ data: Data) -> Bool {
        data.withUnsafeBytes { raw -> Bool in
            var offset = 0
            while offset < raw.count {
                let n = write(fd, raw.baseAddress! + offset, raw.count - offset)
                if n > 0 { offset += n; continue }
                if n < 0, errno == EINTR { continue }
                return false
            }
            return true
        }
    }

    struct Pixels {
        let data: Data
        let bytesPerRow: Int
        let bitmapInfo: UInt32
        let colorSpaceName: String
    }

    /// The image's own 32-bit pixel bytes with their format and colour
    /// space; other formats are drawn into BGRA device RGB.
    static func rawPixels(of image: CGImage) -> Pixels? {
        if image.bitsPerPixel == 32, image.bitsPerComponent == 8,
           let name = image.colorSpace?.name as String?,
           let data = image.dataProvider?.data as Data?,
           data.count >= image.bytesPerRow * image.height {
            return Pixels(data: data, bytesPerRow: image.bytesPerRow,
                          bitmapInfo: image.bitmapInfo.rawValue, colorSpaceName: name)
        }
        guard let drawn = pixels(of: image) else { return nil }
        return Pixels(data: drawn.data, bytesPerRow: drawn.bytesPerRow,
                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                          | CGBitmapInfo.byteOrder32Little.rawValue,
                      colorSpaceName: CGColorSpace.sRGB as String)
    }

    static func image(width: Int, height: Int, bytesPerRow: Int, bitmapInfo: UInt32,
                      colorSpaceName: String, data: Data) -> CGImage? {
        guard let provider = CGDataProvider(data: data as CFData),
              let space = CGColorSpace(name: colorSpaceName as CFString) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: bytesPerRow, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
                       provider: provider, decode: nil, shouldInterpolate: false,
                       intent: .defaultIntent)
    }

    /// BGRA bytes of an image, drawn into a fresh context.
    static func pixels(of image: CGImage) -> (data: Data, bytesPerRow: Int)? {
        let width = image.width, height = image.height
        let bytesPerRow = width * 4
        var data = Data(count: bytesPerRow * height)
        let ok = data.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(
                data: raw.baseAddress, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: bytesPerRow,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                    | CGBitmapInfo.byteOrder32Little.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return ok ? (data, bytesPerRow) : nil
    }

    static func image(width: Int, height: Int, bytesPerRow: Int, data: Data) -> CGImage? {
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: bytesPerRow, space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue
                                                    | CGBitmapInfo.byteOrder32Little.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false,
                       intent: .defaultIntent)
    }
}

// MARK: - Worker side

/// Entry point of a worker process. Never returns.
func runOCRWorker(kind: String) -> Never {
    signal(SIGPIPE, SIG_IGN)
    let subtitle: SubtitleOCR? = kind.hasPrefix("subtitle")
        ? SubtitleOCR(japanese: kind == "subtitle-ja") : nil
    let screen: ScreenOCR? = kind == "screen" ? ScreenOCR() : nil
    let input: Int32 = 0, output: Int32 = 1
    // Addendum 24: every request runs inside its own autorelease pool.
    // Vision and CoreGraphics hand back autoreleased objects, and this
    // loop never returns to a run loop that would drain them - live on
    // 2026-12-07 the screen worker grew about 1.1 GB/min to 8.3 GB,
    // and the swap pressure stuttered the whole machine.
    while true {
        let served = autoreleasepool { () -> Bool in
            serveOCRWorkerRequest(kind: kind, subtitle: subtitle, screen: screen,
                                  input: input, output: output)
        }
        if !served { exit(0) }
    }
}

/// Serves one worker request; returns false when the worker should
/// exit (input closed, a short read, or an unrecoverable write).
private func serveOCRWorkerRequest(kind: String, subtitle: SubtitleOCR?,
                                   screen: ScreenOCR?, input: Int32,
                                   output: Int32) -> Bool {
    guard let header = OCRWorkerWire.readExactly(input, 33),
          Array(header[0..<4]) == OCRWorkerWire.requestMagic else { return false }
    let id = OCRWorkerWire.u32(header, at: 4)
    let op = OCRWorkerWire.Op(rawValue: header[8]) ?? .ping
    let width = Int(OCRWorkerWire.u32(header, at: 9))
    let height = Int(OCRWorkerWire.u32(header, at: 13))
    let bytesPerRow = Int(OCRWorkerWire.u32(header, at: 17))
    let bitmapInfo = OCRWorkerWire.u32(header, at: 21)
    let nameLength = Int(OCRWorkerWire.u32(header, at: 25))
    let length = Int(OCRWorkerWire.u32(header, at: 29))
    var colorSpaceName = CGColorSpace.sRGB as String
    if nameLength > 0 {
        guard let bytes = OCRWorkerWire.readExactly(input, nameLength) else { return false }
        colorSpaceName = String(decoding: bytes, as: UTF8.self)
    }
    var payload = Data()
    if length > 0 {
        guard let bytes = OCRWorkerWire.readExactly(input, length) else { return false }
        payload = Data(bytes)
    }
    var reply: [String: Any] = ["pid": Int(getpid())]
    switch op {
    case .ping:
        reply["status"] = "ok"
    case .hang:
        while true { sleep(3600) }
    case .recognize:
        let started = CFAbsoluteTimeGetCurrent()
        guard let image = OCRWorkerWire.image(width: width, height: height,
                                              bytesPerRow: bytesPerRow, bitmapInfo: bitmapInfo,
                                              colorSpaceName: colorSpaceName,
                                              data: payload) else {
            reply["status"] = "error"
            reply["error"] = "bad image"
            break
        }
        do {
            if let subtitle {
                let result = try subtitle.recognize(image)
                reply["status"] = "ok"
                reply["text"] = result.text
                reply["confidence"] = Double(result.confidence)
                reply["top"] = Double(result.top)
                reply["ocr_ms"] = result.ocrMilliseconds
                reply["boxes"] = result.lineBoxes
            } else if let screen {
                let blocks = try screen.recognizeBlocks(image)
                reply["status"] = "ok"
                reply["blocks"] = blocks.map {
                    ["text": $0.text, "x": $0.bounds.minX, "y": $0.bounds.minY,
                     "w": $0.bounds.width, "h": $0.bounds.height]
                }
            } else {
                reply["status"] = "error"
                reply["error"] = "unknown kind \(kind)"
            }
        } catch VisionGateError.busy {
            reply["status"] = "busy"
        } catch {
            reply["status"] = "error"
            reply["error"] = error.localizedDescription
        }
        reply["worker_ms"] = (CFAbsoluteTimeGetCurrent() - started) * 1_000
    }
    let json = (try? JSONSerialization.data(withJSONObject: reply)) ?? Data("{}".utf8)
    var frame = Data(OCRWorkerWire.responseMagic)
    OCRWorkerWire.appendU32(id, to: &frame)
    OCRWorkerWire.appendU32(UInt32(json.count), to: &frame)
    frame.append(json)
    guard OCRWorkerWire.writeAll(output, frame) else { return false }
    return true
}

// MARK: - Client side

/// One worker process and its pipes. Requests are serialized (one in
/// flight); a request that does not come back within its deadline
/// kills the worker, and the next request starts a fresh one.
final class OCRWorkerClient {
    enum ClientError: Error { case launchFailed(String), timeout, workerDied, badReply, budgetExhausted }

    /// Replacement budget (design 3.3): at most `budgetCount`
    /// replacements in any `budgetWindow` seconds. Past that the
    /// client refuses to launch again and the caller falls back to the
    /// in-process path and, ultimately, the app self-relaunch.
    static let budgetCount = 5
    static let budgetWindow: TimeInterval = 600
    private var replacementTimes: [CFAbsoluteTime] = []
    /// With the budget spent, one probe launch is still allowed per
    /// minute (supervisor note 2151: keep trying to recover at a low
    /// rate rather than giving up or restarting the app).
    static var probeInterval: TimeInterval = 60
    private var lastProbeAt: CFAbsoluteTime = 0
    var budgetExhausted: Bool {
        lock.lock(); defer { lock.unlock() }
        return budgetExhaustedLocked()
    }
    private func budgetExhaustedLocked() -> Bool {
        let now = CFAbsoluteTimeGetCurrent()
        replacementTimes.removeAll { now - $0 > Self.budgetWindow }
        return replacementTimes.count >= Self.budgetCount
    }
    private func noteReplacementLocked(_ reason: String) {
        var reason = reason
        // A worker that was not killed by us: say how it ended
        // (20:48:28 a worker was simply gone and nothing recorded why).
        if let process, !process.isRunning {
            let how = process.terminationReason == .uncaughtSignal ? "signal" : "exit"
            reason += "(\(how) \(process.terminationStatus))"
        }
        restarts += 1
        replacementTimes.append(CFAbsoluteTimeGetCurrent())
        // The first probe comes a full interval after the budget runs out.
        if budgetExhaustedLocked() { lastProbeAt = CFAbsoluteTimeGetCurrent() }
        onRestart?(kind, reason)
    }

    let kind: String
    private let executableURL: URL
    private let lock = NSLock()
    private var process: Process?
    private var toWorker: FileHandle?
    private var fromWorker: Int32 = -1
    private var fromWorkerHandle: FileHandle?
    private var nextID: UInt32 = 0
    /// Replacements since launch (kill on timeout or death).
    private(set) var restarts = 0
    /// Called after a worker is killed and replaced: (kind, reason).
    var onRestart: ((String, String) -> Void)?

    init(kind: String, executableURL: URL) {
        self.kind = kind
        self.executableURL = executableURL
        signal(SIGPIPE, SIG_IGN)
    }

    deinit { terminate() }

    var pid: Int32? { lock.lock(); defer { lock.unlock() }; return process?.processIdentifier }

    /// Addendum 12 (2026-12-02): when a worker times out, capture a
    /// stack sample of the hung process BEFORE killing it. The root
    /// cause of the occasional Vision wedge was never identified
    /// because every hang was killed unsampled (the one manual sample
    /// on 2026-11-28 showed a scan holding Vision's capacity slot).
    /// At most one sample per 10 minutes; files land in the
    /// diagnostics folder next to the session logs, newest 8 kept.
    private var lastSampleAt: CFAbsoluteTime = 0
    private func sampleHungWorkerLocked() -> Bool {
        let now = CFAbsoluteTimeGetCurrent()
        guard now - lastSampleAt > 600 else { return false }
        guard let process, process.isRunning else { return false }
        lastSampleAt = now
        let pid = process.processIdentifier
        let dir = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Application Support/GTAOverlay/diagnostics")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
        let file = dir.appendingPathComponent("worker-sample-\(kind)-\(stamp).txt")
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
        task.arguments = [String(pid), "1", "-file", file.path]
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        do { try task.run() } catch { return false }
        let until = CFAbsoluteTimeGetCurrent() + 5
        while task.isRunning, CFAbsoluteTimeGetCurrent() < until { usleep(50_000) }
        if task.isRunning { kill(task.processIdentifier, SIGKILL) }
        if let entries = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]) {
            let dated = entries.filter { $0.lastPathComponent.hasPrefix("worker-sample-") }
                .map { (url: $0, date: (try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast) }
                .sorted { $0.date > $1.date }
            for entry in dated.dropFirst(8) { try? FileManager.default.removeItem(at: entry.url) }
        }
        return FileManager.default.fileExists(atPath: file.path)
    }

    func terminate() {
        lock.lock(); defer { lock.unlock() }
        killLocked()
    }

    private func killLocked() {
        if let process, process.isRunning {
            let pid = process.processIdentifier
            kill(pid, SIGKILL)
            // Bounded wait, not waitUntilExit(): that call hung for good
            // in a test run (sampled: main thread parked in
            // -[NSConcreteTask waitUntilExit] after SIGKILL). SIGKILL is
            // not catchable; the process is gone or a zombie within
            // milliseconds, and Foundation reaps it on its own.
            let until = CFAbsoluteTimeGetCurrent() + 2
            while process.isRunning, kill(pid, 0) == 0, CFAbsoluteTimeGetCurrent() < until {
                usleep(5_000)
            }
        }
        // Close through the FileHandles only. A raw close() of the
        // read descriptor left the Pipe's FileHandle owning the number,
        // and releasing the old Process/Pipe closed it a second time —
        // by then the number belonged to the other slot's new pipe,
        // whose worker saw EOF on stdin and exited (live 22:02:21, and
        // reproduced by testPoolSurvivesFreezeThenKillOfTheOther).
        try? fromWorkerHandle?.close()
        try? toWorker?.close()
        process = nil
        toWorker = nil
        fromWorkerHandle = nil
        fromWorker = -1
    }

    private func launchLocked() throws {
        let process = Process()
        process.executableURL = executableURL
        process.arguments = ["--ocr-worker", kind]
        // The in-process subtitle OCR runs on a userInitiated queue;
        // a worker at the default QoS measured ~1.5x slower live
        // (p50 102 ms vs 66-72 ms, 2026-11-28 (Sat) 20:45).
        process.qualityOfService = .userInitiated
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { throw ClientError.launchFailed(error.localizedDescription) }
        self.process = process
        servedSinceLaunch = 0
        recognizedSinceLaunch = false
        toWorker = input.fileHandleForWriting
        let writeFD = input.fileHandleForWriting.fileDescriptor
        _ = fcntl(writeFD, F_SETFL, fcntl(writeFD, F_GETFL) | O_NONBLOCK)
        fromWorkerHandle = output.fileHandleForReading
        fromWorker = output.fileHandleForReading.fileDescriptor
    }

    /// Sends one request and waits for its reply, killing the worker
    /// if the deadline passes. Blocks the calling thread.
    /// A fresh worker's first request loads Vision's models and takes
    /// longer than a warm one (note 2352 P1-10: the screen worker's first
    /// recognize ran past its 8 s deadline five times in a row at start-up,
    /// every replacement was cold again, the budget ran out and reading
    /// was dead for a minute). The first request after a launch gets this
    /// much time at least.
    static var firstRequestTimeout: TimeInterval = 45

    /// Physical-footprint ceiling for a planned recycle (addendum
    /// 24, metric corrected by addendum 36). The original check read
    /// the worker's resident size, which counts Vision's purgeable
    /// IOSurface caches as resident: a live worker showed 2.5 GB
    /// resident at a true footprint of ~80 MB (vmmap, 2026-12-08
    /// (Tue)), so the backstop fired every few minutes of play and
    /// the restarts themselves stalled recognition. The footprint
    /// (ri_phys_footprint, the same measure the bench reports) only
    /// grows on a genuine runaway, which is what this backstop is
    /// for; 1.5 GB sits far above a healthy worker's ~100 MB.
    static var recycleFootprintBytes: Int64 = 1_500_000_000

    private static func footprintBytes(of pid: pid_t) -> Int64? {
        var info = rusage_info_v2()
        let ok = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V2, $0)
            }
        }
        return ok == 0 ? Int64(info.ri_phys_footprint) : nil
    }
    private var servedSinceLaunch = 0
    private var recognizedSinceLaunch = false

    func send(op: OCRWorkerWire.Op, image: CGImage?, timeout requested: TimeInterval) throws -> [String: Any] {
        lock.lock(); defer { lock.unlock() }
        var timeout = requested
        if process?.isRunning != true {
            if process != nil { noteReplacementLocked("died") }
            killLocked()
            if budgetExhaustedLocked() {
                let now = CFAbsoluteTimeGetCurrent()
                guard now - lastProbeAt >= Self.probeInterval else {
                    throw ClientError.budgetExhausted
                }
                lastProbeAt = now
                onRestart?(kind, "probe")
            }
            try launchLocked()
        }
        // Only a recognize loads Vision's models; pings and test hangs keep
        // their own deadlines.
        if op == .recognize, !recognizedSinceLaunch { timeout = max(timeout, Self.firstRequestTimeout) }
        nextID &+= 1
        let id = nextID
        var frame = Data(OCRWorkerWire.requestMagic)
        OCRWorkerWire.appendU32(id, to: &frame)
        frame.append(op.rawValue)
        var payload = Data(), width = 0, height = 0, bytesPerRow = 0
        var bitmapInfo: UInt32 = 0, name = Data()
        if let image, let pixels = OCRWorkerWire.rawPixels(of: image) {
            payload = pixels.data
            width = image.width; height = image.height; bytesPerRow = pixels.bytesPerRow
            bitmapInfo = pixels.bitmapInfo
            name = Data(pixels.colorSpaceName.utf8)
        }
        OCRWorkerWire.appendU32(UInt32(width), to: &frame)
        OCRWorkerWire.appendU32(UInt32(height), to: &frame)
        OCRWorkerWire.appendU32(UInt32(bytesPerRow), to: &frame)
        OCRWorkerWire.appendU32(bitmapInfo, to: &frame)
        OCRWorkerWire.appendU32(UInt32(name.count), to: &frame)
        OCRWorkerWire.appendU32(UInt32(payload.count), to: &frame)
        frame.append(name)
        frame.append(payload)
        // The request write keeps the caller's deadline (a frozen worker
        // must still fail fast); only the wait for a first recognize's
        // reply is extended (note 2352 P1-10).
        let writeDeadline = CFAbsoluteTimeGetCurrent() + requested
        let deadline = CFAbsoluteTimeGetCurrent() + timeout
        guard let toWorker else { throw ClientError.workerDied }
        guard OCRWorkerWire.writeAll(toWorker.fileDescriptor, frame, deadline: writeDeadline) else {
            // poll()'s millisecond rounding can return a hair early.
            let timedOut = CFAbsoluteTimeGetCurrent() >= writeDeadline - 0.01
            let sampled = timedOut ? sampleHungWorkerLocked() : false
            noteReplacementLocked(timedOut ? (sampled ? "write_timeout+sampled" : "write_timeout") : "write_failed"); killLocked()
            throw timedOut ? ClientError.timeout : ClientError.workerDied
        }
        var pfd = pollfd(fd: fromWorker, events: Int16(POLLIN), revents: 0)
        while true {
            let remaining = Int32(max(0, (deadline - CFAbsoluteTimeGetCurrent()) * 1_000))
            let ready = poll(&pfd, 1, remaining)
            if ready > 0 { break }
            if ready < 0, errno == EINTR { continue }
            let sampled = sampleHungWorkerLocked()
            noteReplacementLocked(sampled ? "timeout+sampled" : "timeout"); killLocked()
            throw ClientError.timeout
        }
        guard let header = OCRWorkerWire.readExactly(fromWorker, 12),
              Array(header[0..<4]) == OCRWorkerWire.responseMagic,
              OCRWorkerWire.u32(header, at: 4) == id,
              let body = OCRWorkerWire.readExactly(fromWorker,
                                                   Int(OCRWorkerWire.u32(header, at: 8))),
              let reply = try? JSONSerialization.jsonObject(with: Data(body)) as? [String: Any]
        else {
            noteReplacementLocked("bad_reply"); killLocked()
            throw ClientError.badReply
        }
        servedSinceLaunch += 1
        if op == .recognize { recognizedSinceLaunch = true }
        // Addendum 24 backstop: recycle a worker whose physical
        // footprint runs away, before it can pressure the whole
        // machine. A recycle is planned maintenance, not a failure -
        // it does not spend the replacement budget, and the next
        // request simply launches a fresh worker.
        if op == .recognize, let process, process.isRunning,
           let footprint = Self.footprintBytes(of: process.processIdentifier),
           footprint > Self.recycleFootprintBytes {
            onRestart?(kind, "rss_recycle \(footprint / 1_000_000)MB")
            killLocked()
        }
        return reply
    }
}

// MARK: - Bench (5W-1 acceptance)

/// `--ocr-worker-bench <video> [frames]`: pulls frames evenly from a
/// recording (AVAssetImageGenerator, no ffmpeg), runs subtitle and
/// screen OCR in process and through the workers, and prints whether
/// the results match, the latencies, the worker's first-request
/// (warm-up) time, its resident memory, and the kill-and-replace path.
func runOCRWorkerBench(videoPath: String, frameCount: Int) -> Never {
    func now() -> Double { CFAbsoluteTimeGetCurrent() }
    func percentile(_ values: [Double], _ p: Double) -> Double {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return 0 }
        return sorted[min(sorted.count - 1, Int(Double(sorted.count) * p))]
    }
    func rssMB(_ pid: Int32?) -> Double {
        guard let pid else { return -1 }
        var info = rusage_info_v2()
        let ok = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V2, $0)
            }
        }
        return ok == 0 ? Double(info.ri_phys_footprint) / 1_048_576 : -1
    }

    let asset = AVURLAsset(url: URL(fileURLWithPath: videoPath))
    let generator = AVAssetImageGenerator(asset: asset)
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero
    let duration = CMTimeGetSeconds(asset.duration)
    var frames: [CGImage] = []
    for index in 0..<frameCount {
        let seconds = duration * (Double(index) + 0.5) / Double(frameCount)
        if let image = try? generator.copyCGImage(at: CMTime(seconds: seconds, preferredTimescale: 600),
                                                  actualTime: nil) {
            frames.append(image)
        }
    }
    print("BENCH frames=\(frames.count) size=\(frames.first.map { "\($0.width)x\($0.height)" } ?? "-") duration=\(Int(duration))s")

    let executable = Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])
    let subtitleLocal = SubtitleOCR()
    let screenLocal = ScreenOCR()
    let subtitleWorker = OCRWorkerClient(kind: "subtitle", executableURL: executable)
    let screenWorker = OCRWorkerClient(kind: "screen", executableURL: executable)

    // Warm-up: launch to first answered recognize.
    // Cold start, one process at a time (the first bench ran all three
    // concurrently and every first perform hit its deadline).
    var started = now()
    _ = try? subtitleLocal.recognize(frames[0])
    let localFirstMs = (now() - started) * 1_000
    started = now()
    _ = try? subtitleWorker.send(op: .ping, image: nil, timeout: 60)
    let subtitleLaunchMs = (now() - started) * 1_000
    started = now()
    let firstReply = try? subtitleWorker.send(op: .recognize, image: frames[0], timeout: 60)
    let subtitleFirstMs = (now() - started) * 1_000
    started = now()
    let screenReply = try? screenWorker.send(op: .recognize, image: frames[0], timeout: 60)
    let screenFirstMs = (now() - started) * 1_000
    print(String(format: "BENCH warmup in-process first subtitle %.0f ms | subtitle worker: launch+ping %.0f ms, first recognize %.0f ms (%@) | screen worker: launch+first recognize %.0f ms (%@)",
                 localFirstMs, subtitleLaunchMs, subtitleFirstMs,
                 (firstReply?["status"] as? String) ?? "failed", screenFirstMs,
                 (screenReply?["status"] as? String) ?? "failed"))

    var subtitleMatch = 0, screenMatch = 0, nonEmpty = 0
    var subtitleRepeatMatch = 0, screenRepeatMatch = 0, screenRoundTripMatch = 0
    var localSub: [Double] = [], workerSub: [Double] = [], localScreen: [Double] = [], workerScreen: [Double] = []
    var mismatches: [String] = []
    for (index, frame) in frames.enumerated() {
        var t = now()
        let local = (try? subtitleLocal.recognize(frame))?.text ?? "<error>"
        localSub.append((now() - t) * 1_000)
        t = now()
        let remote = (try? subtitleWorker.send(op: .recognize, image: frame, timeout: 5))?["text"] as? String ?? "<error>"
        workerSub.append((now() - t) * 1_000)
        if local == remote { subtitleMatch += 1 } else {
            mismatches.append("subtitle #\(index): local=\(local.prefix(60)) | worker=\(remote.prefix(60))")
        }
        if !local.isEmpty { nonEmpty += 1 }

        t = now()
        let localBlocks = ((try? screenLocal.recognizeBlocks(frame)) ?? []).map(\.text)
        localScreen.append((now() - t) * 1_000)
        t = now()
        let reply = try? screenWorker.send(op: .recognize, image: frame, timeout: 15)
        workerScreen.append((now() - t) * 1_000)
        let remoteBlocks = ((reply?["blocks"] as? [[String: Any]]) ?? []).compactMap { $0["text"] as? String }
        if localBlocks == remoteBlocks { screenMatch += 1 } else {
            mismatches.append("screen #\(index): local=\(localBlocks.joined(separator: " | ").prefix(80)) || worker=\(remoteBlocks.joined(separator: " | ").prefix(80))")
        }
        // Baselines: the same frame again in process (Vision's own
        // run-to-run variation), and the frame after the BGRA round
        // trip the worker receives (transfer effect).
        if (try? subtitleLocal.recognize(frame))?.text == local { subtitleRepeatMatch += 1 }
        if ((try? screenLocal.recognizeBlocks(frame)) ?? []).map(\.text) == localBlocks { screenRepeatMatch += 1 }
        if let pixels = OCRWorkerWire.rawPixels(of: frame),
           let roundTrip = OCRWorkerWire.image(width: frame.width, height: frame.height,
                                               bytesPerRow: pixels.bytesPerRow,
                                               bitmapInfo: pixels.bitmapInfo,
                                               colorSpaceName: pixels.colorSpaceName,
                                               data: pixels.data),
           ((try? screenLocal.recognizeBlocks(roundTrip)) ?? []).map(\.text) == remoteBlocks {
            screenRoundTripMatch += 1
        }
    }
    print("BENCH subtitle match \(subtitleMatch)/\(frames.count) (non-empty \(nonEmpty)) | screen match \(screenMatch)/\(frames.count)")
    print("BENCH baseline: in-process repeat subtitle \(subtitleRepeatMatch)/\(frames.count), screen \(screenRepeatMatch)/\(frames.count) | in-process on round-tripped pixels vs worker (screen) \(screenRoundTripMatch)/\(frames.count)")
    print("BENCH source pixel format: bpc \(frames[0].bitsPerComponent) bpp \(frames[0].bitsPerPixel) alpha \(frames[0].alphaInfo.rawValue) order \(frames[0].bitmapInfo.rawValue) space \(frames[0].colorSpace?.name as String? ?? "-")")
    print(String(format: "BENCH subtitle ms  local p50 %.0f p95 %.0f max %.0f | worker (incl. transfer) p50 %.0f p95 %.0f max %.0f",
                 percentile(localSub, 0.5), percentile(localSub, 0.95), localSub.max() ?? 0,
                 percentile(workerSub, 0.5), percentile(workerSub, 0.95), workerSub.max() ?? 0))
    print(String(format: "BENCH screen ms    local p50 %.0f p95 %.0f max %.0f | worker (incl. transfer) p50 %.0f p95 %.0f max %.0f",
                 percentile(localScreen, 0.5), percentile(localScreen, 0.95), localScreen.max() ?? 0,
                 percentile(workerScreen, 0.5), percentile(workerScreen, 0.95), workerScreen.max() ?? 0))
    print(String(format: "BENCH memory (phys footprint) subtitle worker %.0f MB, screen worker %.0f MB, bench process %.0f MB",
                 rssMB(subtitleWorker.pid), rssMB(screenWorker.pid), rssMB(getpid())))
    for line in mismatches.prefix(10) { print("BENCH mismatch \(line)") }

    // Kill-and-replace path: a hung worker must be replaced and the
    // next request answered by a fresh process.
    let oldPID = subtitleWorker.pid
    started = now()
    var hangOutcome = "answered (unexpected)"
    do { _ = try subtitleWorker.send(op: .hang, image: nil, timeout: 2) } catch {
        hangOutcome = "\(error)"
    }
    let killMs = (now() - started) * 1_000
    started = now()
    let after = try? subtitleWorker.send(op: .recognize, image: frames[frames.count / 2], timeout: 10)
    let recoverMs = (now() - started) * 1_000
    print(String(format: "BENCH hang test: %@ after %.0f ms; old pid %d -> new pid %d; next recognize %@ in %.0f ms; restarts=%d",
                 hangOutcome, killMs, oldPID ?? -1, subtitleWorker.pid ?? -1,
                 (after?["status"] as? String) ?? "failed", recoverMs, subtitleWorker.restarts))
    subtitleWorker.terminate()
    screenWorker.terminate()
    exit(0)
}


/// Phase 5W-4: the full-screen OCR (reading mode, prompt scan,
/// revalidation) in its own worker process, separate from the
/// subtitle worker, so a wedge on this side — the 16:32 sample showed
/// the prompt scan holding Vision's capacity slot — cannot stall the
/// subtitles. Used while the `ocrScreenWorker` default is on (it
/// follows `ocrWorker` when unset). A request past its 8 s deadline
/// kills and replaces the worker and fails like any other OCR error;
/// with the replacement budget spent the in-process path is used.
final class ScreenOCRService {
    static let shared = ScreenOCRService()
    static let deadline: TimeInterval = 8
    var onDiagnostic: ((String, [String: Any]) -> Void)?
    private let lock = NSLock()
    private var client: OCRWorkerClient?
    private var unavailableLogged = false

    private var enabled: Bool {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: "ocrScreenWorker") != nil {
            return defaults.bool(forKey: "ocrScreenWorker")
        }
        // Workers are the default (note 2151); only an explicit
        // `ocrWorker = NO` runs Vision in process.
        return defaults.object(forKey: "ocrWorker") == nil || defaults.bool(forKey: "ocrWorker")
    }

    private func workerClient() -> OCRWorkerClient? {
        guard enabled, let executable = Bundle.main.executableURL else { return nil }
        lock.lock()
        if client == nil {
            let created = OCRWorkerClient(kind: "screen", executableURL: executable)
            created.onRestart = { [weak self, weak created] kind, reason in
                self?.onDiagnostic?("ocr_worker_restarted",
                                    ["kind": kind, "reason": reason,
                                     "restarts": created?.restarts ?? -1])
            }
            client = created
            onDiagnostic?("ocr_worker_enabled", ["kind": "screen"])
        }
        let current = client
        lock.unlock()
        guard let current else { return nil }
        return current
    }

    func recognizeBlocks(_ image: CGImage) throws -> [ScreenOCR.Block] {
        guard let worker = workerClient() else {
            return try ScreenOCR().recognizeBlocks(image)
        }
        // No in-process fallback while the worker is enabled: a
        // Vision wedge in this process can only be cleared by
        // restarting the app, which note 2151 rules out. With the
        // replacement budget spent the scan simply fails (the
        // client probes a fresh worker once a minute).
        let reply: [String: Any]
        do {
            reply = try worker.send(op: .recognize, image: image, timeout: Self.deadline)
            lock.lock(); unavailableLogged = false; lock.unlock()
        } catch OCRWorkerClient.ClientError.budgetExhausted {
            lock.lock()
            let first = !unavailableLogged
            unavailableLogged = true
            lock.unlock()
            if first {
                onDiagnostic?("ocr_worker_unavailable",
                              ["kind": "screen", "reason": "budget_exhausted",
                               "restarts": worker.restarts])
            }
            throw OCRWorkerClient.ClientError.budgetExhausted
        }
        switch reply["status"] as? String {
        case "ok":
            return ((reply["blocks"] as? [[String: Any]]) ?? []).compactMap { block in
                guard let text = block["text"] as? String,
                      let x = block["x"] as? Double, let y = block["y"] as? Double,
                      let w = block["w"] as? Double, let h = block["h"] as? Double else { return nil }
                return ScreenOCR.Block(text: text, bounds: CGRect(x: x, y: y, width: w, height: h))
            }
        case "busy":
            throw VisionGateError.busy
        default:
            throw OCRWorkerClient.ClientError.badReply
        }
    }

    /// Launches the screen worker and has it read one blank frame off
    /// the frame path, so the first real scan finds Vision loaded (note
    /// 2352 P1-10). Called when an input starts.
    func prewarm() {
        guard let worker = workerClient() else { return }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let started = Date()
            var ok = false
            if let blank = Self.blankFrame() {
                ok = (try? worker.send(op: .recognize, image: blank, timeout: 60)) != nil
            }
            self?.onDiagnostic?("ocr_worker_prewarmed", ["kind": "screen", "ok": ok,
                                                         "ms": Int(Date().timeIntervalSince(started) * 1000)])
        }
    }

    private static func blankFrame() -> CGImage? {
        guard let context = CGContext(data: nil, width: 640, height: 360, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(CGColor(gray: 0.2, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 640, height: 360))
        return context.makeImage()
    }

    func terminate() {
        lock.lock()
        let current = client
        client = nil
        lock.unlock()
        current?.terminate()
    }
}

/// Hot standby for the subtitle OCR (supervisor note 2156: a wedge
/// may cost the subtitles about half a second, never the app). Two
/// warmed worker processes; a frame goes to one of them, and if no
/// answer has come within `hedgeAfter` the SAME frame goes to the
/// other one at once and its answer is used. The slow worker keeps
/// its own hard deadline in the background: it either answers late
/// (and is simply idle again) or is killed at the deadline and
/// relaunched and warmed off the frame path. A hedge on a merely
/// slow frame costs one extra recognition and nothing else.
///
/// `hedgeAfter` 0.35 s: over 13,227 live worker recognitions the
/// slowest was 493 ms, p99.9 221 ms, p99 179 ms.
final class OCRWorkerPool {
    static var hedgeAfter: TimeInterval = 0.35
    static var hardDeadline: TimeInterval = 2
    enum PoolError: Error { case noIdleWorker, allFailed }

    let kind: String
    var onEvent: ((String, [String: Any]) -> Void)?
    private let clients: [OCRWorkerClient]
    private var busy: [Bool]
    private var terminated = false
    private var preferred = 0
    private let lock = NSLock()
    private let background = DispatchQueue(label: "GTAOverlay.ocrpool", attributes: .concurrent)

    init(kind: String, executableURL: URL) {
        self.kind = kind
        clients = [OCRWorkerClient(kind: kind, executableURL: executableURL),
                   OCRWorkerClient(kind: kind, executableURL: executableURL)]
        busy = [true, true]
        for index in clients.indices {
            clients[index].onRestart = { [weak self] kind, reason in
                self?.onEvent?("ocr_worker_restarted",
                               ["kind": kind, "slot": index, "reason": reason])
            }
        }
        // Warm one at a time: several processes loading Vision's model
        // at once on a freshly built binary made each first recognition
        // take 10-25 s (bench, 2026-11-28 (Sat) 20:3x).
        background.async { [weak self] in
            self?.warm(0)
            self?.warm(1)
        }
    }

    deinit { terminate() }

    func terminate() {
        lock.lock(); terminated = true; lock.unlock()
        clients.forEach { $0.terminate() }
    }

    var pids: [Int32?] { clients.map(\.pid) }

    /// Launch (if needed) and load Vision's model with a tiny frame, so
    /// a takeover never pays the cold first recognition.
    private func warm(_ index: Int) {
        lock.lock(); let dead = terminated; lock.unlock()
        guard !dead else { return }
        let context = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8,
                                bytesPerRow: 256, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)
        if let image = context?.makeImage() {
            // Generous: a cold model load must not be mistaken for a wedge.
            if (try? clients[index].send(op: .recognize, image: image, timeout: 60)) != nil {
                lock.lock(); busy[index] = false; lock.unlock()
                return
            }
        }
        // Warm-up failed (addendum 8, session D968ECA0): the slot used to
        // be marked idle anyway, so frames claimed a dead worker and
        // failed, and the failure was stamped as a completion — the
        // subtitle stall detector never fired and subtitles stayed dead
        // for a whole session. Keep the slot busy, say so, and keep
        // warming in the background until a worker actually answers.
        onEvent?("ocr_worker_warm_failed", ["kind": kind, "slot": index])
        background.asyncAfter(deadline: .now() + 5) { [weak self] in
            self?.warm(index)
        }
    }

    private func claim(preferring first: Int?) -> Int? {
        lock.lock(); defer { lock.unlock() }
        let order = first.map { [$0, 1 - $0] } ?? [preferred, 1 - preferred]
        for index in order where !busy[index] {
            busy[index] = true
            return index
        }
        return nil
    }

    /// Runs one request on `index` in the background; `done` gets the
    /// reply (or nil on failure). After a failure the worker is
    /// relaunched and warmed before it is offered again.
    private func start(_ index: Int, image: CGImage,
                       done: @escaping ([String: Any]?) -> Void) {
        background.async { [weak self] in
            guard let self else { return }
            let reply = try? self.clients[index].send(op: .recognize, image: image,
                                                      timeout: Self.hardDeadline)
            done(reply)
            if reply == nil {
                self.warm(index)          // clears busy when warm
            } else {
                self.lock.lock(); self.busy[index] = false; self.lock.unlock()
            }
        }
    }

    /// One frame's recognition, with the hedge. Blocks the caller.
    func recognize(_ image: CGImage) throws -> [String: Any] {
        guard let first = claim(preferring: nil) else { throw PoolError.noIdleWorker }
        let started = CFAbsoluteTimeGetCurrent()
        let firstDone = DispatchSemaphore(value: 0)
        var firstReply: [String: Any]?
        let replyLock = NSLock()
        start(first, image: image) { reply in
            replyLock.lock(); firstReply = reply; replyLock.unlock()
            firstDone.signal()
        }
        if firstDone.wait(timeout: .now() + Self.hedgeAfter) == .success {
            replyLock.lock(); let reply = firstReply; replyLock.unlock()
            if let reply { return reply }
            // Failed fast (worker died): fall through to the other one.
        }
        guard let second = claim(preferring: 1 - first) else {
            // No standby free: wait out the first request.
            _ = firstDone.wait(timeout: .now() + Self.hardDeadline)
            replyLock.lock(); let reply = firstReply; replyLock.unlock()
            if let reply { return reply }
            throw PoolError.allFailed
        }
        let secondDone = DispatchSemaphore(value: 0)
        var secondReply: [String: Any]?
        start(second, image: image) { reply in
            replyLock.lock(); secondReply = reply; replyLock.unlock()
            secondDone.signal()
        }
        _ = secondDone.wait(timeout: .now() + Self.hardDeadline)
        replyLock.lock(); let reply = secondReply ?? firstReply; replyLock.unlock()
        let waited = (CFAbsoluteTimeGetCurrent() - started) * 1_000
        lock.lock(); preferred = second; lock.unlock()
        onEvent?("ocr_worker_hedged", ["kind": kind, "from_slot": first, "to_slot": second,
                                       "elapsed_ms": waited, "ok": reply != nil])
        if let reply { return reply }
        throw PoolError.allFailed
    }
}


/// `--textiness-bench <video> [frames]`: for frames pulled evenly from a
/// recording, prints CaptureSource.textiness next to whether the
/// subtitle OCR found any text, to calibrate the idle threshold
/// (note 2158). Runs Vision in this process only.
func runTextinessBench(videoPath: String, frameCount: Int) -> Never {
    let asset = AVURLAsset(url: URL(fileURLWithPath: videoPath))
    let generator = AVAssetImageGenerator(asset: asset)
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero
    let duration = CMTimeGetSeconds(asset.duration)
    let ocr = SubtitleOCR()
    var withText: [Int] = [], withoutText: [Int] = []
    for index in 0..<frameCount {
        let seconds = duration * (Double(index) + 0.5) / Double(frameCount)
        guard let image = try? generator.copyCGImage(at: CMTime(seconds: seconds, preferredTimescale: 600),
                                                     actualTime: nil),
              let pixels = OCRWorkerWire.pixels(of: image) else { continue }
        let score = pixels.data.withUnsafeBytes { raw in
            CaptureSource.textiness(raw.bindMemory(to: UInt8.self).baseAddress!,
                                    width: image.width, height: image.height,
                                    bytesPerRow: pixels.bytesPerRow, stride: 4, offset: 1)
        }
        let text = (try? ocr.recognize(image))?.text ?? ""
        if text.isEmpty { withoutText.append(score) } else { withText.append(score) }
        print("TEXTINESS \(String(format: "%6.1f", seconds))s score \(score) text \(text.isEmpty ? "-" : String(text.replacingOccurrences(of: "\n", with: " / ").prefix(50)))")
    }
    func summary(_ values: [Int]) -> String {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return "n=0" }
        return "n=\(sorted.count) min \(sorted.first!) p10 \(sorted[sorted.count / 10]) median \(sorted[sorted.count / 2]) p90 \(sorted[sorted.count * 9 / 10]) max \(sorted.last!)"
    }
    print("TEXTINESS_SUMMARY with text: \(summary(withText)) | without text: \(summary(withoutText))")
    exit(0)
}
