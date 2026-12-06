import Darwin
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

    /// Regression: the link-layer record comes first and has no IPv4 address.
    func testDetailsUseIPv4FromAnyRecordForTheInterface() {
        let up = Int32(IFF_UP | IFF_MULTICAST)
        let records = [
            InterfaceAddressRecord(name: "lo0", flags: Int32(IFF_UP | IFF_LOOPBACK), ipv4Address: "127.0.0.1"),
            InterfaceAddressRecord(name: "en0", flags: up, ipv4Address: nil),
            InterfaceAddressRecord(name: "en0", flags: up, ipv4Address: nil),
            InterfaceAddressRecord(name: "en0", flags: up, ipv4Address: "192.168.1.23"),
        ]
        let details = NetworkInterfaceDetails.make(name: "en0", records: records)
        XCTAssertEqual(details.ipv4Address, "192.168.1.23")
        XCTAssertTrue(details.isUp)
        XCTAssertTrue(details.supportsMulticast)
    }

    func testCounterSelectionPrefersPrimaryAndSkipsLoopbackAndDown() {
        let up = Int32(IFF_UP)
        let records = [
            InterfaceCounterRecord(name: "lo0", flags: Int32(IFF_UP | IFF_LOOPBACK), counter: NetworkCounter(received: 1, sent: 1)),
            InterfaceCounterRecord(name: "en0", flags: up, counter: NetworkCounter(received: 10, sent: 20)),
            InterfaceCounterRecord(name: "en1", flags: up, counter: NetworkCounter(received: 30, sent: 40)),
            InterfaceCounterRecord(name: "en2", flags: 0, counter: NetworkCounter(received: 50, sent: 60)),
            InterfaceCounterRecord(name: "utun3", flags: up, counter: NetworkCounter(received: 70, sent: 80)),
        ]
        XCTAssertEqual(Set(selectCounters(records, primary: "en0").keys), ["en0"])
        XCTAssertEqual(Set(selectCounters(records, primary: "utun3").keys), ["utun3"])
        XCTAssertEqual(Set(selectCounters(records, primary: nil).keys), ["en0", "en1"])
    }

    /// 64-bit counters: totals beyond 4 GiB must still produce a rate.
    func testRatesWorkPastThirtyTwoBitBoundary() {
        let old = ["en0": NetworkCounter(received: 4_294_000_000, sent: 0)]
        let current = ["en0": NetworkCounter(received: 4_296_000_000, sent: 0)]
        XCTAssertEqual(networkRates(current: current, previous: old, elapsed: 2).received, 1_000_000)
    }
}
