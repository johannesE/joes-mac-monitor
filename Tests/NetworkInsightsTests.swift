import XCTest
@testable import Joe_s_Mac_Monitor

final class NetworkInsightsTests: XCTestCase {
    func testInterfaceLabelsAndStatusAreHumanReadable() {
        let wired = NetworkInterfaceDetails(name: "en0", ipv4Address: "192.168.1.10", isUp: true, supportsMulticast: true)
        XCTAssertEqual(wired.displayName, "Wi‑Fi or Ethernet (en0)")
        XCTAssertEqual(wired.statusDescription, "Connected")

        let cellular = NetworkInterfaceDetails(name: "pdp_ip0", ipv4Address: nil, isUp: false, supportsMulticast: false)
        XCTAssertEqual(cellular.displayName, "Cellular (pdp_ip0)")
        XCTAssertEqual(cellular.statusDescription, "Not connected")
    }
}
