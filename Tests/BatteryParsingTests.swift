import IOKit.ps
import XCTest
@testable import Joe_s_Mac_Monitor

final class BatteryParsingTests: XCTestCase {
    private func description(state: String, charging: Bool, charged: Bool = false, toEmpty: Int = -1, toFull: Int = -1, level: Int = 94) -> [String: Any] {
        [
            kIOPSCurrentCapacityKey: level,
            kIOPSMaxCapacityKey: 100,
            kIOPSPowerSourceStateKey: state,
            kIOPSIsChargingKey: charging,
            kIOPSIsChargedKey: charged,
            kIOPSTimeToEmptyKey: toEmpty,
            kIOPSTimeToFullChargeKey: toFull,
        ]
    }

    func testOnBatteryReportsTimeToEmpty() {
        let reading = parseBattery(description: description(state: kIOPSBatteryPowerValue, charging: false, toEmpty: 79), smartBattery: nil)
        XCTAssertEqual(reading.source, .battery)
        XCTAssertEqual(reading.minutesToEmpty, 79)
        XCTAssertEqual(reading.timeTitle, "Time to empty")
        XCTAssertEqual(reading.timeValue, "1 hr 19 min")
        XCTAssertEqual(reading.stateDescription, "On battery")
    }

    func testNegativeMinutesMeanEstimating() {
        let reading = parseBattery(description: description(state: kIOPSBatteryPowerValue, charging: false, toEmpty: -1), smartBattery: nil)
        XCTAssertNil(reading.minutesToEmpty)
        XCTAssertEqual(reading.timeValue, "Estimating…")
    }

    func testChargingReportsTimeToFullAndMeasuredRate() {
        let smart = SmartBatteryDetails(designCapacity: 5_000, maximumCapacity: 3_900, cycleCount: 346, temperature: 30.9, amperage: 2_000, voltage: 12_500)
        let reading = parseBattery(description: description(state: kIOPSACPowerValue, charging: true, toFull: 45), smartBattery: smart)
        XCTAssertEqual(reading.timeTitle, "Time to full")
        XCTAssertEqual(reading.timeValue, "45 min")
        XCTAssertEqual(reading.chargeRateWatts ?? 0, 25, accuracy: 0.001)
        XCTAssertEqual(reading.health ?? 0, 78, accuracy: 0.001)
        XCTAssertEqual(reading.cycles, 346)
        XCTAssertEqual(reading.symbolName, "battery.100percent.bolt")
    }

    func testPluggedInButNotChargingDoesNotClaimToEstimate() {
        let reading = parseBattery(description: description(state: kIOPSACPowerValue, charging: false, toEmpty: 0), smartBattery: nil)
        XCTAssertEqual(reading.source, .adapter)
        XCTAssertEqual(reading.timeValue, "Not charging")
        XCTAssertEqual(reading.stateDescription, "Plugged in, not charging")
        XCTAssertNil(reading.chargeRateWatts)
    }

    func testSymbolFollowsLevelWhenNotCharging() {
        let reading = parseBattery(description: description(state: kIOPSBatteryPowerValue, charging: false, level: 45), smartBattery: nil)
        XCTAssertEqual(reading.symbolName, "battery.50percent")
        XCTAssertFalse(reading.symbolName.contains("bolt"))
    }

    func testDischargingReportsMeasuredPowerDraw() {
        // Values probed on an M2 Max on battery: InstantAmperage -673 mA, Voltage 11802 mV.
        let smart = SmartBatteryDetails(designCapacity: 5_000, maximumCapacity: 4_800, cycleCount: 120, temperature: 30, amperage: -673, voltage: 11_802)
        let reading = parseBattery(description: description(state: kIOPSBatteryPowerValue, charging: false), smartBattery: smart)
        XCTAssertEqual(reading.dischargeRateWatts ?? 0, 7.943, accuracy: 0.001)
        XCTAssertNil(reading.chargeRateWatts)
        XCTAssertEqual(reading.stateWithPowerDraw, "On battery · 7.9 W")
    }

    func testMissingDrawIsUnavailableNotZero() {
        let smart = SmartBatteryDetails(designCapacity: 5_000, maximumCapacity: 4_800, amperage: 0, voltage: 11_802)
        let reading = parseBattery(description: description(state: kIOPSBatteryPowerValue, charging: false), smartBattery: smart)
        XCTAssertNil(reading.dischargeRateWatts)
        XCTAssertEqual(formatWatts(reading.dischargeRateWatts), "Unavailable")
        XCTAssertEqual(reading.stateWithPowerDraw, "On battery")
    }

    func testChargingDoesNotReportDraw() {
        let smart = SmartBatteryDetails(designCapacity: 5_000, maximumCapacity: 4_800, amperage: 2_000, voltage: 12_500)
        let reading = parseBattery(description: description(state: kIOPSACPowerValue, charging: true), smartBattery: smart)
        XCTAssertNil(reading.dischargeRateWatts)
        XCTAssertEqual(reading.stateWithPowerDraw, "Charging")
    }

    func testMeasuredWattsRequiresBothReadings() {
        XCTAssertNil(measuredWatts(amperage: nil, voltage: 12_000))
        XCTAssertNil(measuredWatts(amperage: -500, voltage: nil))
        XCTAssertNil(measuredWatts(amperage: 0, voltage: 12_000))
        XCTAssertEqual(measuredWatts(amperage: -1_000, voltage: 12_000) ?? 0, 12, accuracy: 0.001)
    }

    func testSmartBatteryPrefersInstantAmperage() {
        let properties: [String: Any] = ["InstantAmperage": -673, "Amperage": -900, "Voltage": 11_802, "DesignCapacity": 5_000, "MaxCapacity": 4_500]
        let details = parseSmartBattery(properties)
        XCTAssertEqual(details.amperage, -673)
        XCTAssertEqual(details.voltage, 11_802)
        XCTAssertEqual(details.maximumCapacity, 4_500)
    }

    func testSmartBatteryFallsBackToAveragedAmperage() {
        let details = parseSmartBattery(["Amperage": -900, "Temperature": 3_090])
        XCTAssertEqual(details.amperage, -900)
        XCTAssertEqual(details.temperature ?? 0, 30.9, accuracy: 0.001)
        XCTAssertNil(details.voltage)
        XCTAssertNil(details.cycleCount)
    }
}
