import XCTest
@testable import NetSpeed

final class MemoryGuardTests: XCTestCase {
    private let gb: UInt64 = 1_073_741_824
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    private func makePolicy() -> MemoryAlertPolicy {
        MemoryAlertPolicy(swapThresholdBytes: 10 * gb, sustainedSamples: 3, remindInterval: 1800, clearRatio: 0.8)
    }

    /// 每 10 秒喂一次，返回每次的触发结果。
    private func feed(_ policy: inout MemoryAlertPolicy, swapGB: [Double], pressure: MemoryPressureLevel = .normal,
                      from start: TimeInterval = 0) -> [MemoryAlertPolicy.Trigger?] {
        swapGB.enumerated().map { i, v in
            policy.evaluate(swapUsed: UInt64(v * Double(gb)), pressure: pressure,
                            now: t0.addingTimeInterval(start + Double(i) * 10))
        }
    }

    func testBelowThresholdNeverFires() {
        var p = makePolicy()
        XCTAssertEqual(feed(&p, swapGB: [1, 5, 9.9, 9.9, 9.9]), [nil, nil, nil, nil, nil])
        XCTAssertFalse(p.isAlerting)
    }

    func testFiresOnlyAfterSustained() {
        var p = makePolicy()
        XCTAssertEqual(feed(&p, swapGB: [12, 12, 12, 12]), [nil, nil, .swap, nil])
        XCTAssertTrue(p.isAlerting)
    }

    func testShortSpikeDoesNotFire() {
        var p = makePolicy()
        // 越线两次就回落，计数清零；再越线要重新攒够
        XCTAssertEqual(feed(&p, swapGB: [12, 12, 9, 12, 12, 12]), [nil, nil, nil, nil, nil, .swap])
    }

    func testStaysQuietUntilRemindInterval() {
        var p = makePolicy()
        _ = feed(&p, swapGB: [12, 12, 12])                       // t=20s 首次告警
        // 持续越线 29 分钟内不再响
        XCTAssertNil(p.evaluate(swapUsed: 12 * gb, pressure: .normal, now: t0.addingTimeInterval(20 + 1799)))
        // 满 30 分钟再提醒一次
        XCTAssertEqual(p.evaluate(swapUsed: 12 * gb, pressure: .normal, now: t0.addingTimeInterval(20 + 1800)), .swap)
        XCTAssertNil(p.evaluate(swapUsed: 12 * gb, pressure: .normal, now: t0.addingTimeInterval(20 + 1810)))
    }

    func testHoveringAroundThresholdDoesNotRealert() {
        var p = makePolicy()
        _ = feed(&p, swapGB: [12, 12, 12])
        // 回落到 9GB：低于阈值但没低过 80%（8GB），不算解除
        XCTAssertEqual(feed(&p, swapGB: [9, 9, 12, 12, 12], from: 30), [nil, nil, nil, nil, nil])
        XCTAssertTrue(p.isAlerting)
    }

    func testClearsBelowRatioThenAlertsAgain() {
        var p = makePolicy()
        _ = feed(&p, swapGB: [12, 12, 12])
        XCTAssertEqual(feed(&p, swapGB: [7], from: 30), [nil])
        XCTAssertFalse(p.isAlerting)
        // 解除后再越线，不用等提醒间隔
        XCTAssertEqual(feed(&p, swapGB: [12, 12, 12], from: 40), [nil, nil, .swap])
    }

    func testCriticalPressureFiresWithoutSwap() {
        var p = makePolicy()
        XCTAssertEqual(feed(&p, swapGB: [1, 1, 1], pressure: .critical), [nil, nil, .pressure])
        // warning 不触发，且压力恢复、swap 很低时即解除
        XCTAssertEqual(feed(&p, swapGB: [1, 1, 1], pressure: .warning, from: 30), [nil, nil, nil])
        XCTAssertFalse(p.isAlerting)
    }

    func testThresholdChangeTakesEffectImmediately() {
        var p = makePolicy()
        _ = feed(&p, swapGB: [5, 5])
        p.swapThresholdBytes = 4 * gb
        XCTAssertEqual(feed(&p, swapGB: [5, 5, 5], from: 20), [nil, nil, .swap])
    }

    func testGroupByNameMergesInstancesAndSorts() {
        let groups = ProcessLister.groupByName([
            ("node", 3 * gb), ("Claude", 4 * gb), ("node", 3 * gb), ("node", 2 * gb), ("bun", 1 * gb),
        ], limit: 2)
        XCTAssertEqual(groups, [
            MemGroup(name: "node", count: 3, bytes: 8 * gb),
            MemGroup(name: "Claude", count: 1, bytes: 4 * gb),
        ])
        XCTAssertEqual(ProcessLister.groupByName([], limit: 3), [])
    }
}
