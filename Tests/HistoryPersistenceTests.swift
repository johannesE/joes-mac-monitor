import XCTest
@testable import Joe_s_Mac_Monitor

final class HistoryPersistenceTests: XCTestCase {
    private let origin = Date(timeIntervalSinceReferenceDate: 1_000_000)

    private func sample(_ offset: TimeInterval, _ value: Double = 1) -> TimeSample {
        TimeSample(date: origin.addingTimeInterval(offset), value: value)
    }

    private func temporaryFile() throws -> HistoryArchiveFile {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return HistoryArchiveFile(url: folder.appendingPathComponent("nested", isDirectory: true).appendingPathComponent(HistoryArchive.fileName))
    }

    // MARK: Archive

    func testArchiveDownsamplesToThirtySecondBuckets() {
        var cpu = MetricHistory<TimeSample>()
        for index in 0..<30 { cpu.append(sample(Double(index) * 2, Double(index))) } // one minute at 2 s
        let archive = HistoryArchive(cpu: cpu, network: MetricHistory(), cpuTemperature: MetricHistory())
        XCTAssertLessThanOrEqual(archive.cpu.count, 3)
        XCTAssertGreaterThanOrEqual(archive.cpu.count, 2)
        XCTAssertEqual(archive.cpu.map(\.date), archive.cpu.map(\.date).sorted())
    }

    func testDecodeDropsSamplesOlderThanADayAndFromTheFuture() throws {
        let now = origin.addingTimeInterval(100_000)
        let archive = HistoryArchive(
            cpu: [sample(0), sample(100_000 - 3_600), sample(100_500)],
            network: [NetworkSample(date: origin.addingTimeInterval(99_000), received: 1, sent: 0)],
            cpuTemperature: []
        )
        let decoded = try XCTUnwrap(HistoryArchive.decode(try archive.encoded(), now: now))
        XCTAssertEqual(decoded.cpu.map(\.date), [now.addingTimeInterval(-3_600)])
        XCTAssertEqual(decoded.network.count, 1)
        XCTAssertTrue(decoded.cpuTemperature.isEmpty)
    }

    func testCorruptOrForeignDataIsIgnored() {
        XCTAssertNil(HistoryArchive.decode(Data("not json".utf8), now: origin))
        XCTAssertNil(HistoryArchive.decode(Data("{\"version\":99,\"cpu\":[],\"network\":[],\"cpuTemperature\":[]}".utf8), now: origin))
    }

    // MARK: File

    func testFileRoundTripCreatesDirectory() throws {
        let file = try temporaryFile()
        let archive = HistoryArchive(cpu: [sample(0, 42)], network: [], cpuTemperature: [sample(0, 55)])
        try file.save(archive)
        XCTAssertEqual(file.load(now: origin.addingTimeInterval(60)), archive)
    }

    func testMissingFileLoadsNothing() throws {
        XCTAssertNil(try temporaryFile().load(now: origin))
    }

    func testCorruptFileIsIgnoredAndReplacedOnNextSave() throws {
        let file = try temporaryFile()
        try FileManager.default.createDirectory(at: file.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([0xFF, 0x00, 0x13]).write(to: file.url)
        XCTAssertNil(file.load(now: origin))

        let archive = HistoryArchive(cpu: [sample(0, 7)], network: [], cpuTemperature: [])
        try file.save(archive)
        XCTAssertEqual(file.load(now: origin), archive)
    }

    // MARK: Restore

    func testRestorePrependsOnlyOlderSamplesWithinRetention() {
        var history = MetricHistory<TimeSample>()
        history.append(sample(90_000, 9))
        history.restore([sample(89_000, 8), sample(0, 0), sample(90_000, 99), sample(88_000, 7)], now: origin.addingTimeInterval(90_000))
        XCTAssertEqual(history.samples.map(\.value), [7, 8, 9])
        XCTAssertEqual(history.oldestDate, origin.addingTimeInterval(88_000))
    }

    // MARK: Range availability

    func testRangesUnlockFromRecordedHistory() {
        let now = origin.addingTimeInterval(86_400)
        XCTAssertTrue(TimeRange.live.isAvailable(oldestSample: nil, now: now))
        XCTAssertFalse(TimeRange.hour.isAvailable(oldestSample: nil, now: now))
        XCTAssertFalse(TimeRange.hour.isAvailable(oldestSample: now.addingTimeInterval(-600), now: now))
        XCTAssertTrue(TimeRange.hour.isAvailable(oldestSample: now.addingTimeInterval(-3_600), now: now))
        XCTAssertFalse(TimeRange.day.isAvailable(oldestSample: now.addingTimeInterval(-3_600), now: now))
        // Retention trims anything older than exactly 24 h, so a full day must still unlock.
        XCTAssertTrue(TimeRange.day.isAvailable(oldestSample: now.addingTimeInterval(-86_398), now: now))
    }
}
