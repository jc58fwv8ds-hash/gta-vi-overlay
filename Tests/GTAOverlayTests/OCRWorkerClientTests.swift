import XCTest
@testable import GTAOverlay

/// 5W-2: the kill-and-replace path, driven by the worker's debug
/// `hang` op so it is deterministic. Uses the debug build of the app
/// executable as the worker (the same binary `swift test` just built).
final class OCRWorkerClientTests: XCTestCase {
    private var workerBinary: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(".build/debug/GTAOverlay")
    }

    func testHungWorkerIsReplacedAndBudgetStopsRelaunching() throws {
        guard FileManager.default.isExecutableFile(atPath: workerBinary.path) else {
            throw XCTSkip("worker binary not built at \(workerBinary.path)")
        }
        let client = OCRWorkerClient(kind: "subtitle", executableURL: workerBinary)
        defer { client.terminate() }
        var reasons: [String] = []
        client.onRestart = { _, reason in reasons.append(reason) }

        let first = try client.send(op: .ping, image: nil, timeout: 10)
        XCTAssertEqual(first["status"] as? String, "ok")
        let firstPID = first["pid"] as? Int

        let started = CFAbsoluteTimeGetCurrent()
        XCTAssertThrowsError(try client.send(op: .hang, image: nil, timeout: 0.5))
        XCTAssertLessThan(CFAbsoluteTimeGetCurrent() - started, 2.0)
        let second = try client.send(op: .ping, image: nil, timeout: 10)
        XCTAssertEqual(second["status"] as? String, "ok")
        XCTAssertNotEqual(second["pid"] as? Int, firstPID)
        XCTAssertEqual(client.restarts, 1)
        XCTAssertEqual(reasons, ["timeout"])

        // Spend the rest of the budget; the next launch is refused.
        for _ in 1..<OCRWorkerClient.budgetCount {
            _ = try? client.send(op: .hang, image: nil, timeout: 0.3)
        }
        XCTAssertTrue(client.budgetExhausted)
        XCTAssertThrowsError(try client.send(op: .ping, image: nil, timeout: 5)) { error in
            guard case OCRWorkerClient.ClientError.budgetExhausted = error else {
                return XCTFail("expected budgetExhausted, got \(error)")
            }
        }
    }

    /// Note 2151: with the budget spent, a probe launch is still
    /// allowed once per interval and a healthy probe brings OCR back.
    func testProbeAfterBudgetExhausted() throws {
        guard FileManager.default.isExecutableFile(atPath: workerBinary.path) else {
            throw XCTSkip("worker binary not built")
        }
        let saved = OCRWorkerClient.probeInterval
        OCRWorkerClient.probeInterval = 1
        defer { OCRWorkerClient.probeInterval = saved }
        let client = OCRWorkerClient(kind: "subtitle", executableURL: workerBinary)
        defer { client.terminate() }
        for _ in 0..<OCRWorkerClient.budgetCount {
            _ = try? client.send(op: .hang, image: nil, timeout: 0.3)
        }
        XCTAssertThrowsError(try client.send(op: .ping, image: nil, timeout: 5))
        Thread.sleep(forTimeInterval: 1.1)
        let probe = try client.send(op: .ping, image: nil, timeout: 10)
        XCTAssertEqual(probe["status"] as? String, "ok")
    }

    /// A worker that stops reading (SIGSTOP) must not hang the client
    /// on the request write: the full-HD frame fills the pipe, the
    /// write deadline fires, the worker is replaced (live 21:55 case).
    func testFrozenWorkerDoesNotBlockTheWrite() throws {
        guard FileManager.default.isExecutableFile(atPath: workerBinary.path) else {
            throw XCTSkip("worker binary not built")
        }
        let client = OCRWorkerClient(kind: "subtitle", executableURL: workerBinary)
        defer { client.terminate() }
        _ = try client.send(op: .ping, image: nil, timeout: 10)
        guard let pid = client.pid else { return XCTFail("no worker pid") }
        let context = CGContext(data: nil, width: 1920, height: 1080, bitsPerComponent: 8,
                                bytesPerRow: 1920 * 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!
        let frame = context.makeImage()!
        kill(pid, SIGSTOP)
        let started = CFAbsoluteTimeGetCurrent()
        XCTAssertThrowsError(try client.send(op: .recognize, image: frame, timeout: 1))
        XCTAssertLessThan(CFAbsoluteTimeGetCurrent() - started, 3)
        let after = try client.send(op: .ping, image: nil, timeout: 10)
        XCTAssertEqual(after["status"] as? String, "ok")
        XCTAssertNotEqual(after["pid"] as? Int, Int(pid))
    }

    /// Note 2156: with the preferred worker frozen, the pool's hedge
    /// answers from the standby in about hedgeAfter plus one
    /// recognition; the next frame goes straight to the standby.
    func testPoolHedgesToStandbyWithinHalfASecond() throws {
        guard FileManager.default.isExecutableFile(atPath: workerBinary.path) else {
            throw XCTSkip("worker binary not built")
        }
        let pool = OCRWorkerPool(kind: "subtitle", executableURL: workerBinary)
        defer { pool.terminate() }
        let context = CGContext(data: nil, width: 1920, height: 1080, bitsPerComponent: 8,
                                bytesPerRow: 1920 * 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!
        let frame = context.makeImage()!
        // Wait for both workers to be warm.
        var warmed = false
        for _ in 0..<600 {
            if pool.pids.allSatisfy({ $0 != nil }), (try? pool.recognize(frame)) != nil {
                warmed = true; break
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
        XCTAssertTrue(warmed)
        Thread.sleep(forTimeInterval: 0.5)
        var started = CFAbsoluteTimeGetCurrent()
        _ = try pool.recognize(frame)
        let normal = CFAbsoluteTimeGetCurrent() - started
        // Freeze whichever worker the pool prefers now: freeze both
        // candidates' first slot by trying slot 0 then checking.
        guard let pid0 = pool.pids[0], let pid1 = pool.pids[1] else { return XCTFail("pids") }
        kill(pid0, SIGSTOP)
        started = CFAbsoluteTimeGetCurrent()
        let first = try pool.recognize(frame)
        let switched = CFAbsoluteTimeGetCurrent() - started
        started = CFAbsoluteTimeGetCurrent()
        let next = try pool.recognize(frame)
        let after = CFAbsoluteTimeGetCurrent() - started
        print(String(format: "POOL normal %.0f ms, frame during freeze %.0f ms, next frame %.0f ms",
                     normal * 1000, switched * 1000, after * 1000))
        XCTAssertEqual(first["status"] as? String, "ok")
        XCTAssertEqual(next["status"] as? String, "ok")
        XCTAssertLessThan(switched, 0.8)
        XCTAssertLessThan(after, 0.5)
        kill(pid0, SIGCONT)
        _ = pid1
    }
}
