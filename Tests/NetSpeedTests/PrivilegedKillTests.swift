import XCTest
@testable import NetSpeed

/// 只验证提权 shell 里跑的那条命令，以普通用户身份执行，不弹授权框。
final class PrivilegedKillTests: XCTestCase {
    private var child: Process!

    override func setUpWithError() throws {
        child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sleep")
        child.arguments = ["30"]
        try child.run()
    }

    override func tearDown() {
        if child.isRunning { child.terminate() }
        child.waitUntilExit()
    }

    private func sh(_ command: String) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", command]
        try p.run()
        p.waitUntilExit()
    }

    func testKillsWhenStartTimeMatches() throws {
        let pid = Int(child.processIdentifier)
        let stamp = try XCTUnwrap(PrivilegedKill.startStamp(pid: pid))
        try sh(PrivilegedKill.command(pid: pid, startStamp: stamp))
        child.waitUntilExit()
        XCTAssertEqual(child.terminationReason, .uncaughtSignal)
    }

    /// PID 已被别的进程复用：不能杀。
    func testSparesReusedPid() throws {
        try sh(PrivilegedKill.command(pid: Int(child.processIdentifier), startStamp: "Thu Jan  1 00:00:00 1970"))
        usleep(200_000)
        XCTAssertTrue(child.isRunning)
    }

    func testRootProcessHasStampAndExitedHasNone() {
        XCTAssertNotNil(PrivilegedKill.startStamp(pid: 1))
        child.terminate()
        child.waitUntilExit()
        XCTAssertNil(PrivilegedKill.startStamp(pid: Int(child.processIdentifier)))
    }
}
