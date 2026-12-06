import XCTest
@testable import Joe_s_Mac_Monitor

final class MetricHistoryTests: XCTestCase {
    private let origin = Date(timeIntervalSinceReferenceDate: 1_000_000)

    private func history(every seconds: TimeInterval, count: Int) -> MetricHistory<TimeSample> {
        var history = MetricHistory<TimeSample>()
        for index in 0..<count {
            history.append(TimeSample(date: origin.addingTimeInterval(Double(index) * seconds), value: Double(index)))
        }
        return history
    }

    func testRetentionDropsSamplesOlderThanADay() {
        var history = MetricHistory<TimeSample>()
        history.append(TimeSample(date: origin, value: 1))
        history.append(TimeSample(date: origin.addingTimeInterval(86_401), value: 2))
        XCTAssertEqual(history.samples.map(\.value), [2])
    }

    func testLiveRangeReturnsRawSamplesFromTheLastMinute() {
        let history = history(every: 2, count: 100) // 198 seconds
        let now = origin.addingTimeInterval(198)
        let live = history.samples(for: .live, now: now)
        XCTAssertEqual(live.count, 31)
        XCTAssertEqual(live.first?.date, now.addingTimeInterval(-60))
    }

    func testDayRangeIsDownsampledToBucketAverages() {
        let history = history(every: 2, count: 43_200) // a full day
        let now = origin.addingTimeInterval(86_398)
        let day = history.samples(for: .day, now: now)
        XCTAssertLessThanOrEqual(day.count, 290)
        XCTAssertGreaterThanOrEqual(day.count, 287)
    }

    func testDownsampleAveragesEachBucket() {
        let samples = [0.0, 10, 20, 30].enumerated().map { TimeSample(date: origin.addingTimeInterval(Double($0.offset) * 15), value: $0.element) }
        let buckets = MetricHistory<TimeSample>.downsample(samples[...], bucket: 30)
        XCTAssertEqual(buckets.map(\.value), [5, 25])
    }

    func testNetworkSamplesAverageBothDirections() {
        let samples = [NetworkSample(date: origin, received: 1, sent: 0), NetworkSample(date: origin.addingTimeInterval(1), received: 3, sent: 2)]
        let average = NetworkSample.average(of: samples[...])
        XCTAssertEqual(average.received, 2)
        XCTAssertEqual(average.sent, 1)
    }
}
