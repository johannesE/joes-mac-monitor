import Darwin
import XCTest
@testable import Joe_s_Mac_Monitor

final class MemoryAndGPUParsingTests: XCTestCase {
    // MARK: Memory pressure

    func testPressureLevelsMatchDispatchValues() {
        XCTAssertEqual(MemoryPressure(sysctlLevel: 1), .normal)
        XCTAssertEqual(MemoryPressure(sysctlLevel: 2), .warning)
        XCTAssertEqual(MemoryPressure(sysctlLevel: 4), .critical)
        XCTAssertNil(MemoryPressure(sysctlLevel: 0))
        XCTAssertNil(MemoryPressure(sysctlLevel: 3))
    }

    func testPressureUsesSharedTones() {
        XCTAssertEqual(MemoryPressure.normal.tone, .okay)
        XCTAssertEqual(MemoryPressure.warning.tone, .elevated)
        XCTAssertEqual(MemoryPressure.critical.tone, .urgent)
        XCTAssertEqual(MemoryPressure.warning.summary, "Memory pressure is high")
    }

    // MARK: Memory breakdown and swap

    func testBreakdownConvertsPagesToBytes() {
        var stats = vm_statistics64()
        stats.internal_page_count = 1_000
        stats.purgeable_count = 100
        stats.wire_count = 200
        stats.compressor_page_count = 300
        stats.external_page_count = 400
        let breakdown = memoryBreakdown(from: stats, pageSize: 16_384)
        XCTAssertEqual(breakdown.appMemory, 900 * 16_384)
        XCTAssertEqual(breakdown.wired, 200 * 16_384)
        XCTAssertEqual(breakdown.compressed, 300 * 16_384)
        XCTAssertEqual(breakdown.cachedFiles, 400 * 16_384)
    }

    func testAppMemoryNeverUnderflows() {
        var stats = vm_statistics64()
        stats.internal_page_count = 10
        stats.purgeable_count = 20
        XCTAssertEqual(memoryBreakdown(from: stats, pageSize: 4_096).appMemory, 0)
    }

    func testSwapUsageReadsUsedAndTotal() {
        var usage = xsw_usage()
        usage.xsu_total = 10_737_418_240
        usage.xsu_used = 9_281_798_144
        let swap = swapUsage(from: usage)
        XCTAssertEqual(swap.totalBytes, 10_737_418_240)
        XCTAssertEqual(swap.usedBytes, 9_281_798_144)
    }

    // MARK: GPU

    func testGPUReadsDeviceAndRenderer() {
        let reading = parseGPUUtilization(["Device Utilization %": 7, "Renderer Utilization %": 5, "Tiler Utilization %": 7])
        XCTAssertEqual(reading, GPUUtilization(device: 7, renderer: 5))
    }

    func testGPURendererIsOptional() {
        XCTAssertEqual(parseGPUUtilization(["Device Utilization %": 42]), GPUUtilization(device: 42, renderer: nil))
    }

    func testGPUWithoutDeviceUtilizationIsNil() {
        XCTAssertNil(parseGPUUtilization([:]))
        XCTAssertNil(parseGPUUtilization(["Renderer Utilization %": 5]))
    }

    func testGPUValuesAreClamped() {
        XCTAssertEqual(parseGPUUtilization(["Device Utilization %": 140])?.device, 100)
    }

    func testBusiestGPUWins() {
        let readings = [GPUUtilization(device: 12, renderer: nil), GPUUtilization(device: 64, renderer: 60)]
        XCTAssertEqual(busiestGPU(readings)?.device, 64)
        XCTAssertNil(busiestGPU([]))
    }
}
