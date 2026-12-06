import Foundation

/// A sample that can be charted and averaged into a coarser bucket.
protocol ChartSample: Identifiable, Equatable, Sendable {
    var date: Date { get }
    /// Average of a non-empty run of samples, dated at the last one.
    static func average(of samples: ArraySlice<Self>) -> Self
}

struct TimeSample: ChartSample, Codable {
    let date: Date
    let value: Double
    var id: Date { date }

    static func average(of samples: ArraySlice<TimeSample>) -> TimeSample {
        TimeSample(date: samples.last!.date, value: samples.reduce(0) { $0 + $1.value } / Double(samples.count))
    }
}

/// Network throughput in MB/s.
struct NetworkSample: ChartSample, Codable {
    let date: Date
    let received: Double
    let sent: Double
    var id: Date { date }

    static func average(of samples: ArraySlice<NetworkSample>) -> NetworkSample {
        let count = Double(samples.count)
        return NetworkSample(
            date: samples.last!.date,
            received: samples.reduce(0) { $0 + $1.received } / count,
            sent: samples.reduce(0) { $0 + $1.sent } / count
        )
    }
}

extension TimeRange {
    /// A longer range unlocks once recorded history (including restored history) spans it.
    /// One averaging bucket of slack is allowed because retention trims anything older than
    /// exactly 24 hours, so the span can never quite reach the full day.
    func isAvailable(oldestSample: Date?, now: Date = Date()) -> Bool {
        guard self != .live else { return true }
        guard let oldestSample else { return false }
        return now.timeIntervalSince(oldestSample) >= interval - (bucket ?? 0)
    }
}

/// Recorded history, retained for 24 hours and restored from disk at launch (see `HistoryArchive`).
/// Charts request a range and receive at most a few hundred points: raw samples for Live,
/// bucket averages otherwise. Time the app was closed is a real gap; charts break the line there.
struct MetricHistory<Sample: ChartSample>: Equatable {
    private(set) var samples: [Sample] = []
    var retention: TimeInterval = 86_400

    var oldestDate: Date? { samples.first?.date }
    var latest: Sample? { samples.last }

    mutating func append(_ sample: Sample) {
        samples.append(sample)
        let cutoff = sample.date.addingTimeInterval(-retention)
        if let first = samples.first, first.date < cutoff {
            samples.removeFirst(firstIndex(onOrAfter: cutoff))
        }
    }

    /// Prepends previously saved samples. Only samples within `retention` of `now` and older
    /// than anything already recorded are kept, so restoring never reorders or duplicates live data.
    mutating func restore(_ saved: [Sample], now: Date = Date()) {
        let cutoff = now.addingTimeInterval(-retention)
        let limit = samples.first?.date ?? now
        let older = saved.filter { $0.date >= cutoff && $0.date < limit }.sorted { $0.date < $1.date }
        samples.insert(contentsOf: older, at: 0)
    }

    /// Compact copy for persistence: bucket averages, still in date order.
    func archived(bucket: TimeInterval) -> [Sample] {
        Self.downsample(samples[...], bucket: bucket)
    }

    func samples(for range: TimeRange, now: Date = Date()) -> [Sample] {
        let visible = samples[firstIndex(onOrAfter: now.addingTimeInterval(-range.interval))...]
        guard let bucket = range.bucket else { return Array(visible) }
        return Self.downsample(visible, bucket: bucket)
    }

    static func downsample(_ samples: ArraySlice<Sample>, bucket: TimeInterval) -> [Sample] {
        var result: [Sample] = []
        var runStart = samples.startIndex
        var runKey: Int64?
        for index in samples.indices {
            let key = Int64((samples[index].date.timeIntervalSinceReferenceDate / bucket).rounded(.down))
            if let current = runKey, current != key {
                result.append(Sample.average(of: samples[runStart..<index]))
                runStart = index
            }
            runKey = key
        }
        if runStart < samples.endIndex { result.append(Sample.average(of: samples[runStart...])) }
        return result
    }

    /// Binary search: samples are appended in date order.
    private func firstIndex(onOrAfter date: Date) -> Int {
        var low = samples.startIndex, high = samples.endIndex
        while low < high {
            let middle = (low + high) / 2
            if samples[middle].date < date { low = middle + 1 } else { high = middle }
        }
        return low
    }
}
