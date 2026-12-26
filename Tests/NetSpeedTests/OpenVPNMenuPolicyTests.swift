import XCTest
@testable import NetSpeed

final class OpenVPNMenuPolicyTests: XCTestCase {
    func testConfiguredOpenVPNShowsConnectActionWhenOpenVPNIsNotRunning() {
        let action = OpenVPNMenuPolicy.action(
            isOpenVPNConfigured: true,
            isOpenVPNRunning: false
        )

        XCTAssertEqual(action, .connect)
    }

    func testConfiguredOpenVPNShowsDisconnectActionWhenOpenVPNIsRunning() {
        let action = OpenVPNMenuPolicy.action(
            isOpenVPNConfigured: true,
            isOpenVPNRunning: true
        )

        XCTAssertEqual(action, .disconnect)
    }

    func testUnconfiguredOpenVPNShowsNoAction() {
        let action = OpenVPNMenuPolicy.action(
            isOpenVPNConfigured: false,
            isOpenVPNRunning: false
        )

        XCTAssertEqual(action, .none)
    }
}
