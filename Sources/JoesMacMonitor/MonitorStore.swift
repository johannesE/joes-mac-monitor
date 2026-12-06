import AppKit
import Combine
import Foundation

@MainActor
final class MonitorStore: ObservableObject {
    @Published private(set) var snapshot = SystemSnapshot()
    @Published private(set) var health = SystemHealth(findings: [])
    @Published private(set) var cpuHistory = MetricHistory<TimeSample>()
    @Published private(set) var gpuHistory = MetricHistory<TimeSample>()
    @Published private(set) var memoryHistory = MetricHistory<TimeSample>()
    @Published private(set) var networkHistory = MetricHistory<NetworkSample>()
    @Published private(set) var cpuTemperatureHistory = MetricHistory<TimeSample>()
    @Published private(set) var folderDrilldown: FolderDrilldown?
    @Published private(set) var isAnalyzingFolder = false
    @Published var folderError: String?

    /// Owned here, not by OverviewView, so its throttle survives navigation.
    let briefing = MonitorBriefing()

    private var timer: AnyCancellable?
    private var cpuSampler = CPUSampler()
    private var networkSampler = NetworkSampler()
    private var processSamples: [Int: ProcessSample] = [:]
    private var lastProcessRefresh = Date.distantPast
    private var lastSensorRefresh = Date.distantPast
    private var isLoadingProcesses = false
    private var isLoadingSensors = false
    private var folderAnalysisTask: Task<Void, Never>?
    /// The folder the user picked. Drilldown never climbs above it (privacy boundary).
    private var chosenFolderRoot: URL?
    private let historyFile = HistoryArchiveFile.standard()
    private var lastHistorySave = Date()
    private var terminationObserver: AnyCancellable?

    private static let refreshInterval: TimeInterval = 2
    private static let processInterval: TimeInterval = 5
    private static let sensorInterval: TimeInterval = 4
    private static let historySaveInterval: TimeInterval = 300

    /// Called once at app launch; the window and the menu bar item share this store and timer.
    func start() {
        guard timer == nil else { return }
        restoreHistory()
        refresh()
        timer = Timer.publish(every: Self.refreshInterval, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in self?.refresh() }
        // AppKit posts this on the main thread and waits for observers, so the save completes before exit.
        terminationObserver = NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.saveHistory() } }
    }

    // MARK: History persistence

    private func restoreHistory() {
        guard let archive = historyFile?.load() else { return }
        cpuHistory.restore(archive.cpu)
        networkHistory.restore(archive.network)
        cpuTemperatureHistory.restore(archive.cpuTemperature)
        if let memory = archive.memory { memoryHistory.restore(memory) }
        if let gpu = archive.gpu { gpuHistory.restore(gpu) }
    }

    private func saveHistoryIfNeeded(now: Date) {
        guard now.timeIntervalSince(lastHistorySave) >= Self.historySaveInterval else { return }
        saveHistory()
    }

    /// Failures are ignored: history is a convenience and the next save retries.
    private func saveHistory() {
        lastHistorySave = Date()
        guard let historyFile else { return }
        let archive = HistoryArchive(
            cpu: cpuHistory,
            network: networkHistory,
            cpuTemperature: cpuTemperatureHistory,
            memory: memoryHistory,
            gpu: gpuHistory
        )
        try? historyFile.save(archive)
    }

    // MARK: Sampling

    private func refresh() {
        let now = Date()
        var next = snapshot
        next.hasLoaded = true
        next.cpuUsage = cpuSampler.sample()
        next.totalMemory = ProcessInfo.processInfo.physicalMemory
        next.usedMemory = usedMemory()
        next.memoryDetails = readMemoryDetails()
        next.gpu = readGPUUtilization()
        next.activeProcessors = ProcessInfo.processInfo.activeProcessorCount
        next.thermalPressure = ThermalPressure(ProcessInfo.processInfo.thermalState)
        next.storage = startupVolumeCapacity()
        next.battery = readBattery()

        let primaryInterface = primaryNetworkInterface()
        next.networkDetails = primaryNetworkDetails(name: primaryInterface)
        if let rates = networkSampler.sample(primary: primaryInterface, at: now) {
            next.network = NetworkThroughput(receivedPerSecond: rates.received, sentPerSecond: rates.sent)
            next.sessionBytesReceived += UInt64(max(0, Double(rates.received) * Self.refreshInterval))
            next.sessionBytesSent += UInt64(max(0, Double(rates.sent) * Self.refreshInterval))
            networkHistory.append(NetworkSample(date: now, received: Double(rates.received) / 1_000_000, sent: Double(rates.sent) / 1_000_000))
        }
        if let cpu = next.cpuUsage { cpuHistory.append(TimeSample(date: now, value: cpu)) }
        if let gpu = next.gpu { gpuHistory.append(TimeSample(date: now, value: gpu.device)) }
        if next.totalMemory > 0 { memoryHistory.append(TimeSample(date: now, value: next.memoryFraction * 100)) }

        snapshot = next
        health = SystemHealth.assess(next)
        refreshProcessesIfNeeded(now: now)
        refreshSensorsIfNeeded(now: now)
        saveHistoryIfNeeded(now: now)
    }

    private func refreshProcessesIfNeeded(now: Date) {
        guard !isLoadingProcesses, now.timeIntervalSince(lastProcessRefresh) >= Self.processInterval else { return }
        isLoadingProcesses = true
        lastProcessRefresh = now
        let previous = processSamples
        Task.detached { [weak self] in
            let scan = runningProcesses(previousSamples: previous)
            await MainActor.run {
                guard let self else { return }
                // Keep the last good list if ps could not run.
                if let scan {
                    self.snapshot.processes = scan.processes
                    self.snapshot.processesUpdated = Date()
                    self.processSamples = scan.samples
                }
                self.isLoadingProcesses = false
            }
        }
    }

    private func refreshSensorsIfNeeded(now: Date) {
        guard !isLoadingSensors, now.timeIntervalSince(lastSensorRefresh) >= Self.sensorInterval else { return }
        isLoadingSensors = true
        lastSensorRefresh = now
        Task.detached { [weak self] in
            let temperatures = cpuDieTemperatures()
            let fans = smcFanReadings()
            await MainActor.run {
                guard let self else { return }
                self.snapshot.cpuTemperatureMax = temperatures.max()
                self.snapshot.cpuTemperatureAverage = temperatures.isEmpty ? nil : temperatures.reduce(0, +) / Double(temperatures.count)
                self.snapshot.fans = fans
                if let hottest = temperatures.max() {
                    self.cpuTemperatureHistory.append(TimeSample(date: Date(), value: hottest))
                }
                self.isLoadingSensors = false
            }
        }
    }

    // MARK: Process actions

    /// Only regular apps can be asked to quit; never the monitor itself.
    func canRequestQuit(_ pid: Int) -> Bool {
        guard pid != Int(ProcessInfo.processInfo.processIdentifier),
              let application = NSRunningApplication(processIdentifier: pid_t(pid)) else { return false }
        return !application.isTerminated && application.activationPolicy != .prohibited
    }

    /// Sends a normal quit request (`terminate`, never `forceTerminate`).
    func requestQuit(_ pid: Int) -> Bool {
        guard canRequestQuit(pid), let application = NSRunningApplication(processIdentifier: pid_t(pid)) else { return false }
        let didRequestQuit = application.terminate()
        if didRequestQuit {
            lastProcessRefresh = .distantPast
            refreshProcessesIfNeeded(now: Date())
        }
        return didRequestQuit
    }

    // MARK: Folder analysis

    func chooseFolderForAnalysis() {
        let panel = NSOpenPanel()
        panel.title = "Choose a folder to analyze"
        panel.message = "Joe’s Mac Monitor reads only the folder you choose."
        panel.prompt = "Analyze folder"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        chosenFolderRoot = url.standardizedFileURL
        analyzeFolder(at: url)
    }

    func analyzeFolder(_ entry: StorageEntry) {
        guard entry.kind == .folder else { return }
        analyzeFolder(at: entry.url)
    }

    var canAnalyzeParentFolder: Bool {
        guard let current = folderDrilldown?.root.standardizedFileURL, let chosenFolderRoot else { return false }
        return isStrictDescendant(current, of: chosenFolderRoot)
    }

    func analyzeParentFolder() {
        guard canAnalyzeParentFolder, let current = folderDrilldown?.root else { return }
        analyzeFolder(at: current.deletingLastPathComponent())
    }

    private func analyzeFolder(at url: URL) {
        folderAnalysisTask?.cancel()
        isAnalyzingFolder = true
        folderError = nil
        folderAnalysisTask = Task.detached { [weak self] in
            let drilldown = StorageInspector.inspect(root: url, shouldCancel: { Task.isCancelled })
            // A cancelled scan's result is discarded; the newer scan owns the analysing state.
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self else { return }
                if let drilldown {
                    self.folderDrilldown = drilldown
                } else {
                    self.folderError = "“\(url.lastPathComponent)” could not be read."
                }
                self.isAnalyzingFolder = false
            }
        }
    }
}
