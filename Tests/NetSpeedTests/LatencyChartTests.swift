import XCTest
@testable import NetSpeed

final class LatencyChartTests: XCTestCase {
    func testLatestPointIsRightAligned() {
        XCTAssertEqual(LatencyChart.points([10, 20, 30], name: "a").map(\.x), [-2, -1, 0])
    }

    /// 超时不能被连成一条线，否则断网看起来像正常。
    func testTimeoutBreaksTheLine() {
        let points = LatencyChart.points([10, nil, 30, 40], name: "a")
        XCTAssertEqual(points.map(\.x), [-3, -1, 0])
        XCTAssertNotEqual(points[0].series, points[1].series)
        XCTAssertEqual(points[1].series, points[2].series)
    }

    func testAllTimeoutsDrawNothing() {
        XCTAssertTrue(LatencyChart.points([nil, nil], name: "a").isEmpty)
    }
}
