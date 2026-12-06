import SwiftUI

struct CPUView: View {
    let snapshot: SystemSnapshot
    let history: MetricHistory<TimeSample>
    let gpuHistory: MetricHistory<TimeSample>
    let memoryHistory: MetricHistory<TimeSample>
    @Binding var range: TimeRange

    private var tone: HealthTone { snapshot.cpuUsage.map(HealthThresholds.cpu.tone) ?? .okay }

    private var loadLabel: String {
        switch tone {
        case .okay: "No pressure"
        case .watch: "Elevated load"
        case .elevated: "High load"
        case .urgent: "Critical load"
        }
    }

    private var memoryUsedValue: String {
        guard snapshot.totalMemory > 0 else { return unavailableValue }
        return "\(formatMemory(snapshot.usedMemory)) / \(formatMemory(snapshot.totalMemory))"
    }

    private var memoryInUseValue: String {
        guard snapshot.totalMemory > 0 else { return unavailableValue }
        return formatPercent(snapshot.memoryFraction * 100, digits: 0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            PageHeader(title: "CPU & Memory", subtitle: "CPU and GPU load, memory pressure, and memory in use", range: $range, oldestSample: history.oldestDate)
            cpuPanel
            HStack(spacing: 12) {
                DetailTile(title: "CPU in use", value: formatPercent(snapshot.cpuUsage), icon: "cpu")
                DetailTile(title: "GPU in use", value: formatPercent(snapshot.gpu?.device, digits: 0), icon: "rectangle.3.group")
                DetailTile(title: "Memory used", value: memoryUsedValue, icon: "memorychip")
                DetailTile(title: "Memory in use", value: memoryInUseValue, icon: "server.rack")
            }
            GPUPanel(gpu: snapshot.gpu, samples: gpuHistory.samples(for: range), range: range)
            MemoryChartPanel(snapshot: snapshot, samples: memoryHistory.samples(for: range), range: range)
            MemoryPanel(details: snapshot.memoryDetails)
        }
    }

    private var cpuPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("System activity").font(.headline)
                    Text("Average utilisation across \(snapshot.activeProcessors) active cores").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Label(loadLabel, systemImage: tone == .okay ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(tone.color)
            }
            TimelineChart(samples: history.samples(for: range), range: range, title: "CPU utilisation", unit: "%", color: tone.color, domain: 0...100)
        }
        .monitorPanel(padding: 19)
    }
}

/// GPU load is not a health metric, so the series uses purple as identity, never as a health colour.
private struct GPUPanel: View {
    let gpu: GPUUtilization?
    let samples: [TimeSample]
    let range: TimeRange

    private var caption: String {
        guard let renderer = gpu?.renderer else { return "Device utilisation reported by the graphics driver" }
        return "Device utilisation · renderer \(formatPercent(renderer, digits: 0))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Graphics activity").font(.headline)
                    Text(caption).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text(gpu.map { formatPercent($0.device, digits: 0) } ?? "Unavailable").font(.headline).monospacedDigit()
            }
            if gpu == nil && samples.isEmpty {
                Text("This Mac’s graphics driver does not report utilisation.").font(.subheadline).foregroundStyle(.secondary)
            } else {
                TimelineChart(samples: samples, range: range, title: "GPU utilisation", unit: "%", color: .purple, domain: 0...100)
            }
        }
        .monitorPanel(padding: 19)
    }
}

/// Memory in use is context, not health: indigo identifies the series; pressure carries the tone.
private struct MemoryChartPanel: View {
    let snapshot: SystemSnapshot
    let samples: [TimeSample]
    let range: TimeRange

    private var pressure: MemoryPressure? { snapshot.memoryDetails.pressure }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Memory in use").font(.headline)
                    Text("Share of physical memory occupied by active, wired, and compressed pages").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if let pressure {
                    Label("Pressure \(pressure.label.lowercased())", systemImage: pressure.tone == .okay ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(pressure.tone.color)
                }
            }
            TimelineChart(samples: samples, range: range, title: "Memory in use", unit: "%", color: .indigo, domain: 0...100)
        }
        .monitorPanel(padding: 19)
    }
}

private struct MemoryPanel: View {
    let details: MemoryDetails

    private var swapValue: String {
        guard let swap = details.swap else { return "Unavailable" }
        guard swap.totalBytes > 0 else { return "None in use" }
        return "\(formatMemory(swap.usedBytes)) of \(formatMemory(swap.totalBytes))"
    }

    private func bytes(_ value: KeyPath<MemoryBreakdown, UInt64>) -> String {
        details.breakdown.map { formatMemory($0[keyPath: value]) } ?? "Unavailable"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PressureStatus(pressure: details.pressure)
            Reading(title: "App memory", value: bytes(\.appMemory), icon: "app.badge")
            Reading(title: "Wired", value: bytes(\.wired), icon: "lock")
            Reading(title: "Compressed", value: bytes(\.compressed), icon: "archivebox")
            Reading(title: "Cached files", value: bytes(\.cachedFiles), icon: "doc.on.doc")
            Reading(title: "Swap used", value: swapValue, icon: "arrow.left.arrow.right")
            Text("Health follows macOS’s memory-pressure level, not the share of memory in use. Cached files are released when apps need memory.")
                .font(.caption).foregroundStyle(.secondary)
                .padding(.top, 10)
        }
        .monitorPanel()
    }
}

private struct PressureStatus: View {
    let pressure: MemoryPressure?

    private var icon: String {
        guard let pressure else { return "questionmark.circle" }
        return pressure.tone == .okay ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
    }

    /// Unmeasured pressure stays neutral rather than borrowing the healthy green.
    private var style: AnyShapeStyle {
        pressure.map { AnyShapeStyle($0.tone.color) } ?? AnyShapeStyle(.secondary)
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.title2).foregroundStyle(style)
            VStack(alignment: .leading, spacing: 2) {
                Text("Memory pressure").font(.headline)
                Text(pressure?.label ?? "Unavailable").font(.subheadline).foregroundStyle(style)
            }
            Spacer()
        }
        .padding(.bottom, 6)
        .accessibilityElement(children: .combine)
    }
}
