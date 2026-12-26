import XCTest
@testable import NetSpeed

final class MemoryAlertTests: XCTestCase {
    private let gb: UInt64 = 1_073_741_824
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    private func proc(_ pid: Int, _ gbs: UInt64, start: UInt64 = 1) -> MemProcess {
        MemProcess(identity: ProcessIdentity(pid: pid, startTime: start), name: "p\(pid)", mem: gbs * gb)
    }

    private func spawn(_ script: String) throws -> (Process, MemProcess) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = ["-c", script]
        try p.run()
        addTeardownBlock { if p.isRunning { kill(p.processIdentifier, SIGKILL) } }
        Thread.sleep(forTimeInterval: 0.3)
        let found = try XCTUnwrap(ProcessLister().memoryProcesses().first { $0.pid == Int(p.processIdentifier) })
        return (p, found)
    }

    func testOversizedProcessFiresOnFirstSampleThenOnlyAfterRemindInterval() {
        var policy = ProcessMemoryPolicy(limitBytes: 24 * gb)
        XCTAssertEqual(policy.evaluate([proc(1, 23)], now: t0), [])
        XCTAssertEqual(policy.evaluate([proc(1, 24), proc(2, 1)], now: t0), [proc(1, 24)])
        XCTAssertEqual(policy.evaluate([proc(1, 40)], now: t0.addingTimeInterval(1799)), [])
        XCTAssertEqual(policy.evaluate([proc(1, 40)], now: t0.addingTimeInterval(1800)), [proc(1, 40)])
    }

    func testReusedPIDCountsAsNewProcess() {
        var policy = ProcessMemoryPolicy(limitBytes: 24 * gb)
        _ = policy.evaluate([proc(1, 30, start: 1)], now: t0)
        XCTAssertEqual(policy.evaluate([proc(1, 30, start: 2)], now: t0.addingTimeInterval(10)).count, 1)
    }

    func testGuardReportsOversizedProcessOnFirstCheck() {
        let suite = "MemoryAlertTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let memoryGuard = MemoryGuard(prefs: Preferences(defaults: defaults), processLimitBytes: 1)
        let exp = expectation(description: "alert")
        memoryGuard.onAlert = { alert in
            XCTAssertEqual(alert.processes.count, 3)
            XCTAssertTrue(alert.title.contains(alert.processes[0].name))
            exp.fulfill()
        }
        memoryGuard.check()
        wait(for: [exp], timeout: 10)
    }

    func testTerminatorRefusesMismatchedIdentity() throws {
        let (p, found) = try spawn("sleep 30; true")
        let stale = ProcessIdentity(pid: found.pid, startTime: found.identity.startTime &+ 1)
        XCTAssertEqual(ProcessTerminator.terminate(stale, force: true), .gone)
        XCTAssertTrue(p.isRunning)
        XCTAssertEqual(ProcessTerminator.terminate(found.identity, force: false), .sent)
        p.waitUntilExit()
        XCTAssertFalse(ProcessLister.isAlive(found.identity))
    }

    func testStubbornProcessOffersForceQuit() throws {
        let (p, found) = try spawn("trap '' TERM; while :; do sleep 0.1; done")
        let model = MemoryAlertModel(graceSeconds: 0.5)
        model.load(MemoryAlert(title: "t", message: "m", processes: [found]))
        model.terminate(found.identity)
        XCTAssertEqual(model.rows[0].state, .quitting)
        RunLoop.main.run(until: Date().addingTimeInterval(1))
        XCTAssertEqual(model.rows[0].state, .unresponsive)
        model.terminate(found.identity)
        p.waitUntilExit()
        RunLoop.main.run(until: Date().addingTimeInterval(1))
        XCTAssertEqual(model.rows[0].state, .ended)
    }

    func testRefreshKeepsRowOrderAndMarksEnded() {
        let model = MemoryAlertModel()
        model.load(MemoryAlert(title: "t", message: "m", processes: [proc(1, 30), proc(2, 5)]))
        model.refresh([proc(3, 50), proc(2, 40)])
        XCTAssertEqual(model.rows.map(\.id.pid), [1, 2])
        XCTAssertEqual(model.rows.map(\.state), [.ended, .running])
        XCTAssertEqual(model.rows[1].bytes, 40 * gb)
    }
}
