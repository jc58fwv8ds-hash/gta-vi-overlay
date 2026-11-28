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
}
