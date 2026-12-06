import SwiftUI

struct ThermalView: View {
    let snapshot: SystemSnapshot
    let history: MetricHistory<TimeSample>
    @Binding var range: TimeRange

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            PageHeader(title: "Thermals", subtitle: "Live temperature, cooling response, and thermal pressure", range: $range, oldestSample: history.oldestDate)
            ThermalStatusPanel(snapshot: snapshot)
            HStack(spacing: 12) {
                DetailTile(title: "CPU temperature", value: formatTemperature(snapshot.cpuTemperatureMax), icon: "cpu")
                DetailTile(title: "CPU sensor average", value: formatTemperature(snapshot.cpuTemperatureAverage), icon: "thermometer.medium")
                DetailTile(title: "Cooling load", value: snapshot.fanLoad.map { formatPercent($0, digits: 0) } ?? "Unavailable", icon: "fan")
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("CPU temperature").font(.headline)
                        Text("Hottest live reading across CPU sensors").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(formatTemperature(snapshot.cpuTemperatureMax)).font(.headline).monospacedDigit()
                }
                TimelineChart(samples: history.samples(for: range), range: range, title: "CPU temperature", unit: "°C", color: .orange, usesZeroBaseline: false, liveSpacing: 4)
            }
            .monitorPanel(padding: 19)
            FanPanel(fans: snapshot.fans)
            Text("Temperature uses the hottest available CPU sensor. Fan percentages are measured against each fan’s hardware-reported maximum; battery temperature remains in Power.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct ThermalStatusPanel: View {
    let snapshot: SystemSnapshot
    private var pressure: ThermalPressure { snapshot.thermalPressure }

    private var detail: String {
        switch pressure {
        case .serious, .critical: "macOS is reducing performance to manage heat."
        case .fair: "Cooling is active; macOS has not reported a performance warning."
        case .nominal: "macOS has not reported thermal pressure."
        case .unknown: "macOS did not report a thermal state."
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: pressure.isConstrained ? "thermometer.high" : "checkmark.shield.fill")
                .font(.title2).foregroundStyle(pressure.tone.color)
            VStack(alignment: .leading, spacing: 2) {
                Text(pressure.label).font(.headline)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if let load = snapshot.fanLoad {
                Text("Fans \(formatPercent(load, digits: 0))")
                    .font(.subheadline.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(HealthThresholds.fan.tone(load).color)
            }
        }
        .padding(16)
        .background(pressure.tone.color.opacity(0.10), in: RoundedRectangle(cornerRadius: 14))
    }
}

private struct FanPanel: View {
    let fans: [FanReading]
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Cooling response", systemImage: "fan").font(.headline)
                Spacer()
                Text(fans.isEmpty ? "Unavailable" : "\(fans.count) fans").font(.caption).foregroundStyle(.secondary)
            }
            if fans.isEmpty {
                Text("Fan tachometers are not available from the system controller.").font(.subheadline).foregroundStyle(.secondary)
            } else {
                ForEach(fans) { fan in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(fan.name).font(.subheadline.weight(.medium))
                            Spacer()
                            Text("\(formatPercent(fan.percent, digits: 0)) · \(fan.currentRPM.formatted(.number.precision(.fractionLength(0)))) RPM").font(.subheadline.monospacedDigit())
                        }
                        ProgressView(value: fan.percent, total: 100).tint(HealthThresholds.fan.tone(fan.percent).color)
                        Text("Maximum \(fan.maximumRPM.formatted(.number.precision(.fractionLength(0)))) RPM").font(.caption).foregroundStyle(.secondary)
                    }
                    if fan.id != fans.last?.id { Divider() }
                }
            }
        }
        .monitorPanel()
    }
}
