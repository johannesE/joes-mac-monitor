import XCTest
@testable import Joe_s_Mac_Monitor

final class LaunchWindowTests: XCTestCase {
    func testLaunchWithoutWindowShowsIt() {
        XCTAssertTrue(MonitorScene.shouldShowMainWindowAtLaunch(hasMainWindow: false, isHidden: false))
    }

    func testLaunchWithRestoredWindowLeavesIt() {
        XCTAssertFalse(MonitorScene.shouldShowMainWindowAtLaunch(hasMainWindow: true, isHidden: false))
    }

    func testHiddenLaunchStaysHidden() {
        XCTAssertFalse(MonitorScene.shouldShowMainWindowAtLaunch(hasMainWindow: false, isHidden: true))
    }
}
