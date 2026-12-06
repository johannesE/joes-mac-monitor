import Charts
import SwiftUI

/// Nearest sample to a hovered date. Samples are date-ordered and already limited to the visible range.
func nearestSample<Sample: ChartSample>(to date: Date, in samples: [Sample]) -> Sample? {
    samples.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
}

// MARK: - Gap segmentation

/// A sample tagged with the continuous run it belongs to. Charts use `segment` as the line
/// series so that time with no recording (for example while the app was closed) stays a visible
/// break instead of a straight connecting line.
struct SegmentedSample<Sample: ChartSample>: Identifiable {
    let sample: Sample
    let segment: Int
    /// The only sample in its run; a line cannot be drawn, so charts show a point.
    let isIsolated: Bool
    var id: Sample.ID { sample.id }
}

/// The gap above which consecutive samples are not connected: three times the expected spacing.
/// Bucketed ranges expect one sample per bucket; Live expects the chart's sampling cadence.
func maximumChartGap(for range: TimeRange, liveSpacing: TimeInterval) -> TimeInterval {
    3 * (range.bucket ?? liveSpacing)
}

/// Splits date-ordered samples into runs wherever the spacing exceeds `maximumGap`.
func segmentedSamples<Sample: ChartSample>(_ samples: [Sample], maximumGap: TimeInterval) -> [SegmentedSample<Sample>] {
    var segments: [Int] = []
    segments.reserveCapacity(samples.count)
    for index in samples.indices {
        let isNewRun = index > 0 && samples[index].date.timeIntervalSince(samples[index - 1].date) > maximumGap
        segments.append(index == 0 ? 0 : segments[index - 1] + (isNewRun ? 1 : 0))
    }
    return samples.indices.map { index in
        let segment = segments[index]
        let hasNeighbour = (index > 0 && segments[index - 1] == segment) || (index + 1 < samples.count && segments[index + 1] == segment)
        return SegmentedSample(sample: samples[index], segment: segment, isIsolated: !hasNeighbour)
    }
}

private struct ChartHoverOverlay<Sample: ChartSample>: View {
    let proxy: ChartProxy
    let samples: [Sample]
    @Binding var selected: Sample?

    var body: some View {
        GeometryReader { geometry in
            Rectangle().fill(.clear).contentShape(Rectangle()).onContinuousHover { phase in
                switch phase {
                case .active(let location):
                    guard let plotFrame = proxy.plotFrame else { return }
                    let origin = geometry[plotFrame].origin
                    if let date: Date = proxy.value(atX: location.x - origin.x) {
                        selected = nearestSample(to: date, in: samples)
                    }
                case .ended:
                    selected = nil
                }
            }
        }
    }
}

private struct CollectingOverlay: View {
    let isEmpty: Bool
    var body: some View {
        if isEmpty {
            Text("Collecting first samples…").font(.caption).foregroundStyle(.secondary)
        }
    }
}

@AxisContentBuilder
private func timeAxis(_ range: TimeRange) -> some AxisContent {
    AxisMarks(values: .automatic(desiredCount: 4)) {
        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
        if range == .live {
            AxisValueLabel(format: .dateTime.hour().minute().second())
        } else {
            AxisValueLabel(format: .dateTime.hour().minute())
        }
    }
}

/// Single-series chart. `samples` must already be limited to `range` (see `MetricHistory.samples(for:)`).
struct TimelineChart: View {
    let samples: [TimeSample]
    let range: TimeRange
    let title: String
    let unit: String
    let color: Color
    var domain: ClosedRange<Double>? = nil
    var usesZeroBaseline = true
    /// Expected seconds between raw samples (CPU every 2 s, temperature sensors every 4 s).
    var liveSpacing: TimeInterval = 2
    @State private var selected: TimeSample?

    private var points: [SegmentedSample<TimeSample>] {
        segmentedSamples(samples, maximumGap: maximumChartGap(for: range, liveSpacing: liveSpacing))
    }

    private var yDomain: ClosedRange<Double> {
        if let domain { return domain }
        let values = samples.map(\.value)
        guard let minimum = values.min(), let maximum = values.max() else { return 0...1 }
        if usesZeroBaseline { return 0...max(maximum * 1.2, 0.1) }
        // Temperatures vary within a narrow, meaningful band. A zero baseline
        // makes a 1–2 °C change visually disappear, so use a stable padded range.
        let padding = max((maximum - minimum) * 0.2, 1)
        return max(0, minimum - padding)...(maximum + padding)
    }

    private var valueDigits: Int { unit == "%" ? 1 : 2 }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(title) (\(unit))").font(.caption).foregroundStyle(.secondary)
            Chart(points) { point in
                let sample = point.sample
                if usesZeroBaseline {
                    AreaMark(x: .value("Time", sample.date), y: .value(title, sample.value), series: .value("Segment", point.segment), stacking: .unstacked)
                        .foregroundStyle(color.opacity(0.12))
                }
                LineMark(x: .value("Time", sample.date), y: .value(title, sample.value), series: .value("Segment", point.segment))
                    .foregroundStyle(color)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                if point.isIsolated {
                    PointMark(x: .value("Time", sample.date), y: .value(title, sample.value))
                        .foregroundStyle(color)
                        .symbolSize(18)
                }
                if let selected, selected.id == sample.id {
                    RuleMark(x: .value("Time", selected.date))
                        .foregroundStyle(.secondary.opacity(0.55))
                        .annotation(position: .top, overflowResolution: .init(x: .fit, y: .disabled)) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(selected.value.formatted(.number.precision(.fractionLength(valueDigits))) + " " + unit).font(.caption.weight(.semibold))
                                Text(selected.date, format: .dateTime.hour().minute().second()).font(.caption2).foregroundStyle(.secondary)
                            }
                            .padding(6)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
                        }
                }
            }
            .chartYScale(domain: yDomain)
            .chartYAxis {
                AxisMarks(position: .leading) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                    AxisValueLabel {
                        if let number = value.as(Double.self) { Text(number.formatted(.number.precision(.fractionLength(unit == "%" ? 0 : 1)))) }
                    }
                }
            }
            .chartXAxis { timeAxis(range) }
            .chartOverlay { proxy in ChartHoverOverlay(proxy: proxy, samples: samples, selected: $selected) }
            .overlay { CollectingOverlay(isEmpty: samples.isEmpty) }
            .frame(height: 165)
            .accessibilityElement()
            .accessibilityLabel("\(title) chart, \(range.rawValue)")
            .accessibilityValue(samples.last.map { "Latest \($0.value.formatted(.number.precision(.fractionLength(valueDigits)))) \(unit)" } ?? "No data yet")
        }
    }
}

/// Incoming and outgoing throughput (MB/s). Both series are always drawn, including a zero baseline.
struct NetworkTimelineChart: View {
    let samples: [NetworkSample]
    let range: TimeRange
    @State private var selected: NetworkSample?

    private var upperBound: Double { max(samples.map { max($0.received, $0.sent) }.max() ?? 0.1, 0.1) * 1.2 }
    private var latest: NetworkSample? { samples.last }
    private var points: [SegmentedSample<NetworkSample>] {
        segmentedSamples(samples, maximumGap: maximumChartGap(for: range, liveSpacing: 2))
    }

    private func megabytes(_ value: Double?) -> String { (value ?? 0).formatted(.number.precision(.fractionLength(2))) + " MB/s" }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 14) {
                Label("Incoming \(megabytes(latest?.received))", systemImage: "circle.fill").foregroundStyle(.mint)
                Label("Outgoing \(megabytes(latest?.sent))", systemImage: "circle.dashed").foregroundStyle(.blue)
            }
            .font(.caption)
            Text("Throughput (MB/s)").font(.caption).foregroundStyle(.secondary)
            Chart(points) { point in
                let sample = point.sample
                // A series key is essential here. Without it, Charts treats every
                // LineMark as one continuous path and connects incoming to outgoing
                // at each timestamp, producing vertical zigzags. The key combines the
                // direction with the gap segment, so recording gaps also break each line;
                // colour still comes from the direction alone.
                LineMark(x: .value("Time", sample.date), y: .value("Throughput", sample.received), series: .value("Series", "Incoming \(point.segment)"))
                    .foregroundStyle(by: .value("Direction", "Incoming"))
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .symbol(Circle())
                    .symbolSize(point.isIsolated ? 18 : 0)
                LineMark(x: .value("Time", sample.date), y: .value("Throughput", sample.sent), series: .value("Series", "Outgoing \(point.segment)"))
                    .foregroundStyle(by: .value("Direction", "Outgoing"))
                    .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round, dash: [6, 4]))
                    .symbol(Circle())
                    .symbolSize(range == .live || point.isIsolated ? 20 : 0)
                if let selected, selected.id == sample.id {
                    RuleMark(x: .value("Time", selected.date))
                        .foregroundStyle(.secondary.opacity(0.55))
                        .annotation(position: .top, overflowResolution: .init(x: .fit, y: .disabled)) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("↓ \(megabytes(selected.received))")
                                Text("↑ \(megabytes(selected.sent))")
                            }
                            .font(.caption.weight(.semibold))
                            .padding(6)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
                        }
                }
            }
            .chartForegroundStyleScale(["Incoming": .mint, "Outgoing": .blue])
            .chartLegend(.hidden) // The live legend above already names both series.
            .chartYScale(domain: 0...upperBound)
            .chartYAxis {
                AxisMarks(position: .leading) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                    AxisValueLabel {
                        if let number = value.as(Double.self) { Text(number.formatted(.number.precision(.fractionLength(upperBound < 1 ? 2 : 1)))) }
                    }
                }
            }
            .chartXAxis { timeAxis(range) }
            .chartOverlay { proxy in ChartHoverOverlay(proxy: proxy, samples: samples, selected: $selected) }
            .overlay { CollectingOverlay(isEmpty: samples.isEmpty) }
            .frame(height: 165)
            .accessibilityElement()
            .accessibilityLabel("Network throughput chart, \(range.rawValue)")
            .accessibilityValue("Incoming \(megabytes(latest?.received)), outgoing \(megabytes(latest?.sent))")
        }
    }
}
