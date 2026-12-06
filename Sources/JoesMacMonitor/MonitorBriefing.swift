import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

@MainActor
final class MonitorBriefing: ObservableObject {
    @Published private(set) var text = "Reading your Mac…"
    @Published private(set) var source = "Local analysis"
    @Published private(set) var isGenerating = false
    private var lastGenerated = Date.distantPast
    private static let minimumInterval: TimeInterval = 45

    func refresh(for snapshot: SystemSnapshot, health: SystemHealth) {
        guard snapshot.hasLoaded, snapshot.cpuUsage != nil, !isGenerating,
              Date().timeIntervalSince(lastGenerated) > Self.minimumInterval else { return }
        lastGenerated = Date()
        let fallback = localBriefing(snapshot, health: health)

        #if canImport(FoundationModels)
        if #available(macOS 26.0, *), SystemLanguageModel.default.isAvailable {
            isGenerating = true
            let context = briefingContext(snapshot, health: health)
            Task { [weak self] in
                do {
                    let session = LanguageModelSession(instructions: briefingInstructions)
                    let response = try await session.respond(to: context)
                    self?.text = response.content
                    self?.source = "On-device Apple Intelligence"
                } catch {
                    self?.text = fallback
                    self?.source = "Local analysis"
                }
                self?.isGenerating = false
            }
            return
        }
        #endif
        text = fallback
        source = "Local analysis"
    }
}

let briefingInstructions = """
You summarise Mac telemetry for the person who owns the Mac. Write at most two plain sentences and call the computer "your Mac". \
Use only facts in the telemetry. "Memory in use" is memory that is occupied, not free. \
Mention a concern only if the telemetry lists one under "Needs attention"; never invent causes, processes, temperatures, or advice.
"""

/// Unambiguous, labelled telemetry for the on-device model.
func briefingContext(_ snapshot: SystemSnapshot, health: SystemHealth) -> String {
    var lines: [String] = []
    if let cpu = snapshot.cpuUsage {
        lines.append("CPU load: \(formatPercent(cpu, digits: 0)) average across \(snapshot.activeProcessors) cores.")
    }
    lines.append("Memory in use: \(formatMemory(snapshot.usedMemory)) of \(formatMemory(snapshot.totalMemory)) installed (\(formatPercent(snapshot.memoryFraction * 100, digits: 0)) in use).")
    if let pressure = snapshot.memoryDetails.pressure {
        lines.append("Memory pressure: \(pressure.label.lowercased()).")
    }
    if let gpu = snapshot.gpu {
        lines.append("GPU load: \(formatPercent(gpu.device, digits: 0)).")
    }
    if let network = snapshot.network {
        lines.append("Network: receiving \(formatRate(network.receivedPerSecond)), sending \(formatRate(network.sentPerSecond)).")
    }
    if let storage = snapshot.storage {
        lines.append("Free space on \(storage.volumeName): \(formatBytes(storage.availableBytes)) of \(formatBytes(storage.totalBytes)).")
    }
    lines.append("Thermal pressure: \(snapshot.thermalPressure.label).")
    if let temperature = snapshot.cpuTemperatureMax {
        lines.append("Hottest CPU sensor: \(formatTemperature(temperature)).")
    }
    if let battery = snapshot.battery {
        lines.append("Battery: \(formatPercent(battery.level, digits: 0)), \(battery.stateDescription.lowercased()).")
    }
    lines.append(health.findings.isEmpty
        ? "Needs attention: nothing."
        : "Needs attention: " + health.findings.map(\.summary).joined(separator: "; ") + ".")
    return lines.joined(separator: "\n")
}

func localBriefing(_ snapshot: SystemSnapshot, health: SystemHealth) -> String {
    guard let worst = health.findings.first else {
        return "Your Mac is operating normally. CPU, memory, storage, power, and thermal state are within the current thresholds."
    }
    switch worst.metric {
    case .thermal where snapshot.thermalPressure.isConstrained:
        return "Thermal pressure is limiting performance. Reduce sustained workload or improve airflow before continuing intensive work."
    case .cpu:
        return "\(worst.summary). Open Processes to see which process is using it."
    case .memory:
        return "\(worst.summary). Open Processes and sort by Memory to find the largest process."
    case .storage:
        return "\(worst.summary). \(snapshot.storage.map { formatBytes($0.availableBytes) } ?? unavailableValue) is available for apps and files."
    default:
        return "\(worst.summary)."
    }
}
