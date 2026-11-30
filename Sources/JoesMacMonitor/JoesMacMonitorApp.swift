import SwiftUI
import Charts
import Combine
import Darwin
import IOKit
import IOKit.ps
import AppKit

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
    @AppStorage("appearance") private var appearance: Appearance = .system

    var body: some View {
        NavigationSplitView {
            Sidebar(selection: $selection, snapshot: store.snapshot)
                .navigationSplitViewColumnWidth(min: 205, ideal: 220, max: 240)
        } detail: {
            ZStack(alignment: .topLeading) {
            Group {
                switch selection {
                case .overview: OverviewView(snapshot: store.snapshot, history: store.cpuHistory, range: $range, chooseFolder: store.chooseFolderForAnalysis, selectSection: { selection = $0 })
                case .cpu: CPUView(snapshot: store.snapshot, history: store.cpuHistory, range: $range)
                case .network: NetworkView(snapshot: store.snapshot, history: store.networkHistory, range: $range)
                case .power: PowerView(snapshot: store.snapshot, history: store.temperatureHistory, range: $range)
                case .storage: StorageView(snapshot: store.snapshot, chooseFolder: store.chooseFolderForAnalysis)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .padding(24)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .task { store.start() }
        .onAppear { store.start() }
        .preferredColorScheme(appearance.colorScheme)
        .toolbar {
            ToolbarItem {
                Menu {
                    Picker("Appearance", selection: $appearance) {
                        ForEach(Appearance.allCases) { option in
                            Label(option.title, systemImage: option.icon).tag(option)
                        }
                    }
                } label: {
                    Image(systemName: appearance.icon)
                }
                .help("Appearance")
            }
        }
    }
}

private enum MonitorSection: String, CaseIterable, Identifiable {
    case overview = "Overview", cpu = "CPU & Memory", network = "Network", power = "Power & Heat", storage = "Storage"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .overview: "rectangle.grid.2x2"
        case .cpu: "cpu"
        case .network: "antenna.radiowaves.left.and.right"
        case .power: "battery.75percent"
        case .storage: "internaldrive"
        }
    }
}

private enum TimeRange: String, CaseIterable, Identifiable {
    case live = "Live", hour = "1h", day = "24h"
    var id: String { rawValue }
    var interval: TimeInterval { switch self { case .live: 60; case .hour: 3_600; case .day: 86_400 } }
}

private enum Appearance: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: "Use macOS setting"
        case .light: "Light"
        case .dark: "Dark"
        }
    }
    var icon: String {
        switch self {
        case .system: "circle.lefthalf.filled"
        case .light: "sun.max"
        case .dark: "moon.stars"
        }
    }
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

private struct Sidebar: View {
    @Binding var selection: MonitorSection
    let snapshot: SystemSnapshot

    var body: some View {
        List(selection: $selection) {
            Section {
                ForEach([MonitorSection.overview, .cpu, .network]) { item in
                    Label(item.rawValue, systemImage: item.icon).tag(item)
                }
            }
            Section {
                ForEach([MonitorSection.power, .storage]) { item in
                    Label(item.rawValue, systemImage: item.icon).tag(item)
                }
            }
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
            Label(snapshot.isThermallyConstrained ? "Thermal attention needed" : "Everything is within normal range", systemImage: snapshot.isThermallyConstrained ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(snapshot.isThermallyConstrained ? .orange : .secondary)
                .padding(14)
        }
    }
}

private struct PageHeader: View {
    let title: String
    let subtitle: String
    let range: Binding<TimeRange>?

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 25, weight: .semibold, design: .rounded))
                Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            if let range {
                Picker("Time range", selection: range) {
                    ForEach(TimeRange.allCases) { value in Text(value.rawValue).tag(value) }
                }
                .pickerStyle(.segmented)
                .frame(width: 185)
            }
        }
    }
}

private struct OverviewView: View {
    let snapshot: SystemSnapshot
    let history: [TimeSample]
    @Binding var range: TimeRange
    let chooseFolder: () -> Void
    let selectSection: (MonitorSection) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            PageHeader(title: "Overview", subtitle: "MacBook Pro · live system activity", range: $range)
            ActivityField(history: history, cpu: snapshot.cpuUsage, memory: snapshot.memoryFraction, range: range)
            HStack(spacing: 12) {
                MetricTile(title: "CPU", value: snapshot.cpuUsage, unit: "%", detail: "\(snapshot.activeProcessors) active cores", icon: "cpu", color: .blue, action: { selectSection(.cpu) })
                MetricTile(title: "Battery health", value: snapshot.batteryHealth ?? 0, unit: "%", detail: snapshot.batteryDetail, icon: "battery.75percent", color: .orange, unavailable: snapshot.batteryHealth == nil, action: { selectSection(.power) })
                MetricTile(title: "Storage", value: snapshot.storageUsedFraction * 100, unit: "%", detail: snapshot.freeStorage.formatted(.byteCount(style: .file)), icon: "internaldrive", color: .purple, suffix: " free", action: { selectSection(.storage) })
            }
            HStack(alignment: .top, spacing: 12) {
                ProcessPanel(processes: snapshot.processes)
                FolderPanel(folders: snapshot.folders, chooseFolder: chooseFolder)
            }
        }
    }
}

private struct CPUView: View {
    let snapshot: SystemSnapshot
    let history: [TimeSample]
    @Binding var range: TimeRange
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            PageHeader(title: "CPU & Memory", subtitle: "Load, pressure, and available memory", range: $range)
            ActivityField(history: history, cpu: snapshot.cpuUsage, memory: snapshot.memoryFraction, range: range)
            HStack(spacing: 12) {
                DetailTile(title: "CPU in use", value: "\(snapshot.cpuUsage.formatted(.number.precision(.fractionLength(1))))%", icon: "cpu")
                DetailTile(title: "Memory used", value: "\(snapshot.usedMemory.formatted(.byteCount(style: .memory))) / \(snapshot.totalMemory.formatted(.byteCount(style: .memory)))", icon: "memorychip")
                DetailTile(title: "Memory pressure", value: "\((snapshot.memoryFraction * 100).formatted(.number.precision(.fractionLength(0))))%", icon: "server.rack")
            }
            ProcessPanel(processes: snapshot.processes)
        }
    }
}

private struct NetworkView: View {
    let snapshot: SystemSnapshot
    let history: [TimeSample]
    @Binding var range: TimeRange
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            PageHeader(title: "Network", subtitle: "Interface throughput and connectivity", range: $range)
            NetworkField(history: history, current: snapshot.downloadPerSecond, range: range)
            HStack(spacing: 12) {
                DetailTile(title: "Receiving", value: snapshot.downloadPerSecond.formatted(.byteCount(style: .file)) + "/s", icon: "arrow.down.circle")
                DetailTile(title: "Sending", value: snapshot.uploadPerSecond.formatted(.byteCount(style: .file)) + "/s", icon: "arrow.up.circle")
                DetailTile(title: "Interfaces", value: "\(snapshot.networkInterfaces)", icon: "network")
            }
            SystemLink(title: "Open Network settings", icon: "gearshape", url: "x-apple.systempreferences:com.apple.Network-Settings.extension")
        }
    }
}

private struct PowerView: View {
    let snapshot: SystemSnapshot
    let history: [TimeSample]
    @Binding var range: TimeRange
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            PageHeader(title: "Power & Heat", subtitle: "Battery condition and public thermal status", range: $range)
            HStack(spacing: 28) {
                Gauge(value: snapshot.batteryLevel / 100) {
                    Image(systemName: "battery.75percent")
                } currentValueLabel: {
                    Text(snapshot.batteryLevel.formatted(.number.precision(.fractionLength(0))) + "%")
                } minimumValueLabel: { Text("0") } maximumValueLabel: { Text("100") }
                .gaugeStyle(.accessoryCircularCapacity)
                .tint(.orange)
                .scaleEffect(2.1)
                .frame(width: 170, height: 170)
                VStack(spacing: 0) {
                    Reading(title: "Battery health", value: snapshot.batteryHealth.map { "\($0.formatted(.number.precision(.fractionLength(0))))%" } ?? "Unavailable", icon: "heart.text.square")
                    Reading(title: "Cycle count", value: snapshot.batteryCycles.map(String.init) ?? "Unavailable", icon: "arrow.triangle.2.circlepath")
                    Reading(title: "Battery temperature", value: snapshot.batteryTemperature.map { "\($0.formatted(.number.precision(.fractionLength(1)))) °C" } ?? "Unavailable", icon: "thermometer.variable")
                    Reading(title: "Thermal state", value: snapshot.thermalState, icon: "thermometer.medium")
                    Reading(title: "Power source", value: snapshot.powerSource, icon: "bolt.batteryblock")
                }
                .frame(maxWidth: 410)
            }
            TemperatureField(history: history, current: snapshot.batteryTemperature, range: range)
            Text("CPU, GPU and disk sensor temperatures are not available through macOS’s public APIs. Battery temperature is shown when your Mac reports it.")
                .font(.caption)
                .foregroundStyle(.secondary)
            SystemLink(title: "Open Battery settings", icon: "battery.100.bolt", url: "x-apple.systempreferences:com.apple.Battery-Settings.extension")
        }
    }
}

private struct StorageView: View {
    let snapshot: SystemSnapshot
    let chooseFolder: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            PageHeader(title: "Storage", subtitle: "A practical map of your disk", range: nil)
            VStack(alignment: .leading, spacing: 10) {
                HStack { Text("Macintosh HD").font(.headline); Spacer(); Text("\(snapshot.freeStorage.formatted(.byteCount(style: .file))) free").foregroundStyle(.secondary) }
                GeometryReader { proxy in
                    HStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 7)
                            .fill(.purple)
                            .frame(width: max(20, proxy.size.width * snapshot.storageUsedFraction))
                            .overlay(alignment: .bottomLeading) { Text("Used").font(.caption2).foregroundStyle(.white).padding(8) }
                        RoundedRectangle(cornerRadius: 7)
                            .fill(.mint.opacity(0.8))
                            .frame(width: max(20, proxy.size.width * (1 - snapshot.storageUsedFraction)))
                            .overlay(alignment: .bottomLeading) { Text("Free").font(.caption2).foregroundStyle(.white).padding(8) }
                    }
                }.frame(height: 130)
            }
            .padding(20)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14))
            FolderPanel(folders: snapshot.folders, chooseFolder: chooseFolder)
            SystemLink(title: "Open Storage Management", icon: "externaldrive", url: "x-apple.systempreferences:com.apple.settings.Storage")
        }
    }
}

private struct ActivityField: View {
    let history: [TimeSample]
    let cpu: Double
    let memory: Double
    let range: TimeRange
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack { VStack(alignment: .leading, spacing: 3) { Text("System activity").font(.headline); Text("CPU utilisation over the selected range").font(.caption).foregroundStyle(.secondary) }; Spacer(); Label(cpu > 80 ? "High load" : "No pressure", systemImage: cpu > 80 ? "exclamationmark.triangle.fill" : "checkmark.circle.fill").font(.caption).foregroundStyle(cpu > 80 ? .orange : .green) }
            TimelineChart(samples: history, range: range, title: "CPU utilisation", unit: "%", color: .blue, domain: 0...100)
        }
        .padding(19)
        .background(.background, in: RoundedRectangle(cornerRadius: 14))
    }
}

private struct NetworkField: View {
    let history: [TimeSample]
    let current: Int64
    let range: TimeRange
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack { VStack(alignment: .leading, spacing: 3) { Text("Network flow").font(.headline); Text("Incoming traffic over the selected range").font(.caption).foregroundStyle(.secondary) }; Spacer(); Text(current.formatted(.byteCount(style: .file)) + "/s").font(.headline).monospacedDigit() }
            TimelineChart(samples: history, range: range, title: "Incoming throughput", unit: "MB/s", color: .mint)
        }.padding(19).background(.background, in: RoundedRectangle(cornerRadius: 14))
    }
}

private struct TemperatureField: View {
    let history: [TimeSample]
    let current: Double?
    let range: TimeRange
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack { VStack(alignment: .leading, spacing: 3) { Text("Battery temperature").font(.headline); Text("Reported by the battery controller").font(.caption).foregroundStyle(.secondary) }; Spacer(); Text(current.map { "\($0.formatted(.number.precision(.fractionLength(1)))) °C" } ?? "Unavailable").font(.headline).monospacedDigit() }
            TimelineChart(samples: history, range: range, title: "Battery temperature", unit: "°C", color: .orange)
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
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)); AxisValueLabel(format: .dateTime.hour().minute()) } }
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    Rectangle().fill(.clear).contentShape(Rectangle()).onContinuousHover { phase in
                        switch phase {
                        case .active(let location):
                            let origin = geometry[proxy.plotAreaFrame].origin
                            if let date: Date = proxy.value(atX: location.x - origin.x) {
                                selected = visible.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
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

private struct MetricTile: View {
    let title: String, value: Double, unit: String, detail: String, icon: String, color: Color
    var unavailable = false
    var suffix = ""
    var action: (() -> Void)? = nil
    var body: some View { Button(action: action ?? {}) { VStack(alignment: .leading, spacing: 8) { HStack { Text(title).font(.caption).foregroundStyle(.secondary); Spacer(); Image(systemName: icon).foregroundStyle(color) }; Text(unavailable ? "—" : value.formatted(.number.precision(.fractionLength(1))) + unit).font(.system(size: 24, weight: .semibold, design: .rounded)); ProgressView(value: unavailable ? 0 : value, total: 100).tint(color); Text(detail + suffix).font(.caption).foregroundStyle(.secondary) }.frame(maxWidth: .infinity, alignment: .leading).padding(15).background(.background, in: RoundedRectangle(cornerRadius: 14)) }.buttonStyle(.plain).help(action == nil ? title : "Open \(title)") }
}

private struct DetailTile: View { let title: String, value: String, icon: String; var body: some View { VStack(alignment: .leading, spacing: 9) { Image(systemName: icon).foregroundStyle(.blue); Text(title).font(.caption).foregroundStyle(.secondary); Text(value).font(.title3.weight(.semibold)).monospacedDigit() }.frame(maxWidth: .infinity, alignment: .leading).padding(16).background(.background, in: RoundedRectangle(cornerRadius: 14)) } }
private struct ProcessPanel: View {
    let processes: [ProcessInfoRow]
    @State private var query = ""
    @State private var sort: ProcessSort = .cpu

    private var visible: [ProcessInfoRow] {
        let matches = processes.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || String($0.pid).contains(query) }
        return matches.sorted { sort == .cpu ? $0.cpu > $1.cpu : $0.memory > $1.memory }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Processes", systemImage: "list.bullet.rectangle").font(.headline)
                Spacer()
                Picker("Sort", selection: $sort) { Text("CPU").tag(ProcessSort.cpu); Text("Memory").tag(ProcessSort.memory) }.pickerStyle(.segmented).frame(width: 155)
            }
            TextField("Filter by process name or PID", text: $query)
                .textFieldStyle(.roundedBorder)
            HStack {
                Text("PROCESS"); Spacer(); Text("CPU").frame(width: 70, alignment: .trailing); Text("MEMORY").frame(width: 92, alignment: .trailing)
            }
            .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            Divider()
            ForEach(visible.prefix(8)) { process in
                HStack {
                    VStack(alignment: .leading, spacing: 1) { Text(process.name).lineLimit(1); Text("PID \(process.pid)").font(.caption2).foregroundStyle(.secondary) }
                    Spacer()
                    Text(process.cpu.formatted(.number.precision(.fractionLength(1))) + "%").frame(width: 70, alignment: .trailing).monospacedDigit()
                    Text(process.memory.formatted(.byteCount(style: .memory))).frame(width: 92, alignment: .trailing).monospacedDigit()
                }
                .font(.subheadline)
                .padding(.vertical, 3)
            }
            if visible.isEmpty { Text("No processes match that filter.").font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 10) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(.background, in: RoundedRectangle(cornerRadius: 14))
    }
}
private enum ProcessSort { case cpu, memory }
private struct FolderPanel: View {
    let folders: [FolderUsage]
    let chooseFolder: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Folder analysis", systemImage: "folder").font(.headline)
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
            } else {
                ForEach(folders) { folder in
                    HStack {
                        Image(systemName: "folder.fill").foregroundStyle(folder.color)
                        Text(folder.name)
                        Spacer()
                        Text(folder.size.formatted(.byteCount(style: .file)))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    .font(.subheadline)
                    .padding(.vertical, 2)
                }
                Button("Choose another folder…", action: chooseFolder)
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(.background, in: RoundedRectangle(cornerRadius: 14))
    }
}
private struct Reading: View { let title: String, value: String, icon: String; var body: some View { HStack { Label(title, systemImage: icon).foregroundStyle(.secondary); Spacer(); Text(value).fontWeight(.medium) }.padding(.vertical, 13).overlay(alignment: .bottom) { Divider() } } }
private struct SystemLink: View { let title: String, icon: String, url: String; var body: some View { Button { if let url = URL(string: url) { NSWorkspace.shared.open(url) } } label: { Label(title, systemImage: icon) }.buttonStyle(.bordered) } }

private func graphPoints(_ values: [Double], size: CGSize) -> [CGPoint] { values.enumerated().map { index, value in CGPoint(x: size.width * CGFloat(index) / CGFloat(max(values.count - 1, 1)), y: size.height * (1 - CGFloat(min(max(value, 0), 100) / 100))) } }

private struct FolderUsage: Identifiable { let name: String; let size: Int64; let color: Color; let fraction: CGFloat; var id: String { name } }
private struct TimeSample: Identifiable { let date: Date; let value: Double; var id: Date { date } }
private struct ProcessInfoRow: Identifiable { let pid: Int; let name: String; let cpu: Double; let memory: Int64; var id: Int { pid } }
private struct SystemSnapshot { var cpuUsage = 0.0; var memoryFraction = 0.0; var usedMemory: UInt64 = 0; var totalMemory: UInt64 = 0; var activeProcessors = 0; var batteryLevel = 0.0; var batteryHealth: Double?; var batteryCycles: Int?; var batteryTemperature: Double?; var batteryDetail = "Battery unavailable"; var powerSource = "Unavailable"; var thermalState = "Nominal"; var isThermallyConstrained = false; var freeStorage: Int64 = 0; var storageUsedFraction = 0.0; var downloadPerSecond: Int64 = 0; var uploadPerSecond: Int64 = 0; var networkInterfaces = 0; var processes: [ProcessInfoRow] = []; var folders: [FolderUsage] = [] }

@MainActor
private final class MonitorStore: ObservableObject {
    @Published var snapshot = SystemSnapshot()
    @Published var cpuHistory: [TimeSample] = []
    @Published var networkHistory: [TimeSample] = []
    @Published var temperatureHistory: [TimeSample] = []
    private var timer: AnyCancellable?
    private var lastNetwork = NetworkTotals.zero
    private var lastCPU: CPUTicks?
    private var lastDate = Date()
    private var selectedFolderUsage: [FolderUsage] = []
    private var isLoadingProcesses = false

    func start() { guard timer == nil else { return }; refresh(); timer = Timer.publish(every: 2, on: .main, in: .common).autoconnect().sink { [weak self] _ in self?.refresh() } }
    private func refresh() {
        let now = Date(); let totals = networkTotals(); let elapsed = max(now.timeIntervalSince(lastDate), 0.1)
        let down = max(0, Int64(Double(totals.received - lastNetwork.received) / elapsed)); let up = max(0, Int64(Double(totals.sent - lastNetwork.sent) / elapsed))
        lastNetwork = totals; lastDate = now
        let currentCPU = cpuTicks(); let cpuUsage = cpuUsage(current: currentCPU, previous: lastCPU); lastCPU = currentCPU
        var next = SystemSnapshot(); next.cpuUsage = cpuUsage; next.totalMemory = ProcessInfo.processInfo.physicalMemory; next.usedMemory = usedMemory(); next.memoryFraction = Double(next.usedMemory) / Double(max(next.totalMemory, 1)); next.activeProcessors = ProcessInfo.processInfo.activeProcessorCount; next.thermalState = thermalLabel(); next.isThermallyConstrained = thermalIsConstrained(); next.freeStorage = freeStorage(); next.storageUsedFraction = storageUsedFraction(free: next.freeStorage); next.downloadPerSecond = down; next.uploadPerSecond = up; next.networkInterfaces = totals.interfaces; next.processes = snapshot.processes; next.folders = selectedFolderUsage; applyBattery(to: &next); snapshot = next
        append(TimeSample(date: now, value: next.cpuUsage), to: &cpuHistory)
        append(TimeSample(date: now, value: Double(down) / 1_000_000), to: &networkHistory)
        if let temperature = next.batteryTemperature { append(TimeSample(date: now, value: temperature), to: &temperatureHistory) }
        refreshProcessesIfNeeded()
    }

    private func append(_ sample: TimeSample, to history: inout [TimeSample]) { history.append(sample); let cutoff = Date().addingTimeInterval(-86_400); history.removeAll { $0.date < cutoff } }
    private func refreshProcessesIfNeeded() {
        guard !isLoadingProcesses else { return }
        isLoadingProcesses = true
        Task.detached { [weak self] in
            let processes = runningProcesses()
            await MainActor.run {
                guard let self else { return }
                self.snapshot.processes = processes
                self.isLoadingProcesses = false
            }
        }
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

        Task.detached { [weak self] in
            let usage = childFolderUsage(at: selectedURL)
            await MainActor.run {
                self?.selectedFolderUsage = usage
                self?.refresh()
            }
        }
    }
}

private struct CPUTicks { let user: UInt32; let system: UInt32; let nice: UInt32; let idle: UInt32 }
private func cpuTicks() -> CPUTicks { var info = host_cpu_load_info_data_t(); var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size); let result = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count) } }; guard result == KERN_SUCCESS else { return CPUTicks(user: 0, system: 0, nice: 0, idle: 0) }; return CPUTicks(user: info.cpu_ticks.0, system: info.cpu_ticks.1, nice: info.cpu_ticks.2, idle: info.cpu_ticks.3) }
private func cpuUsage(current: CPUTicks, previous: CPUTicks?) -> Double { guard let previous else { return 0 }; let user = UInt64(current.user &- previous.user); let system = UInt64(current.system &- previous.system); let nice = UInt64(current.nice &- previous.nice); let idle = UInt64(current.idle &- previous.idle); let total = user + system + nice + idle; guard total > 0 else { return 0 }; return Double(user + system + nice) / Double(total) * 100 }
private func usedMemory() -> UInt64 { var pageSize: vm_size_t = 0; host_page_size(mach_host_self(), &pageSize); var stats = vm_statistics64_data_t(); var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size); let result = withUnsafeMutablePointer(to: &stats) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) } }; guard result == KERN_SUCCESS else { return 0 }; return UInt64(stats.active_count + stats.wire_count + stats.compressor_page_count) * UInt64(pageSize) }
private func freeStorage() -> Int64 { let values = try? FileManager.default.attributesOfFileSystem(forPath: "/"); return (values?[.systemFreeSize] as? NSNumber)?.int64Value ?? 0 }
private func storageUsedFraction(free: Int64) -> Double { let values = try? FileManager.default.attributesOfFileSystem(forPath: "/"); let total = (values?[.systemSize] as? NSNumber)?.int64Value ?? 1; return Double(total - free) / Double(total) }
private func childFolderUsage(at root: URL) -> [FolderUsage] { let colors: [Color] = [.purple, .blue, .mint, .orange, .pink, .teal]; let urls = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []; return urls.enumerated().compactMap { index, url in let values = try? url.resourceValues(forKeys: [.isDirectoryKey]); guard values?.isDirectory == true else { return nil }; let size = directorySize(url); return FolderUsage(name: url.lastPathComponent, size: size, color: colors[index % colors.count], fraction: 0) }.sorted { $0.size > $1.size }.prefix(6).map { $0 } }
private func directorySize(_ url: URL) -> Int64 { guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return 0 }; var size: Int64 = 0; for case let item as URL in enumerator { let values = try? item.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]); if values?.isRegularFile == true { size += Int64(values?.fileSize ?? 0) } }; return size }
private func thermalLabel() -> String { switch ProcessInfo.processInfo.thermalState { case .nominal: "Nominal"; case .fair: "Fair"; case .serious: "Serious"; case .critical: "Critical"; @unknown default: "Unknown" } }
private func thermalIsConstrained() -> Bool { switch ProcessInfo.processInfo.thermalState { case .serious, .critical: true; default: false } }
private struct NetworkTotals { var received: UInt64; var sent: UInt64; var interfaces: Int; static let zero = NetworkTotals(received: 0, sent: 0, interfaces: 0) }
private func runningProcesses() -> [ProcessInfoRow] {
    let task = Process()
    let output = Pipe()
    task.executableURL = URL(fileURLWithPath: "/bin/ps")
    task.arguments = ["-axo", "pid=,pcpu=,rss=,comm="]
    task.standardOutput = output
    do { try task.run() } catch { return [] }
    let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    task.waitUntilExit()
    return text.split(whereSeparator: \.isNewline).compactMap { line in
        let fields = line.split(maxSplits: 3, whereSeparator: \.isWhitespace)
        guard fields.count == 4, let pid = Int(fields[0]), let cpu = Double(fields[1]), let rssKB = Int64(fields[2]) else { return nil }
        let path = String(fields[3])
        let name = URL(fileURLWithPath: path).lastPathComponent
        return ProcessInfoRow(pid: pid, name: name.isEmpty ? path : name, cpu: cpu, memory: rssKB * 1024)
    }
}
private func networkTotals() -> NetworkTotals { var addresses: UnsafeMutablePointer<ifaddrs>?; guard getifaddrs(&addresses) == 0, let first = addresses else { return .zero }; defer { freeifaddrs(addresses) }; var received: UInt64 = 0, sent: UInt64 = 0, interfaces = 0; var cursor: UnsafeMutablePointer<ifaddrs>? = first; while let item = cursor { let interface = item.pointee; let flags = Int32(interface.ifa_flags); if flags & IFF_LOOPBACK == 0, flags & IFF_UP != 0, let data = interface.ifa_data?.assumingMemoryBound(to: if_data.self) { received += UInt64(data.pointee.ifi_ibytes); sent += UInt64(data.pointee.ifi_obytes); interfaces += 1 }; cursor = interface.ifa_next }; return NetworkTotals(received: received, sent: sent, interfaces: interfaces) }
private func applyBattery(to snapshot: inout SystemSnapshot) { guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(), let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef], let source = sources.first, let details = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any] else { snapshot.batteryDetail = "No battery detected"; return }; let current = (details[kIOPSCurrentCapacityKey] as? NSNumber)?.doubleValue ?? 0; let max = (details[kIOPSMaxCapacityKey] as? NSNumber)?.doubleValue ?? 100; snapshot.batteryLevel = max > 0 ? current / max * 100 : 0; snapshot.powerSource = (details[kIOPSPowerSourceStateKey] as? String) ?? "Battery"; snapshot.batteryDetail = "\(snapshot.batteryLevel.formatted(.number.precision(.fractionLength(0))))% charged"; if let battery = smartBatteryDetails() { let design = battery.designCapacity; let maximum = battery.maximumCapacity; snapshot.batteryHealth = design > 0 && maximum > 0 ? min(100, maximum / design * 100) : nil; snapshot.batteryCycles = battery.cycleCount; snapshot.batteryTemperature = battery.temperature } }
private struct SmartBatteryDetails { let designCapacity: Double; let maximumCapacity: Double; let cycleCount: Int?; let temperature: Double? }
private func smartBatteryDetails() -> SmartBatteryDetails? { let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery")); guard service != IO_OBJECT_NULL else { return nil }; defer { IOObjectRelease(service) }; func number(_ key: String) -> Double? { (IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber)?.doubleValue }; let temperature = number("Temperature").map { $0 / 100 }; return SmartBatteryDetails(designCapacity: number("DesignCapacity") ?? 0, maximumCapacity: number("AppleRawMaxCapacity") ?? number("MaxCapacity") ?? 0, cycleCount: number("CycleCount").map(Int.init), temperature: temperature) }
