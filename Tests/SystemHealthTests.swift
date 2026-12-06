import XCTest
@testable import Joe_s_Mac_Monitor

final class SystemHealthTests: XCTestCase {
    private func snapshot(cpu: Double = 20, memory: Double = 0.5, pressure: MemoryPressure? = .normal, storageUsed: Double = 0.5, battery: BatteryReading? = nil, thermal: ThermalPressure = .nominal) -> SystemSnapshot {
        var snapshot = SystemSnapshot()
        snapshot.hasLoaded = true
        snapshot.cpuUsage = cpu
        snapshot.totalMemory = 100
        snapshot.usedMemory = UInt64(memory * 100)
        snapshot.memoryDetails.pressure = pressure
        snapshot.storage = StorageCapacity(volumeName: "Macintosh HD", totalBytes: 1_000, availableBytes: Int64(1_000 * (1 - storageUsed)))
        snapshot.battery = battery
        snapshot.thermalPressure = thermal
        return snapshot
    }

    private func battery(level: Double = 80, source: PowerSource = .battery, health: Double? = 95) -> BatteryReading {
        BatteryReading(level: level, source: source, isCharging: false, isCharged: false, health: health)
    }

    func testHealthyMacHasNoFindings() {
        let health = SystemHealth.assess(snapshot(battery: battery()))
        XCTAssertTrue(health.findings.isEmpty)
        XCTAssertEqual(health.worst, .okay)
        XCTAssertEqual(health.headline, "Everything is within normal range")
    }

    func testSingleFindingIsNamedInHeadline() {
        let health = SystemHealth.assess(snapshot(storageUsed: 0.84))
        XCTAssertEqual(health.findings.map(\.metric), [.storage])
        XCTAssertEqual(health.tone(for: .storage), .watch)
        XCTAssertEqual(health.headline, "Macintosh HD is 84% full")
        XCTAssertEqual(health.findings.first?.metric.section, .storage)
    }

    func testFindingsAreOrderedWorstFirst() {
        let health = SystemHealth.assess(snapshot(cpu: 96, storageUsed: 0.84, battery: battery(health: 78)))
        XCTAssertEqual(health.findings.map(\.metric), [.cpu, .batteryHealth, .storage])
        XCTAssertEqual(health.worst, .urgent)
        XCTAssertEqual(health.headline, "3 items need attention")
    }

    func testBatteryHealthCounts() {
        let health = SystemHealth.assess(snapshot(battery: battery(health: 78)))
        XCTAssertEqual(health.tone(for: .batteryHealth), .elevated)
    }

    func testLowChargeOnlyCountsWhileDischarging() {
        XCTAssertEqual(SystemHealth.assess(snapshot(battery: battery(level: 15))).tone(for: .batteryLevel), .elevated)
        XCTAssertEqual(SystemHealth.assess(snapshot(battery: battery(level: 15, source: .adapter))).tone(for: .batteryLevel), .okay)
    }

    func testThermalPressureMapsToSharedTones() {
        XCTAssertEqual(ThermalPressure(.nominal).tone, .okay)
        XCTAssertEqual(ThermalPressure(.fair).tone, .watch)
        XCTAssertEqual(ThermalPressure(.serious).tone, .elevated)
        XCTAssertEqual(ThermalPressure(.critical).tone, .urgent)
        XCTAssertTrue(ThermalPressure.serious.isConstrained)
        XCTAssertEqual(SystemHealth.assess(snapshot(thermal: .critical)).tone(for: .thermal), .urgent)
    }

    func testMemoryInUseNoLongerDrivesHealth() {
        let health = SystemHealth.assess(snapshot(memory: 0.97, pressure: .normal))
        XCTAssertEqual(health.tone(for: .memory), .okay)
        XCTAssertTrue(health.findings.isEmpty)
    }

    func testMemoryPressureMapsToSharedTones() {
        let warning = SystemHealth.assess(snapshot(memory: 0.4, pressure: .warning))
        XCTAssertEqual(warning.tone(for: .memory), .elevated)
        XCTAssertEqual(warning.headline, "Memory pressure is high")
        XCTAssertEqual(warning.findings.first?.metric.section, .cpu)

        let critical = SystemHealth.assess(snapshot(pressure: .critical))
        XCTAssertEqual(critical.tone(for: .memory), .urgent)
        XCTAssertEqual(critical.headline, "Memory pressure is critical")
    }

    func testUnmeasuredMemoryPressureProducesNoFinding() {
        XCTAssertEqual(SystemHealth.assess(snapshot(memory: 0.99, pressure: nil)).tone(for: .memory), .okay)
    }

    func testMissingReadingsProduceNoFindings() {
        var snapshot = SystemSnapshot()
        snapshot.hasLoaded = true
        XCTAssertTrue(SystemHealth.assess(snapshot).findings.isEmpty)
    }

    func testBriefingContextLabelsMemoryAsInUse() {
        let snapshot = snapshot(memory: 0.73)
        let context = briefingContext(snapshot, health: SystemHealth.assess(snapshot))
        XCTAssertTrue(context.contains("Memory in use:"))
        XCTAssertFalse(context.localizedCaseInsensitiveContains("memory available"))
        XCTAssertTrue(context.contains("Needs attention: nothing."))
    }

    func testLocalBriefingNamesWorstFinding() {
        let snapshot = snapshot(cpu: 90)
        XCTAssertTrue(localBriefing(snapshot, health: SystemHealth.assess(snapshot)).hasPrefix("CPU load is 90%"))
    }
}
