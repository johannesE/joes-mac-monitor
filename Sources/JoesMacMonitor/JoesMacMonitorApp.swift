import SwiftUI
import Charts
import Combine
import AppKit
#if canImport(FoundationModels)
import FoundationModels
#endif

@main
struct JoesMacMonitorApp: App {
    var body: some Scene {
        WindowGroup {
            MonitorWindow()
                .frame(minWidth: 980, minHeight: 680)
        }
        .windowStyle(.hiddenTitleBar)
    }
}

private struct MonitorWindow: View {
    @StateObject private var store = MonitorStore()
    @State private var selection: MonitorSection = .overview
    @State private var range: TimeRange = .live

    var body: some View {
        NavigationSplitView {
            Sidebar(selection: $selection, snapshot: store.snapshot)
                .navigationSplitViewColumnWidth(min: 205, ideal: 220, max: 240)
        } detail: {
            ZStack(alignment: .topLeading) {
            ScrollView {
            Group {
                switch selection {
                case .overview: OverviewView(snapshot: store.snapshot, history: store.cpuHistory, range: $range, chooseFolder: store.chooseFolderForAnalysis, selectSection: { selection = $0 })
                case .cpu: CPUView(snapshot: store.snapshot, history: store.cpuHistory, range: $range, requestQuit: store.requestQuit)
                case .network: NetworkView(snapshot: store.snapshot, history: store.networkHistory, range: $range)
                case .power: PowerView(snapshot: store.snapshot)
                case .thermal: ThermalView(snapshot: store.snapshot, cpuHistory: store.cpuTemperatureHistory, range: $range)
                case .storage: StorageView(snapshot: store.snapshot, isAnalyzing: store.isAnalyzingFolder, chooseFolder: store.chooseFolderForAnalysis, drillInto: store.analyzeFolder, goUp: store.analyzeParentFolder)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            }
            .padding(24)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .task { store.start() }
        .onAppear { store.start() }
    }
}


private struct Sidebar: View {
    @Binding var selection: MonitorSection
    let snapshot: SystemSnapshot

    private var status: (text: String, icon: String, color: Color) {
        let thermal: HealthTone = snapshot.thermalState == "Critical thermal pressure" ? .urgent : snapshot.isThermallyConstrained ? .elevated : snapshot.thermalState == "Elevated temperature" ? .watch : .okay
        let cpu = HealthTone.highIsWorse(snapshot.cpuUsage, watch: 70, elevated: 85, urgent: 95)
        let memory = HealthTone.highIsWorse(snapshot.memoryFraction * 100, watch: 75, elevated: 85, urgent: 95)
        let storage = HealthTone.highIsWorse(snapshot.storageUsedFraction * 100, watch: 80, elevated: 90, urgent: 97)
        let worst = [thermal, cpu, memory, storage].max() ?? .okay
        switch worst {
        case .urgent: return ("Immediate attention needed", "exclamationmark.octagon.fill", worst.color)
        case .elevated: return ("Something needs attention", "exclamationmark.triangle.fill", worst.color)
        case .watch: return ("One metric is elevated", "exclamationmark.circle.fill", worst.color)
        case .okay: return ("Everything is within normal range", "checkmark.circle.fill", worst.color)
        }
    }

    var body: some View {
        List(selection: $selection) {
            Section { ForEach(MonitorSection.allCases) { item in Label(item.rawValue, systemImage: item.icon).tag(item) } }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .top) {
            HStack(spacing: 7) {
                Image(systemName: "scope")
                    .foregroundStyle(.blue)
                Text("Joe’s Mac Monitor")
                    .font(.headline)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
        }
        .safeAreaInset(edge: .bottom) {
            Label(status.text, systemImage: status.icon)
                .font(.caption)
                .foregroundStyle(status.color)
                .padding(14)
        }
    }
}

private struct PageHeader: View {
    let title: String
    let subtitle: String
    let range: Binding<TimeRange>?
    var oldestSample: Date? = nil

    private func isAvailable(_ value: TimeRange) -> Bool {
        guard value != .live, let oldestSample else { return value == .live }
        return Date().timeIntervalSince(oldestSample) >= value.interval
    }

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 25, weight: .semibold, design: .rounded))
                Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            if let range {
                HStack(spacing: 2) {
                    ForEach(TimeRange.allCases) { value in
                        if isAvailable(value) {
                            Button(value.rawValue) { range.wrappedValue = value }
                                .buttonStyle(.borderedProminent)
                                .tint(range.wrappedValue == value ? .blue : .gray.opacity(0.35))
                                .controlSize(.small)
                        } else {
                            Label(value.rawValue, systemImage: "lock.fill")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 7)
                                .help("\(value.rawValue) unlocks after \(value.rawValue) of recorded data.")
                        }
                    }
                }
                .accessibilityLabel("Time range")
            }
        }
    }
}

private struct ResourceRow: View {
    let title: String, value: String, detail: String, icon: String, tint: Color
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 13) {
                Image(systemName: icon).foregroundStyle(tint).frame(width: 22)
                VStack(alignment: .leading, spacing: 2) { Text(title).fontWeight(.medium); Text(detail).font(.caption).foregroundStyle(.secondary) }
                Spacer()
                Text(value).font(.headline).monospacedDigit()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityHint("Open \(title) details")
    }
}

@MainActor
private final class MonitorBriefing: ObservableObject {
    @Published var text = "Reading your Mac…"
    @Published var state = "Local analysis"
    @Published var isGenerating = false
    private var lastGenerated = Date.distantPast

    func refresh(for snapshot: SystemSnapshot) {
        guard snapshot.hasLoaded else { return }
        let fallback = localBriefing(snapshot)
        guard !isGenerating, Date().timeIntervalSince(lastGenerated) > 45 else { return }
        text = fallback
        lastGenerated = Date()
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *), SystemLanguageModel.default.isAvailable {
            isGenerating = true
            state = "On-device Apple Intelligence"
            let context = "CPU \(snapshot.cpuUsage.formatted(.number.precision(.fractionLength(1)))) percent; memory \(snapshot.usedMemory.formatted(.byteCount(style: .memory))) of \(snapshot.totalMemory.formatted(.byteCount(style: .memory))); receive \(snapshot.downloadPerSecond.formatted(.byteCount(style: .file))) per second; available disk \(snapshot.freeStorage.formatted(.byteCount(style: .file))); thermal state \(snapshot.thermalState); CPU temperature \(snapshot.cpuTemperatureMax.map { $0.formatted(.number.precision(.fractionLength(1))) + " C" } ?? "unavailable")."
            Task { [weak self] in
                do {
                    let session = LanguageModelSession(instructions: "You are the concise local analyst for a Mac monitor. Summarize the supplied telemetry in at most two plain sentences. State only evidence in the telemetry. Identify one actionable concern only if it exists; do not invent causes, alarms, temperatures, processes, or advice.")
                    let response = try await session.respond(to: context)
                    self?.text = response.content
                } catch {
                    self?.text = fallback
                    self?.state = "Local analysis"
                }
                self?.isGenerating = false
            }
        }
        #endif
    }
}

private func localBriefing(_ snapshot: SystemSnapshot) -> String {
    if snapshot.isThermallyConstrained { return "Thermal pressure is limiting performance. Reduce sustained workload or improve airflow before continuing intensive work." }
    if snapshot.cpuUsage > 85 { return "CPU use is high right now at \(snapshot.cpuUsage.formatted(.number.precision(.fractionLength(0))))%. Open CPU & Memory to identify the active process." }
    if snapshot.storageUsedFraction > 0.9 { return "Macintosh HD is low on space. \(snapshot.freeStorage.formatted(.byteCount(style: .file))) is available for apps and files." }
    if snapshot.memoryFraction > 0.85 { return "Memory use is \((snapshot.memoryFraction * 100).formatted(.number.precision(.fractionLength(0))))% of physical memory. Check CPU & Memory for the largest process." }
    return "Your Mac is operating normally. CPU, memory, network, storage, and thermal state are within the current thresholds."
}

private struct BriefingPanel: View {
    let text: String, state: String, isGenerating: Bool
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "sparkles").foregroundStyle(.blue).padding(.top, 2)
            VStack(alignment: .leading, spacing: 4) { HStack { Text("Mac briefing").font(.headline); Spacer(); if isGenerating { ProgressView().controlSize(.small) } }; Text(text).font(.subheadline); Text(state).font(.caption).foregroundStyle(.secondary) }
        }
        .padding(16)
        .background(.background, in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct OverviewView: View {
    let snapshot: SystemSnapshot
    let history: [TimeSample]
    @Binding var range: TimeRange
    let chooseFolder: () -> Void
    let selectSection: (MonitorSection) -> Void
    @StateObject private var briefing = MonitorBriefing()

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            PageHeader(title: "Overview", subtitle: "What needs your attention right now", range: nil)
            BriefingPanel(text: briefing.text, state: briefing.state, isGenerating: briefing.isGenerating)
            VStack(spacing: 0) {
                ResourceRow(title: "CPU", value: snapshot.cpuUsage.formatted(.number.precision(.fractionLength(1))) + "%", detail: snapshot.hasLoaded ? "Average across \(snapshot.activeProcessors) active cores" : "Reading system…", icon: "cpu", tint: .blue, action: { selectSection(.cpu) })
                Divider()
                ResourceRow(title: "Memory", value: snapshot.hasLoaded ? "\(snapshot.usedMemory.formatted(.byteCount(style: .memory))) / \(snapshot.totalMemory.formatted(.byteCount(style: .memory)))" : "—", detail: "Memory in use", icon: "memorychip", tint: .indigo, action: { selectSection(.cpu) })
                Divider()
                ResourceRow(title: "Network", value: snapshot.hasLoaded ? snapshot.downloadPerSecond.formatted(.byteCount(style: .file)) + "/s" : "—", detail: "Network activity", icon: "network", tint: .mint, action: { selectSection(.network) })
                Divider()
                ResourceRow(title: "Power", value: snapshot.batteryLevel > 0 ? snapshot.batteryLevel.formatted(.number.precision(.fractionLength(0))) + "%" : "—", detail: snapshot.batteryDetail, icon: "battery.75percent", tint: .orange, action: { selectSection(.power) })
                Divider()
                ResourceRow(title: "Storage", value: snapshot.hasLoaded ? snapshot.freeStorage.formatted(.byteCount(style: .file)) + " available" : "—", detail: "Available on Macintosh HD", icon: "internaldrive", tint: .teal, action: { selectSection(.storage) })
            }
            .background(.background, in: RoundedRectangle(cornerRadius: 12))
        }
        .task { briefing.refresh(for: snapshot) }
        .onChange(of: snapshot.cpuUsage) { _, _ in briefing.refresh(for: snapshot) }
    }
}

private struct CPUView: View {
    let snapshot: SystemSnapshot
    let history: [TimeSample]
    @Binding var range: TimeRange
    let requestQuit: (Int) -> Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            PageHeader(title: "CPU & Memory", subtitle: "Load, pressure, and available memory", range: $range, oldestSample: history.first?.date)
            ActivityField(history: history, cpu: snapshot.cpuUsage, memory: snapshot.memoryFraction, cores: snapshot.activeProcessors, range: range)
            HStack(spacing: 12) {
                DetailTile(title: "CPU in use", value: "\(snapshot.cpuUsage.formatted(.number.precision(.fractionLength(1))))%", icon: "cpu")
                DetailTile(title: "Memory used", value: "\(snapshot.usedMemory.formatted(.byteCount(style: .memory))) / \(snapshot.totalMemory.formatted(.byteCount(style: .memory)))", icon: "memorychip")
                DetailTile(title: "Memory in use", value: "\((snapshot.memoryFraction * 100).formatted(.number.precision(.fractionLength(0))))%", icon: "server.rack")
            }
            ProcessPanel(processes: snapshot.processes, requestQuit: requestQuit)
        }
    }
}

private struct NetworkView: View {
    let snapshot: SystemSnapshot
    let history: [NetworkSample]
    @Binding var range: TimeRange
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            PageHeader(title: "Network", subtitle: "Interface throughput and connectivity", range: $range, oldestSample: history.first?.date)
            NetworkField(history: history, current: snapshot.downloadPerSecond, range: range)
            HStack(spacing: 12) {
                DetailTile(title: "Receiving", value: snapshot.downloadPerSecond.formatted(.byteCount(style: .file)) + "/s", icon: "arrow.down.circle")
                DetailTile(title: "Sending", value: snapshot.uploadPerSecond.formatted(.byteCount(style: .file)) + "/s", icon: "arrow.up.circle")
                DetailTile(title: "Interfaces", value: "\(snapshot.networkInterfaces)", icon: "network")
            }
            if let details = snapshot.networkDetails { NetworkInterfacePanel(details: details) }
            SystemLink(title: "Open Network settings", icon: "gearshape", url: "x-apple.systempreferences:com.apple.Network-Settings.extension")
        }
    }
}

private struct PowerView: View {
    let snapshot: SystemSnapshot
    private var batteryTone: HealthTone {
        let level = HealthTone.lowIsWorse(snapshot.batteryLevel, watch: 35, elevated: 20, urgent: 10)
        let health = snapshot.batteryHealth.map { HealthTone.lowIsWorse($0, watch: 90, elevated: 80, urgent: 60) } ?? .okay
        return max(level, health)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            PageHeader(title: "Power", subtitle: "Battery level, condition, and charging", range: nil)
            HStack(spacing: 28) {
                VStack(spacing: 9) {
                    Image(systemName: "battery.100percent.bolt")
                        .font(.system(size: 76, weight: .regular))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(batteryTone.color)
                    Text(snapshot.batteryLevel.formatted(.number.precision(.fractionLength(0))) + "%")
                        .font(.system(size: 34, weight: .semibold, design: .rounded))
                    Text(snapshot.isCharging ? "Charging" : snapshot.powerSource)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(width: 170, height: 170)
                VStack(spacing: 0) {
                    Reading(title: "Battery health", value: snapshot.batteryHealth.map { "\($0.formatted(.number.precision(.fractionLength(0))))%" } ?? "Unavailable", icon: "heart.text.square")
                    Reading(title: "Cycle count", value: snapshot.batteryCycles.map(String.init) ?? "Unavailable", icon: "arrow.triangle.2.circlepath")
                    Reading(title: "Battery temperature", value: snapshot.batteryTemperature.map { "\($0.formatted(.number.precision(.fractionLength(1)))) °C" } ?? "Unavailable", icon: "thermometer.variable")
                    Reading(title: "Charging rate", value: snapshot.isCharging ? (snapshot.chargeRateWatts.map { "\($0.formatted(.number.precision(.fractionLength(1)))) W" } ?? "Calculating…") : "Not charging", icon: "bolt.circle")
                    Reading(title: "Time to full", value: snapshot.isCharging ? chargeTime(snapshot.minutesToFullCharge) : "Not charging", icon: "clock")
                    Reading(title: "Power source", value: snapshot.powerSource, icon: "bolt.batteryblock")
                }
                .frame(maxWidth: 410)
            }
            SystemLink(title: "Open Battery settings", icon: "battery.100.bolt", url: "x-apple.systempreferences:com.apple.Battery-Settings.extension")
        }
    }
}

private func chargeTime(_ minutes: Int?) -> String {
    guard let minutes else { return "Estimating…" }
    let hours = minutes / 60, remainder = minutes % 60
    return hours > 0 ? "\(hours) hr \(remainder) min" : "\(remainder) min"
}

private struct ThermalView: View {
    let snapshot: SystemSnapshot
    let cpuHistory: [TimeSample]
    @Binding var range: TimeRange
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            PageHeader(title: "Thermals", subtitle: "Live temperature, cooling response, and thermal pressure", range: $range, oldestSample: cpuHistory.first?.date)
            ThermalStatusPanel(snapshot: snapshot)
            HStack(spacing: 12) {
                DetailTile(title: "CPU temperature", value: snapshot.cpuTemperatureMax.map { "\($0.formatted(.number.precision(.fractionLength(1)))) °C" } ?? "Unavailable", icon: "cpu")
                DetailTile(title: "CPU sensor average", value: snapshot.cpuTemperatureAverage.map { "\($0.formatted(.number.precision(.fractionLength(1)))) °C" } ?? "Unavailable", icon: "thermometer.medium")
                DetailTile(title: "Cooling load", value: snapshot.fanLoad.map { "\($0.formatted(.number.precision(.fractionLength(0))))%" } ?? "Unavailable", icon: "fan")
            }
            TemperatureField(history: cpuHistory, current: snapshot.cpuTemperatureMax, range: range)
            FanPanel(fans: snapshot.fans)
            Text("Temperature uses the hottest available CPU sensor. Fan percentages are measured against each fan’s hardware-reported maximum; battery temperature remains in Power.").font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct ThermalStatusPanel: View {
    let snapshot: SystemSnapshot
    private var tone: HealthTone { snapshot.thermalState == "Critical thermal pressure" ? .urgent : snapshot.isThermallyConstrained ? .elevated : snapshot.thermalState == "Elevated temperature" ? .watch : .okay }
    private var detail: String {
        if snapshot.isThermallyConstrained { return "macOS is reducing performance to manage heat." }
        if snapshot.thermalState == "Elevated temperature" { return "Cooling is active; macOS has not reported a performance warning." }
        return "macOS has not reported thermal pressure." }
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: snapshot.isThermallyConstrained ? "thermometer.high" : "checkmark.shield.fill")
                .font(.title2).foregroundStyle(tone.color)
            VStack(alignment: .leading, spacing: 2) {
                Text(snapshot.thermalState).font(.headline)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if let load = snapshot.fanLoad { Text("Fans \(load.formatted(.number.precision(.fractionLength(0))))%").font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(HealthTone.highIsWorse(load, watch: 65, elevated: 80, urgent: 95).color) }
        }
        .padding(16)
        .background(tone.color.opacity(0.10), in: RoundedRectangle(cornerRadius: 14))
    }
}

private struct FanPanel: View {
    let fans: [FanReading]
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack { Label("Cooling response", systemImage: "fan").font(.headline); Spacer(); Text(fans.isEmpty ? "Unavailable" : "\(fans.count) fans").font(.caption).foregroundStyle(.secondary) }
            if fans.isEmpty {
                Text("Fan tachometers are not available from the system controller.").font(.subheadline).foregroundStyle(.secondary)
            } else {
                ForEach(fans) { fan in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack { Text(fan.name).font(.subheadline.weight(.medium)); Spacer(); Text("\(fan.percent.formatted(.number.precision(.fractionLength(0))))% · \(fan.currentRPM.formatted(.number.precision(.fractionLength(0)))) RPM").font(.subheadline.monospacedDigit()) }
                        ProgressView(value: fan.percent, total: 100).tint(HealthTone.highIsWorse(fan.percent, watch: 65, elevated: 80, urgent: 95).color)
                        Text("Maximum \(fan.maximumRPM.formatted(.number.precision(.fractionLength(0)))) RPM").font(.caption).foregroundStyle(.secondary)
                    }
                    if fan.id != fans.last?.id { Divider() }
                }
            }
        }
        .padding(16)
        .background(.background, in: RoundedRectangle(cornerRadius: 14))
    }
}

private struct StorageView: View {
    let snapshot: SystemSnapshot
    let isAnalyzing: Bool
    let chooseFolder: () -> Void
    let drillInto: (FolderUsage) -> Void
    let goUp: () -> Void
    private var usageTone: HealthTone { HealthTone.highIsWorse(snapshot.storageUsedFraction * 100, watch: 80, elevated: 90, urgent: 97) }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            PageHeader(title: "Storage", subtitle: "A practical map of your disk", range: nil)
            VStack(alignment: .leading, spacing: 10) {
                HStack { Text("Macintosh HD").font(.headline); Spacer(); Text("\(snapshot.freeStorage.formatted(.byteCount(style: .file))) available for apps and files").foregroundStyle(.secondary) }
                GeometryReader { proxy in
                    HStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 7)
                            .fill(usageTone.color)
                            .frame(width: max(20, proxy.size.width * snapshot.storageUsedFraction))
                            .overlay(alignment: .bottomLeading) { Text("Used").font(.caption2).foregroundStyle(.white).padding(8) }
                        RoundedRectangle(cornerRadius: 7)
                            .fill(.green.opacity(0.8))
                            .frame(width: max(20, proxy.size.width * (1 - snapshot.storageUsedFraction)))
                            .overlay(alignment: .bottomLeading) { Text("Free").font(.caption2).foregroundStyle(.white).padding(8) }
                    }
                }.frame(height: 130)
            }
            .padding(20)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14))
            FolderPanel(folders: snapshot.folders, rootName: snapshot.folderRootName, isAnalyzing: isAnalyzing, chooseFolder: chooseFolder, drillInto: drillInto, goUp: goUp)
            if !snapshot.storageEntries.isEmpty { StorageInsightsPanel(entries: snapshot.storageEntries, totalBytes: snapshot.storageTotalBytes, hiddenCount: snapshot.hiddenStorageEntryCount) }
            SystemLink(title: "Open Storage Management", icon: "externaldrive", url: "x-apple.systempreferences:com.apple.settings.Storage")
        }
    }
}

private struct ActivityField: View {
    let history: [TimeSample]
    let cpu: Double
    let memory: Double
    let cores: Int
    let range: TimeRange
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            let tone = HealthTone.highIsWorse(cpu, watch: 70, elevated: 85, urgent: 95)
            HStack { VStack(alignment: .leading, spacing: 3) { Text("System activity").font(.headline); Text("Average utilisation across \(cores) active cores over the selected range").font(.caption).foregroundStyle(.secondary) }; Spacer(); Label(tone == .okay ? "No pressure" : tone == .watch ? "Elevated load" : tone == .elevated ? "High load" : "Critical load", systemImage: tone == .okay ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").font(.caption).foregroundStyle(tone.color) }
            TimelineChart(samples: history, range: range, title: "CPU utilisation", unit: "%", color: tone.color, domain: 0...100)
        }
        .padding(19)
        .background(.background, in: RoundedRectangle(cornerRadius: 14))
    }
}

private struct NetworkField: View {
    let history: [NetworkSample]
    let current: Int64
    let range: TimeRange
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack { VStack(alignment: .leading, spacing: 3) { Text("Network flow").font(.headline); Text("Incoming and outgoing traffic over the selected range").font(.caption).foregroundStyle(.secondary) }; Spacer(); Text(current.formatted(.byteCount(style: .file)) + "/s").font(.headline).monospacedDigit() }
            NetworkTimelineChart(samples: history, range: range)
        }.padding(19).background(.background, in: RoundedRectangle(cornerRadius: 14))
    }
}

private struct TemperatureField: View {
    let history: [TimeSample]
    let current: Double?
    let range: TimeRange
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack { VStack(alignment: .leading, spacing: 3) { Text("CPU temperature").font(.headline); Text("Hottest live reading across CPU sensors").font(.caption).foregroundStyle(.secondary) }; Spacer(); Text(current.map { "\($0.formatted(.number.precision(.fractionLength(1)))) °C" } ?? "Unavailable").font(.headline).monospacedDigit() }
            TimelineChart(samples: history, range: range, title: "CPU temperature", unit: "°C", color: .orange)
        }
        .padding(19)
        .background(.background, in: RoundedRectangle(cornerRadius: 14))
    }
}

private struct TimelineChart: View {
    let samples: [TimeSample]
    let range: TimeRange
    let title: String
    let unit: String
    let color: Color
    var domain: ClosedRange<Double>? = nil
    @State private var selected: TimeSample?

    private var visible: [TimeSample] { samples.filter { $0.date >= Date().addingTimeInterval(-range.interval) } }
    private var yDomain: ClosedRange<Double> {
        if let domain { return domain }
        let maximum = max(visible.map(\.value).max() ?? 1, 0.1)
        return 0...(maximum * 1.2)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(title) (\(unit))")
                .font(.caption)
                .foregroundStyle(.secondary)
            Chart(visible) { sample in
                AreaMark(x: .value("Time", sample.date), y: .value(title, sample.value))
                    .foregroundStyle(color.opacity(0.12))
                LineMark(x: .value("Time", sample.date), y: .value(title, sample.value))
                    .foregroundStyle(color)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                if let selected {
                    RuleMark(x: .value("Time", selected.date))
                        .foregroundStyle(.secondary.opacity(0.55))
                        .annotation(position: .top, overflowResolution: .init(x: .fit, y: .disabled)) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(selected.value.formatted(.number.precision(.fractionLength(unit == "%" ? 1 : 2))) + " " + unit).font(.caption.weight(.semibold))
                                Text(selected.date, format: .dateTime.hour().minute().second()).font(.caption2).foregroundStyle(.secondary)
                            }
                            .padding(6).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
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
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)); if range == .live { AxisValueLabel(format: .dateTime.hour().minute().second()) } else { AxisValueLabel(format: .dateTime.hour().minute()) } } }
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    Rectangle().fill(.clear).contentShape(Rectangle()).onContinuousHover { phase in
                        switch phase {
                        case .active(let location):
                            if let plotFrame = proxy.plotFrame {
                                let origin = geometry[plotFrame].origin
                                if let date: Date = proxy.value(atX: location.x - origin.x) {
                                    selected = visible.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
                                }
                            }
                        case .ended: selected = nil
                        }
                    }
                }
            }
            .frame(height: 165)
        }
    }
}

private struct NetworkTimelineChart: View {
    let samples: [NetworkSample]
    let range: TimeRange
    @State private var selected: NetworkSample?
    private var visible: [NetworkSample] { samples.filter { $0.date >= Date().addingTimeInterval(-range.interval) } }
    private var upperBound: Double { max(visible.map { max($0.received, $0.sent) }.max() ?? 0.1, 0.1) * 1.2 }
    private var latest: NetworkSample? { visible.last }
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 14) {
                Label("Incoming \(latest?.received.formatted(.number.precision(.fractionLength(2))) ?? "0.00") MB/s", systemImage: "circle.fill").foregroundStyle(.mint)
                Label("Outgoing \(latest?.sent.formatted(.number.precision(.fractionLength(2))) ?? "0.00") MB/s", systemImage: "circle.dashed").foregroundStyle(.blue)
            }.font(.caption)
            Text("Throughput (MB/s)").font(.caption).foregroundStyle(.secondary)
            Chart(visible) { sample in
                LineMark(x: .value("Time", sample.date), y: .value("Incoming", sample.received)).foregroundStyle(.mint).lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                LineMark(x: .value("Time", sample.date), y: .value("Outgoing", sample.sent)).foregroundStyle(.blue).lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round, dash: [6, 4])).symbol(Circle())
                if let selected { RuleMark(x: .value("Time", selected.date)).foregroundStyle(.secondary.opacity(0.55)).annotation(position: .top, overflowResolution: .init(x: .fit, y: .disabled)) { VStack(alignment: .leading, spacing: 2) { Text("↓ \(selected.received.formatted(.number.precision(.fractionLength(2)))) MB/s"); Text("↑ \(selected.sent.formatted(.number.precision(.fractionLength(2)))) MB/s") }.font(.caption.weight(.semibold)).padding(6).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6)) } }
            }
            .chartYScale(domain: 0...upperBound)
            .chartYAxis { AxisMarks(position: .leading) { value in AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)); AxisValueLabel { if let number = value.as(Double.self) { Text(number.formatted(.number.precision(.fractionLength(1)))) } } } }
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)); if range == .live { AxisValueLabel(format: .dateTime.hour().minute().second()) } else { AxisValueLabel(format: .dateTime.hour().minute()) } } }
            .chartOverlay { proxy in GeometryReader { geometry in Rectangle().fill(.clear).contentShape(Rectangle()).onContinuousHover { phase in switch phase { case .active(let location): if let plotFrame = proxy.plotFrame { let origin = geometry[plotFrame].origin; if let date: Date = proxy.value(atX: location.x - origin.x) { selected = visible.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) } } }; case .ended: selected = nil } } } }
            .frame(height: 165)
        }
    }
}

private struct MetricTile: View {
    let title: String, value: Double, unit: String, detail: String, icon: String, color: Color
    var unavailable = false
    var suffix = ""
    var action: (() -> Void)? = nil
    var body: some View { Button(action: action ?? {}) { VStack(alignment: .leading, spacing: 8) { HStack { Text(title).font(.caption).foregroundStyle(.secondary); Spacer(); Image(systemName: icon).foregroundStyle(color) }; Text(unavailable ? "—" : value.formatted(.number.precision(.fractionLength(1))) + unit).font(.system(size: 24, weight: .semibold, design: .rounded)); ProgressView(value: unavailable ? 0 : value, total: 100).tint(color); Text(detail + suffix).font(.caption).foregroundStyle(.secondary) }.frame(maxWidth: .infinity, alignment: .leading).padding(15).background(.background, in: RoundedRectangle(cornerRadius: 14)) }.buttonStyle(.plain).help(action == nil ? title : "Open \(title)") }
}

private struct DetailTile: View { let title: String, value: String, icon: String; var body: some View { VStack(alignment: .leading, spacing: 9) { Image(systemName: icon).foregroundStyle(.blue); Text(title).font(.caption).foregroundStyle(.secondary); Text(value).font(.title3.weight(.semibold)).monospacedDigit() }.frame(maxWidth: .infinity, alignment: .leading).padding(16).background(.background, in: RoundedRectangle(cornerRadius: 14)) } }
private struct NetworkInterfacePanel: View {
    let details: NetworkInterfaceDetails
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: details.isUp ? "checkmark.circle.fill" : "exclamationmark.circle.fill").foregroundStyle(details.isUp ? .green : .orange)
            VStack(alignment: .leading, spacing: 2) { Text(details.displayName).font(.subheadline.weight(.medium)); Text(details.ipv4Address ?? "No IPv4 address").font(.caption).foregroundStyle(.secondary) }
            Spacer()
            Text(details.statusDescription).font(.subheadline.weight(.medium)).foregroundStyle(details.isUp ? .green : .orange)
        }.padding(16).background(.background, in: RoundedRectangle(cornerRadius: 14))
    }
}
private struct ProcessPanel: View {
    let processes: [ProcessInfoRow]
    let requestQuit: (Int) -> Bool
    @State private var query = ""
    @State private var sortOrder = [KeyPathComparator(\ProcessInfoRow.cpu, order: .reverse)]
    @State private var selection = Set<ProcessInfoRow.ID>()
    @State private var showingQuitConfirmation = false
    @State private var actionMessage: String?
    @State private var inspection: ProcessInspection?

    private var visible: [ProcessInfoRow] {
        processes.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || String($0.pid).contains(query) }
            .sorted(using: sortOrder)
    }
    private var selectedProcess: ProcessInfoRow? { visible.first { selection.contains($0.id) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Processes", systemImage: "list.bullet.rectangle").font(.headline)
                Spacer()
                Text("\(visible.count) shown").font(.caption).foregroundStyle(.secondary)
            }
            TextField("Filter by process name or PID", text: $query)
                .textFieldStyle(.roundedBorder)
            Text("Energy Impact is a 0–100 score derived from each process’s measured energy use during the previous sample. Select a column header to sort; the table supports standard keyboard navigation.")
                .font(.caption)
                .foregroundStyle(.secondary)
            if let selectedProcess {
                HStack {
                    Label("Selected: \(selectedProcess.name) (PID \(selectedProcess.pid))", systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Quit…", role: .destructive) { showingQuitConfirmation = true }
                        .buttonStyle(.bordered)
                        .help("Request that the selected app quits")
                }
                if let inspection { ProcessInspectorPanel(inspection: inspection) }
            }
            if visible.isEmpty { Text("No processes match that filter.").font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 10) }
            else {
                Table(visible, selection: $selection, sortOrder: $sortOrder) {
                    TableColumn("Process", value: \.name) { process in Text(process.name).lineLimit(1) }
                    TableColumn("PID", value: \.pid) { process in Text("\(process.pid)").monospacedDigit() }.width(min: 72, ideal: 88)
                    TableColumn("CPU", value: \.cpu) { process in Text(process.cpu.formatted(.number.precision(.fractionLength(1))) + "%").monospacedDigit() }.width(min: 75, ideal: 90)
                    TableColumn("CPU time", value: \.cpuTime) { process in Text(formatCPUTime(process.cpuTime)).monospacedDigit() }.width(min: 94, ideal: 110)
                    TableColumn("Energy impact", value: \.energyImpactSort) { process in Text(process.energyImpact.map { $0.formatted(.number.precision(.fractionLength(1))) } ?? "—").monospacedDigit() }.width(min: 112, ideal: 125)
                    TableColumn("Memory", value: \.memory) { process in Text(process.memory.formatted(.byteCount(style: .memory))).monospacedDigit() }.width(min: 105, ideal: 125)
                }
                .focusable()
                .frame(minHeight: 420, idealHeight: 480, maxHeight: 540)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(.background, in: RoundedRectangle(cornerRadius: 14))
        .confirmationDialog("Quit \(selectedProcess?.name ?? "this app")?", isPresented: $showingQuitConfirmation, titleVisibility: .visible) {
            Button("Quit", role: .destructive) {
                guard let selectedProcess else { return }
                actionMessage = requestQuit(selectedProcess.pid) ? "Quit request sent to \(selectedProcess.name)." : "This process cannot be quit from Joe’s Mac Monitor."
            }
        } message: { Text("The app receives a normal quit request. System and background processes are not force-quit.") }
        .alert("Process action", isPresented: Binding(get: { actionMessage != nil }, set: { if !$0 { actionMessage = nil } })) { Button("OK", role: .cancel) {} } message: { Text(actionMessage ?? "") }
        .onChange(of: selection) { _, _ in inspection = selectedProcess.map { inspectProcess(pid: $0.pid) } }
    }
}
private struct ProcessInspectorPanel: View {
    let inspection: ProcessInspection
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Label("Process details", systemImage: "checkmark.seal") .font(.caption.weight(.medium))
            HStack { Text("Signature").foregroundStyle(.secondary); Spacer(); Text(inspection.signature.label) }
            HStack { Text("User").foregroundStyle(.secondary); Spacer(); Text(inspection.user ?? "Unavailable") }
            HStack { Text("Parent PID").foregroundStyle(.secondary); Spacer(); Text(inspection.parentPID.map(String.init) ?? "Unavailable") }
            if let path = inspection.executablePath { Text(path).font(.caption2.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
        }.font(.caption).padding(12).background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
    }
}
private struct StorageInsightsPanel: View {
    let entries: [StorageEntry]
    let totalBytes: Int64
    let hiddenCount: Int
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack { Label("Largest items", systemImage: "list.number").font(.headline); Spacer(); Text(totalBytes.formatted(.byteCount(style: .file)) + " in this folder").font(.caption).foregroundStyle(.secondary) }
            ForEach(entries) { entry in HStack { Image(systemName: entry.kind == .folder ? "folder.fill" : "doc.fill").foregroundStyle(entry.kind == .folder ? .blue : .secondary); Text(entry.name).lineLimit(1); Spacer(); Text(entry.size.formatted(.byteCount(style: .file))).monospacedDigit().foregroundStyle(.secondary) }.font(.subheadline) }
            if hiddenCount > 0 { Text("Plus \(hiddenCount) smaller items").font(.caption).foregroundStyle(.secondary) }
        }.padding(16).background(.background, in: RoundedRectangle(cornerRadius: 14))
    }
}
private struct FolderPanel: View {
    let folders: [FolderUsage]
    let rootName: String?
    let isAnalyzing: Bool
    let chooseFolder: () -> Void
    let drillInto: (FolderUsage) -> Void
    let goUp: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Folder analysis", systemImage: "folder").font(.headline)
                Spacer()
                if isAnalyzing { ProgressView().controlSize(.small); Text("Analysing…").font(.caption).foregroundStyle(.secondary) }
            }
            if folders.isEmpty {
                Text("No folders are scanned automatically.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text("Choose one folder when you want to inspect its immediate contents.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Choose a folder…", action: chooseFolder)
                    .buttonStyle(.bordered)
                    .padding(.top, 4)
                    .disabled(isAnalyzing)
            } else {
                if let rootName {
                    HStack { Text("Viewing \(rootName)").font(.caption).foregroundStyle(.secondary); Spacer(); Button("Up one level", action: goUp).buttonStyle(.borderless).font(.caption) }
                }
                ForEach(folders) { folder in
                    Button { drillInto(folder) } label: { HStack {
                        Image(systemName: "folder.fill").foregroundStyle(folder.color)
                        Text(folder.name)
                        Spacer()
                        Text(folder.size.formatted(.byteCount(style: .file)))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                        Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                    }.contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .help("Inspect \(folder.name)")
                    .font(.subheadline)
                    .padding(.vertical, 2)
                    .disabled(isAnalyzing)
                }
                Button("Choose another folder…", action: chooseFolder)
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .padding(.top, 4)
                    .disabled(isAnalyzing)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(.background, in: RoundedRectangle(cornerRadius: 14))
    }
}
private struct Reading: View { let title: String, value: String, icon: String; var body: some View { HStack { Label(title, systemImage: icon).foregroundStyle(.secondary); Spacer(); Text(value).fontWeight(.medium) }.padding(.vertical, 13).overlay(alignment: .bottom) { Divider() } } }
private struct SystemLink: View { let title: String, icon: String, url: String; var body: some View { Button { if let url = URL(string: url) { NSWorkspace.shared.open(url) } } label: { Label(title, systemImage: icon) }.buttonStyle(.bordered) } }

@MainActor
private final class MonitorStore: ObservableObject {
    @Published var snapshot = SystemSnapshot()
    @Published var cpuHistory: [TimeSample] = []
    @Published var networkHistory: [NetworkSample] = []
    @Published var cpuTemperatureHistory: [TimeSample] = []
    private var timer: AnyCancellable?
    private var lastNetwork: [String: NetworkCounter] = [:]
    private var lastCPU: CPUTicks?
    private var lastDate = Date()
    private var selectedFolderUsage: [FolderUsage] = []
    private var selectedStorageDrilldown: FolderDrilldown?
    private var selectedFolderURL: URL?
    private var isLoadingProcesses = false
    private var lastProcessRefresh = Date.distantPast
    private var hasNetworkBaseline = false
    private var isLoadingTemperature = false
    private var isLoadingFans = false
    private var lastTemperatureRefresh = Date.distantPast
    private var lastFanRefresh = Date.distantPast
    private var folderAnalysisTask: Task<Void, Never>?
    @Published var isAnalyzingFolder = false
    private var processEnergySamples: [Int: ProcessEnergySample] = [:]

    func start() { guard timer == nil else { return }; refresh(); timer = Timer.publish(every: 2, on: .main, in: .common).autoconnect().sink { [weak self] _ in self?.refresh() } }
    private func refresh() {
        let now = Date(); let counters = networkCounters(); let elapsed = max(now.timeIntervalSince(lastDate), 0.1)
        let hasCPUReading = lastCPU != nil
        let hasNetworkReading = hasNetworkBaseline
        let rates = hasNetworkBaseline ? networkRates(current: counters, previous: lastNetwork, elapsed: elapsed) : NetworkRates(received: 0, sent: 0)
        let down = rates.received; let up = rates.sent
        hasNetworkBaseline = true
        lastNetwork = counters; lastDate = now
        let currentCPU = cpuTicks(); let cpuUsage = cpuUsage(current: currentCPU, previous: lastCPU); lastCPU = currentCPU
        let storage = storageCapacity()
        var next = SystemSnapshot(); next.hasLoaded = true; next.cpuUsage = cpuUsage; next.totalMemory = ProcessInfo.processInfo.physicalMemory; next.usedMemory = usedMemory(); next.memoryFraction = Double(next.usedMemory) / Double(max(next.totalMemory, 1)); next.activeProcessors = ProcessInfo.processInfo.activeProcessorCount; next.cpuTemperatureMax = snapshot.cpuTemperatureMax; next.cpuTemperatureAverage = snapshot.cpuTemperatureAverage; next.fans = snapshot.fans; next.thermalState = thermalLabel(); next.isThermallyConstrained = thermalIsConstrained(); next.freeStorage = storage.available; next.storageUsedFraction = storage.usedFraction; next.downloadPerSecond = down; next.uploadPerSecond = up; next.networkInterfaces = counters.count; next.networkDetails = primaryNetworkDetails(); next.processes = snapshot.processes; next.folders = selectedFolderUsage; next.storageEntries = selectedStorageDrilldown?.entries ?? []; next.storageTotalBytes = selectedStorageDrilldown?.totalBytes ?? 0; next.hiddenStorageEntryCount = selectedStorageDrilldown?.hiddenEntryCount ?? 0; next.folderRootName = selectedFolderURL?.lastPathComponent; applyBattery(to: &next); snapshot = next
        if hasCPUReading { append(TimeSample(date: now, value: next.cpuUsage), to: &cpuHistory) }
        if hasNetworkReading { append(NetworkSample(date: now, received: Double(down) / 1_000_000, sent: Double(up) / 1_000_000), to: &networkHistory) }
        refreshProcessesIfNeeded()
        refreshCPUTemperatureIfNeeded()
        refreshFansIfNeeded()
    }

    private func append(_ sample: TimeSample, to history: inout [TimeSample]) { history.append(sample); let cutoff = Date().addingTimeInterval(-86_400); history.removeAll { $0.date < cutoff } }
    private func append(_ sample: NetworkSample, to history: inout [NetworkSample]) { history.append(sample); let cutoff = Date().addingTimeInterval(-86_400); history.removeAll { $0.date < cutoff } }
    private func refreshProcessesIfNeeded() {
        guard !isLoadingProcesses, Date().timeIntervalSince(lastProcessRefresh) >= 5 else { return }
        isLoadingProcesses = true
        lastProcessRefresh = Date()
        let previousEnergySamples = processEnergySamples
        Task.detached { [weak self] in
            let scan = runningProcesses(previousEnergySamples: previousEnergySamples)
            await MainActor.run {
                guard let self else { return }
                self.snapshot.processes = scan.processes
                self.processEnergySamples = scan.energySamples
                self.isLoadingProcesses = false
            }
        }
    }

    private func refreshCPUTemperatureIfNeeded() {
        guard !isLoadingTemperature, Date().timeIntervalSince(lastTemperatureRefresh) >= 4 else { return }
        isLoadingTemperature = true
        lastTemperatureRefresh = Date()
        Task.detached { [weak self] in
            let readings = cpuDieTemperatures()
            await MainActor.run {
                guard let self else { return }
                self.snapshot.cpuTemperatureMax = readings.max()
                self.snapshot.cpuTemperatureAverage = readings.isEmpty ? nil : readings.reduce(0, +) / Double(readings.count)
                if let maximum = self.snapshot.cpuTemperatureMax { self.append(TimeSample(date: Date(), value: maximum), to: &self.cpuTemperatureHistory) }
                self.isLoadingTemperature = false
            }
        }
    }

    private func refreshFansIfNeeded() {
        guard !isLoadingFans, Date().timeIntervalSince(lastFanRefresh) >= 4 else { return }
        isLoadingFans = true
        lastFanRefresh = Date()
        Task.detached { [weak self] in
            let fans = smcFanReadings()
            await MainActor.run {
                guard let self else { return }
                self.snapshot.fans = fans
                self.isLoadingFans = false
            }
        }
    }

    func requestQuit(_ pid: Int) -> Bool {
        guard pid != ProcessInfo.processInfo.processIdentifier,
              let application = NSRunningApplication(processIdentifier: pid_t(pid)),
              !application.isTerminated else { return false }
        let didRequestQuit = application.terminate()
        if didRequestQuit {
            lastProcessRefresh = .distantPast
            refreshProcessesIfNeeded()
        }
        return didRequestQuit
    }

    func chooseFolderForAnalysis() {
        let panel = NSOpenPanel()
        panel.title = "Choose a folder to analyze"
        panel.message = "Joe’s Mac Monitor reads only the folder you choose."
        panel.prompt = "Analyze folder"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let selectedURL = panel.url else { return }

        analyzeFolder(at: selectedURL)
    }

    func analyzeFolder(_ folder: FolderUsage) { analyzeFolder(at: folder.url) }
    func analyzeParentFolder() { guard let parent = selectedFolderURL?.deletingLastPathComponent(), parent.path != "/" else { return }; analyzeFolder(at: parent) }
    private func analyzeFolder(at url: URL) {
        folderAnalysisTask?.cancel()
        isAnalyzingFolder = true
        folderAnalysisTask = Task.detached { [weak self] in
            guard let drilldown = StorageInspector.inspect(root: url, shouldCancel: { Task.isCancelled }) else { return }
            guard !Task.isCancelled else { return }
            await MainActor.run {
                self?.selectedFolderURL = url
                self?.selectedStorageDrilldown = drilldown
                let colors: [Color] = [.purple, .blue, .mint, .orange, .pink, .teal]
                self?.selectedFolderUsage = drilldown.entries.enumerated().compactMap { index, entry in
                    guard entry.kind == .folder else { return nil }
                    return FolderUsage(name: entry.name, url: entry.url, size: entry.size, color: colors[index % colors.count])
                }
                self?.isAnalyzingFolder = false
                self?.refresh()
            }
        }
    }
}

#if false // Legacy implementations moved to MonitorModels.swift and SystemMetrics.swift.
private struct CPUTicks { let user: UInt32; let system: UInt32; let idle: UInt32; let nice: UInt32 }
private func cpuTicks() -> CPUTicks { var info = host_cpu_load_info_data_t(); var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size); let result = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count) } }; guard result == KERN_SUCCESS else { return CPUTicks(user: 0, system: 0, idle: 0, nice: 0) }; return CPUTicks(user: info.cpu_ticks.0, system: info.cpu_ticks.1, idle: info.cpu_ticks.2, nice: info.cpu_ticks.3) }
private func cpuUsage(current: CPUTicks, previous: CPUTicks?) -> Double { guard let previous else { return 0 }; let user = UInt64(current.user &- previous.user); let system = UInt64(current.system &- previous.system); let nice = UInt64(current.nice &- previous.nice); let idle = UInt64(current.idle &- previous.idle); let total = user + system + nice + idle; guard total > 0 else { return 0 }; return Double(user + system + nice) / Double(total) * 100 }
private func usedMemory() -> UInt64 { var pageSize: vm_size_t = 0; host_page_size(mach_host_self(), &pageSize); var stats = vm_statistics64_data_t(); var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size); let result = withUnsafeMutablePointer(to: &stats) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) } }; guard result == KERN_SUCCESS else { return 0 }; return UInt64(stats.active_count + stats.wire_count + stats.compressor_page_count) * UInt64(pageSize) }
private func freeStorage() -> Int64 { let values = try? FileManager.default.attributesOfFileSystem(forPath: "/"); return (values?[.systemFreeSize] as? NSNumber)?.int64Value ?? 0 }
private func storageUsedFraction(free: Int64) -> Double { let values = try? FileManager.default.attributesOfFileSystem(forPath: "/"); let total = (values?[.systemSize] as? NSNumber)?.int64Value ?? 1; return Double(total - free) / Double(total) }
private func childFolderUsage(at root: URL) -> [FolderUsage] { let colors: [Color] = [.purple, .blue, .mint, .orange, .pink, .teal]; let urls = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []; return urls.enumerated().compactMap { index, url in let values = try? url.resourceValues(forKeys: [.isDirectoryKey]); guard values?.isDirectory == true else { return nil }; let size = directorySize(url); return FolderUsage(name: url.lastPathComponent, url: url, size: size, color: colors[index % colors.count], fraction: 0) }.sorted { $0.size > $1.size }.prefix(6).map { $0 } }
private func directorySize(_ url: URL) -> Int64 { guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return 0 }; var size: Int64 = 0; for case let item as URL in enumerator { let values = try? item.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]); if values?.isRegularFile == true { size += Int64(values?.fileSize ?? 0) } }; return size }
private func thermalLabel() -> String { switch ProcessInfo.processInfo.thermalState { case .nominal: "No thermal pressure"; case .fair: "Elevated temperature"; case .serious: "Serious thermal pressure"; case .critical: "Critical thermal pressure"; @unknown default: "Thermal state unavailable" } }
private func thermalIsConstrained() -> Bool { switch ProcessInfo.processInfo.thermalState { case .serious, .critical: true; default: false } }
private struct NetworkCounter { let received: UInt64; let sent: UInt64 }
private struct NetworkRates { let received: Int64; let sent: Int64; static let zero = NetworkRates(received: 0, sent: 0) }
private func runningProcesses(previousEnergySamples: [Int: ProcessEnergySample]) -> ProcessScan {
    let task = Process()
    let output = Pipe()
    task.executableURL = URL(fileURLWithPath: "/bin/ps")
    task.arguments = ["-axo", "pid=,pcpu=,rss=,time=,comm="]
    task.standardOutput = output
    do { try task.run() } catch { return ProcessScan(processes: [], energySamples: previousEnergySamples) }
    let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    task.waitUntilExit()
    let now = Date()
    var nextEnergySamples: [Int: ProcessEnergySample] = [:]
    let processes = text.split(whereSeparator: \.isNewline).compactMap { line -> ProcessInfoRow? in
        let fields = line.split(maxSplits: 4, whereSeparator: \.isWhitespace)
        guard fields.count == 5, let pid = Int(fields[0]), let cpu = Double(fields[1]), let rssKB = Int64(fields[2]) else { return nil }
        let usage = processUsage(pid: pid)
        let cpuTime = usage.map { Double($0.userTime + $0.systemTime) / 1_000_000_000 } ?? parseCPUTime(String(fields[3]))
        var energyImpact: Double?
        if let energy = usage?.energyNanojoules {
            let current = ProcessEnergySample(nanojoules: energy, date: now)
            if let previous = previousEnergySamples[pid], energy >= previous.nanojoules {
                let joulesPerSecond = Double(energy - previous.nanojoules) / max(now.timeIntervalSince(previous.date), 0.1) / 1_000_000_000
                energyImpact = min(100, joulesPerSecond * 10)
            }
            nextEnergySamples[pid] = current
        }
        let path = String(fields[4])
        let name = URL(fileURLWithPath: path).lastPathComponent
        return ProcessInfoRow(pid: pid, name: name.isEmpty ? path : name, cpu: cpu, cpuTime: cpuTime, energyImpact: energyImpact, memory: rssKB * 1024)
    }
    return ProcessScan(processes: processes, energySamples: nextEnergySamples)
}
private struct ProcessUsage { let userTime: UInt64; let systemTime: UInt64; let energyNanojoules: UInt64 }
@_silgen_name("proc_pid_rusage") private func rawProcPIDRusage(_ pid: Int32, _ flavor: Int32, _ buffer: UnsafeMutableRawPointer) -> Int32
private func processUsage(pid: Int) -> ProcessUsage? {
    var info = rusage_info_v6()
    let result = withUnsafeMutablePointer(to: &info) { rawProcPIDRusage(Int32(pid), RUSAGE_INFO_V6, UnsafeMutableRawPointer($0)) }
    guard result == 0 else { return nil }
    return ProcessUsage(userTime: info.ri_user_time, systemTime: info.ri_system_time, energyNanojoules: info.ri_energy_nj)
}
private func parseCPUTime(_ value: String) -> TimeInterval {
    let parts = value.split(separator: ":").map(String.init)
    guard let seconds = Double(parts.last ?? "") else { return 0 }
    let minutes = parts.dropLast().last.flatMap(Double.init) ?? 0
    let hours = parts.count > 2 ? (Double(parts[0]) ?? 0) : 0
    return hours * 3_600 + minutes * 60 + seconds
}
private func formatCPUTime(_ seconds: TimeInterval) -> String {
    let total = max(0, Int(seconds.rounded(.down)))
    let hours = total / 3_600
    let minutes = (total % 3_600) / 60
    let remainingSeconds = total % 60
    return hours > 0 ? "\(hours):\(String(format: "%02d", minutes)):\(String(format: "%02d", remainingSeconds))" : "\(minutes):\(String(format: "%02d", remainingSeconds))"
}
private func smcFanReadings() -> [FanReading] {
    var current = Array(repeating: 0.0, count: 8)
    var maximum = Array(repeating: 0.0, count: 8)
    let capacity = current.count
    let count = current.withUnsafeMutableBufferPointer { currentBuffer in
        maximum.withUnsafeMutableBufferPointer { maximumBuffer in
            JMMReadFans(currentBuffer.baseAddress, maximumBuffer.baseAddress, Int32(capacity))
        }
    }
    guard count > 0 else { return [] }
    return (0..<min(Int(count), current.count)).compactMap { index in
        guard current[index] > 0, maximum[index] > 0 else { return nil }
        return FanReading(index: index, currentRPM: current[index], maximumRPM: maximum[index])
    }
}
private func primaryNetworkInterface() -> String? {
    guard let store = SCDynamicStoreCreate(nil, "Joe's Mac Monitor" as CFString, nil, nil), let values = SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4" as CFString) as? [String: Any] else { return nil }
    return values[kSCDynamicStorePropNetPrimaryInterface as String] as? String
}
private func networkCounters() -> [String: NetworkCounter] {
    let primary = primaryNetworkInterface()
    var addresses: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&addresses) == 0, let first = addresses else { return [:] }
    defer { freeifaddrs(addresses) }
    var result: [String: NetworkCounter] = [:]
    var cursor: UnsafeMutablePointer<ifaddrs>? = first
    while let item = cursor {
        let interface = item.pointee
        let name = String(cString: interface.ifa_name)
        let flags = Int32(interface.ifa_flags)
        let isFallbackPhysical = name.hasPrefix("en") || name.hasPrefix("eth") || name.hasPrefix("pdp_ip")
        if interface.ifa_addr?.pointee.sa_family == UInt8(AF_LINK), flags & IFF_LOOPBACK == 0, flags & IFF_UP != 0, (primary.map { name == $0 } ?? isFallbackPhysical), let data = interface.ifa_data?.assumingMemoryBound(to: if_data.self) {
            result[name] = NetworkCounter(received: UInt64(data.pointee.ifi_ibytes), sent: UInt64(data.pointee.ifi_obytes))
        }
        cursor = interface.ifa_next
    }
    return result
}
private func networkRates(current: [String: NetworkCounter], previous: [String: NetworkCounter], elapsed: TimeInterval) -> NetworkRates {
    let totals = current.reduce(into: (received: UInt64(0), sent: UInt64(0))) { result, item in
        guard let old = previous[item.key], item.value.received >= old.received, item.value.sent >= old.sent else { return }
        result.received += item.value.received - old.received
        result.sent += item.value.sent - old.sent
    }
    return NetworkRates(received: Int64(Double(totals.received) / elapsed), sent: Int64(Double(totals.sent) / elapsed))
}
private typealias IOHIDEventSystemClientRef = OpaquePointer
private typealias IOHIDServiceClientRef = OpaquePointer
private typealias IOHIDEventRef = OpaquePointer
@_silgen_name("IOHIDEventSystemClientCreate") private func IOHIDEventSystemClientCreate(_ allocator: CFAllocator?) -> IOHIDEventSystemClientRef?
@_silgen_name("IOHIDEventSystemClientSetMatching") private func IOHIDEventSystemClientSetMatching(_ client: IOHIDEventSystemClientRef, _ matching: CFDictionary) -> Int32
@_silgen_name("IOHIDEventSystemClientCopyServices") private func IOHIDEventSystemClientCopyServices(_ client: IOHIDEventSystemClientRef) -> Unmanaged<CFArray>?
@_silgen_name("IOHIDServiceClientCopyEvent") private func IOHIDServiceClientCopyEvent(_ service: IOHIDServiceClientRef, _ type: UInt32, _ options: Int32, _ timestamp: UInt64) -> IOHIDEventRef?
@_silgen_name("IOHIDEventGetFloatValue") private func IOHIDEventGetFloatValue(_ event: IOHIDEventRef, _ field: Int32) -> Double
@_silgen_name("IOHIDServiceClientCopyProperty") private func IOHIDServiceClientCopyProperty(_ service: IOHIDServiceClientRef, _ key: CFString) -> Unmanaged<CFTypeRef>?
private func releaseHIDObject(_ pointer: OpaquePointer) { Unmanaged<AnyObject>.fromOpaque(UnsafeRawPointer(pointer)).release() }
private func cpuDieTemperatures() -> [Double] {
    guard let client = IOHIDEventSystemClientCreate(kCFAllocatorDefault) else { return [] }
    defer { releaseHIDObject(client) }
    _ = IOHIDEventSystemClientSetMatching(client, ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5] as CFDictionary)
    guard let services = IOHIDEventSystemClientCopyServices(client)?.takeRetainedValue() else { return [] }
    let readings: [Double] = (0..<CFArrayGetCount(services)).compactMap { index in
        guard let pointer = CFArrayGetValueAtIndex(services, index) else { return nil }
        let service = OpaquePointer(pointer)
        let name = IOHIDServiceClientCopyProperty(service, "Product" as CFString)?.takeRetainedValue() as? String ?? ""
        guard name.localizedCaseInsensitiveContains("tdie"), let event = IOHIDServiceClientCopyEvent(service, 15, 0, 0) else { return nil }
        defer { releaseHIDObject(event) }
        let temperature = IOHIDEventGetFloatValue(event, 15 << 16)
        return (0...150).contains(temperature) ? temperature : nil
    }
    return readings
}
private func applyBattery(to snapshot: inout SystemSnapshot) { guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(), let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef], let source = sources.first, let details = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any] else { snapshot.batteryDetail = "No battery detected"; return }; let current = (details[kIOPSCurrentCapacityKey] as? NSNumber)?.doubleValue ?? 0; let max = (details[kIOPSMaxCapacityKey] as? NSNumber)?.doubleValue ?? 100; snapshot.batteryLevel = max > 0 ? current / max * 100 : 0; snapshot.powerSource = (details[kIOPSPowerSourceStateKey] as? String) ?? "Battery"; snapshot.batteryDetail = "\(snapshot.batteryLevel.formatted(.number.precision(.fractionLength(0))))% charged"; if let battery = smartBatteryDetails() { let design = battery.designCapacity; let maximum = battery.maximumCapacity; snapshot.batteryHealth = design > 0 && maximum > 0 ? min(100, maximum / design * 100) : nil; snapshot.batteryCycles = battery.cycleCount; snapshot.batteryTemperature = battery.temperature } }
private struct SmartBatteryDetails { let designCapacity: Double; let maximumCapacity: Double; let cycleCount: Int?; let temperature: Double? }
private func smartBatteryDetails() -> SmartBatteryDetails? { let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery")); guard service != IO_OBJECT_NULL else { return nil }; defer { IOObjectRelease(service) }; func number(_ key: String) -> Double? { (IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber)?.doubleValue }; let temperature = number("Temperature").map { $0 / 100 }; return SmartBatteryDetails(designCapacity: number("DesignCapacity") ?? 0, maximumCapacity: number("AppleRawMaxCapacity") ?? number("MaxCapacity") ?? 0, cycleCount: number("CycleCount").map(Int.init), temperature: temperature) }
#endif
