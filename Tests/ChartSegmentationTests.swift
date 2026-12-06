import XCTest
@testable import Joe_s_Mac_Monitor

final class ChartSegmentationTests: XCTestCase {
    private let origin = Date(timeIntervalSinceReferenceDate: 1_000_000)

    private func samples(at offsets: [TimeInterval]) -> [TimeSample] {
        offsets.map { TimeSample(date: origin.addingTimeInterval($0), value: $0) }
    }

    func testContinuousSamplesFormOneSegment() {
        let points = segmentedSamples(samples(at: [0, 2, 4, 6]), maximumGap: 6)
        XCTAssertEqual(points.map(\.segment), [0, 0, 0, 0])
        XCTAssertFalse(points.contains(where: \.isIsolated))
    }

    func testGapLongerThanThresholdStartsANewSegment() {
        let points = segmentedSamples(samples(at: [0, 2, 4, 3_600, 3_602]), maximumGap: 6)
        XCTAssertEqual(points.map(\.segment), [0, 0, 0, 1, 1])
    }

    func testSpacingEqualToThresholdStaysConnected() {
        XCTAssertEqual(segmentedSamples(samples(at: [0, 6, 12]), maximumGap: 6).map(\.segment), [0, 0, 0])
    }

    func testLoneSampleBetweenGapsIsIsolated() {
        let points = segmentedSamples(samples(at: [0, 2, 500, 1_000, 1_002]), maximumGap: 6)
        XCTAssertEqual(points.map(\.segment), [0, 0, 1, 2, 2])
        XCTAssertEqual(points.map(\.isIsolated), [false, false, true, false, false])
    }

    func testEmptyAndSingleSampleInputs() {
        XCTAssertTrue(segmentedSamples([TimeSample](), maximumGap: 6).isEmpty)
        XCTAssertEqual(segmentedSamples(samples(at: [0]), maximumGap: 6).map(\.isIsolated), [true])
    }

    func testMaximumGapIsThreeTimesTheExpectedSpacing() {
        XCTAssertEqual(maximumChartGap(for: .live, liveSpacing: 2), 6)
        XCTAssertEqual(maximumChartGap(for: .live, liveSpacing: 4), 12)
        XCTAssertEqual(maximumChartGap(for: .hour, liveSpacing: 2), 90)
        XCTAssertEqual(maximumChartGap(for: .day, liveSpacing: 2), 900)
    }

    func testNetworkSamplesKeepTheirValuesWhenSegmented() {
        let network = [
            NetworkSample(date: origin, received: 1, sent: 0),
            NetworkSample(date: origin.addingTimeInterval(7_200), received: 2, sent: 0.5)
        ]
        let points = segmentedSamples(network, maximumGap: 90)
        XCTAssertEqual(points.map(\.segment), [0, 1])
        XCTAssertEqual(points.map(\.sample), network)
    }
}
