import Darwin
import XCTest
@testable import Joe_s_Mac_Monitor

final class ProcessMetricsTests: XCTestCase {
    /// Regression: rusage times are Mach ticks (125/3 ns on Apple silicon), not nanoseconds.
    func testMachTicksConvertWithTimebase() {
        let appleSilicon = mach_timebase_info_data_t(numer: 125, denom: 3)
        XCTAssertEqual(machTicksToSeconds(24_000_000, timebase: appleSilicon), 1.0, accuracy: 0.0001)
        let intel = mach_timebase_info_data_t(numer: 1, denom: 1)
        XCTAssertEqual(machTicksToSeconds(1_000_000_000, timebase: intel), 1.0, accuracy: 0.0001)
    }

    func testIntervalCPUPercentUsesCPUTimeDelta() {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        let previous = ProcessSample(cpuSeconds: 10, energyNanojoules: nil, date: start)
        XCTAssertEqual(intervalCPUPercent(previous: previous, cpuSeconds: 15, date: start.addingTimeInterval(5)) ?? 0, 100, accuracy: 0.0001)
        XCTAssertEqual(intervalCPUPercent(previous: previous, cpuSeconds: 11, date: start.addingTimeInterval(5)) ?? 0, 20, accuracy: 0.0001)
        XCTAssertNil(intervalCPUPercent(previous: nil, cpuSeconds: 11, date: start))
        XCTAssertNil(intervalCPUPercent(previous: previous, cpuSeconds: 9, date: start.addingTimeInterval(5)), "PID reuse must not yield a negative rate")
    }

    func testEnergyScoreIsTenPointsPerWatt() {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        let previous = ProcessSample(cpuSeconds: 0, energyNanojoules: 0, date: start)
        let twoWattsForFiveSeconds: UInt64 = 10_000_000_000
        XCTAssertEqual(energyImpactScore(previous: previous, energyNanojoules: twoWattsForFiveSeconds, date: start.addingTimeInterval(5)) ?? 0, 20, accuracy: 0.0001)
        XCTAssertNil(energyImpactScore(previous: nil, energyNanojoules: 1, date: start))
    }

    func testDiskRatesUseCounterDeltaOverInterval() {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        let previous = ProcessSample(cpuSeconds: 0, energyNanojoules: nil, date: start, diskIO: DiskIOCounters(bytesRead: 1_000, bytesWritten: 2_000))
        let rates = intervalDiskRates(previous: previous, counters: DiskIOCounters(bytesRead: 6_000, bytesWritten: 2_000), date: start.addingTimeInterval(5))
        XCTAssertEqual(rates, DiskIORates(readPerSecond: 1_000, writePerSecond: 0), "A measured zero stays zero")
    }

    func testDiskRatesAreUnavailableWithoutComparableSample() {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        let later = start.addingTimeInterval(5)
        let counters = DiskIOCounters(bytesRead: 10, bytesWritten: 10)
        XCTAssertNil(intervalDiskRates(previous: nil, counters: counters, date: start), "The first sample has no rate")
        let unreadable = ProcessSample(cpuSeconds: 0, energyNanojoules: nil, date: start)
        XCTAssertNil(intervalDiskRates(previous: unreadable, counters: counters, date: later))
        let previous = ProcessSample(cpuSeconds: 0, energyNanojoules: nil, date: start, diskIO: DiskIOCounters(bytesRead: 100, bytesWritten: 5))
        XCTAssertNil(intervalDiskRates(previous: previous, counters: counters, date: later), "PID reuse must not yield a negative rate")
        XCTAssertNil(intervalDiskRates(previous: previous, counters: DiskIOCounters(bytesRead: 200, bytesWritten: 4), date: later))
        XCTAssertNil(intervalDiskRates(previous: previous, counters: DiskIOCounters(bytesRead: 200, bytesWritten: 50), date: start), "No elapsed time")
    }

    func testPSLineExecutablePathRequiresAbsolutePath() {
        XCTAssertEqual(PSLine("1 0.0 10 0:00.01 /usr/libexec/logd")?.executablePath, "/usr/libexec/logd")
        XCTAssertNil(PSLine("590 0.0 10 0:00.01 autofsd")?.executablePath)
    }

    func testPSLineParsingKeepsPathsWithSpaces() {
        let line = PSLine("  1234  12.5  20480   1:02.50 /Applications/Joe's Mac Monitor.app/Contents/MacOS/Joe's Mac Monitor")
        XCTAssertEqual(line?.pid, 1234)
        XCTAssertEqual(line?.decayedCPU, 12.5)
        XCTAssertEqual(line?.residentKB, 20_480)
        XCTAssertEqual(line?.cpuSeconds ?? 0, 62.5, accuracy: 0.0001)
        XCTAssertEqual(line?.name, "Joe's Mac Monitor")
        XCTAssertNil(PSLine("garbage"))
    }

    func testOwnProcessCPUTimeIsPlausible() throws {
        // Burn a little CPU, then make sure rusage-derived time is in seconds, not ~41× too small.
        let start = Date()
        var value = 0.0
        while Date().timeIntervalSince(start) < 0.3 { value += sin(value) }
        let usage = try XCTUnwrap(processUsage(pid: Int(getpid())))
        XCTAssertGreaterThan(usage.cpuSeconds, 0.2)
        XCTAssertNotEqual(value, -1)
    }
}
