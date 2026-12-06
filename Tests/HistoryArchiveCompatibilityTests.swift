import XCTest
@testable import Joe_s_Mac_Monitor

final class HistoryArchiveCompatibilityTests: XCTestCase {
    private let now = Date(timeIntervalSinceReferenceDate: 1_000_000)

    /// Files written before memory/GPU history existed must still load.
    func testArchiveWithoutMemoryOrGPUStillDecodes() throws {
        let legacy = HistoryArchive(cpu: [TimeSample(date: now.addingTimeInterval(-60), value: 12)], network: [], cpuTemperature: [])
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: legacy.encoded()) as? [String: Any])
        json.removeValue(forKey: "memory")
        json.removeValue(forKey: "gpu")
        let data = try JSONSerialization.data(withJSONObject: json)

        let decoded = try XCTUnwrap(HistoryArchive.decode(data, now: now))
        XCTAssertEqual(decoded.cpu.map(\.value), [12])
        XCTAssertNil(decoded.memory)
        XCTAssertNil(decoded.gpu)
    }

    func testMemoryAndGPUHistoryRoundTripAndDropStaleSamples() throws {
        let archive = HistoryArchive(
            cpu: [],
            network: [],
            cpuTemperature: [],
            memory: [TimeSample(date: now.addingTimeInterval(-90_000), value: 40), TimeSample(date: now.addingTimeInterval(-30), value: 72)],
            gpu: [TimeSample(date: now.addingTimeInterval(-30), value: 7)]
        )
        let decoded = try XCTUnwrap(HistoryArchive.decode(archive.encoded(), now: now))
        XCTAssertEqual(decoded.memory?.map(\.value), [72])
        XCTAssertEqual(decoded.gpu?.map(\.value), [7])
    }
}
