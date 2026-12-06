import XCTest
@testable import Joe_s_Mac_Monitor

final class JoesMacMonitorTests: XCTestCase {
    func testHealthToneUsesGreenYellowOrangeRedInOrder() {
        XCTAssertEqual(HealthTone.highIsWorse(30, watch: 70, elevated: 85, urgent: 95), .okay)
        XCTAssertEqual(HealthTone.highIsWorse(70, watch: 70, elevated: 85, urgent: 95), .watch)
        XCTAssertEqual(HealthTone.highIsWorse(85, watch: 70, elevated: 85, urgent: 95), .elevated)
        XCTAssertEqual(HealthTone.highIsWorse(95, watch: 70, elevated: 85, urgent: 95), .urgent)
    }

    func testLowIsWorseThresholdsHandleBatteryLevel() {
        XCTAssertEqual(HealthTone.lowIsWorse(90, watch: 35, elevated: 20, urgent: 10), .okay)
        XCTAssertEqual(HealthTone.lowIsWorse(35, watch: 35, elevated: 20, urgent: 10), .watch)
        XCTAssertEqual(HealthTone.lowIsWorse(20, watch: 35, elevated: 20, urgent: 10), .elevated)
        XCTAssertEqual(HealthTone.lowIsWorse(10, watch: 35, elevated: 20, urgent: 10), .urgent)
    }

    func testCPUUsageUsesIdleTickAtIndexTwo() {
        let previous = CPUTicks(user: 100, system: 100, idle: 100, nice: 0)
        let current = CPUTicks(user: 120, system: 110, idle: 170, nice: 0)
        XCTAssertEqual(cpuUsage(current: current, previous: previous), 30, accuracy: 0.0001)
    }

    func testCPUSamplerHasNoReadingUntilSecondSample() {
        var sampler = CPUSampler()
        XCTAssertNil(sampler.sample(), "The first read must be unavailable, not 0%")
        XCTAssertNotNil(sampler.sample())
    }

    func testNetworkRatesReturnsInboundAndOutboundSeparately() {
        let old = ["en0": NetworkCounter(received: 1_000, sent: 2_000)]
        let current = ["en0": NetworkCounter(received: 3_000, sent: 2_500)]
        let rates = networkRates(current: current, previous: old, elapsed: 2)
        XCTAssertEqual(rates.received, 1_000)
        XCTAssertEqual(rates.sent, 250)
    }

    func testNetworkRatesIgnoresCounterResetsAndNewInterfaces() {
        let old = ["en0": NetworkCounter(received: 9_000, sent: 9_000)]
        let current = [
            "en0": NetworkCounter(received: 100, sent: 100),
            "bridge0": NetworkCounter(received: 5_000, sent: 5_000)
        ]
        let rates = networkRates(current: current, previous: old, elapsed: 1)
        XCTAssertEqual(rates.received, 0)
        XCTAssertEqual(rates.sent, 0)
    }

    func testCPUTimeFormatting() {
        XCTAssertEqual(formatCPUTime(65), "1:05")
        XCTAssertEqual(formatCPUTime(3_661), "1:01:01")
        XCTAssertEqual(parseCPUTime("1:01:01"), 3_661)
    }

    func testMissingValuesFormatAsDashNotZero() {
        XCTAssertEqual(formatPercent(nil), "—")
        XCTAssertEqual(formatRate(nil), "—")
        XCTAssertEqual(formatTemperature(nil), "Unavailable")
        XCTAssertEqual(formatDuration(minutes: 79), "1 hr 19 min")
    }

    func testCBufferDecoding() {
        XCTAssertEqual(string(fromCBuffer: [101, 110, 48, 0, 120]), "en0")
    }
}
