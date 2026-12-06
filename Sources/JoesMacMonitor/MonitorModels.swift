import Foundation
import SwiftUI

// MARK: - Health language

enum HealthTone: Int, Comparable, Sendable {
    case okay, watch, elevated, urgent

    static func < (lhs: HealthTone, rhs: HealthTone) -> Bool { lhs.rawValue < rhs.rawValue }

    var color: Color {
        switch self {
        case .okay: .green
        case .watch: .yellow
        case .elevated: .orange
        case .urgent: .red
        }
    }

    static func highIsWorse(_ value: Double, watch: Double, elevated: Double, urgent: Double) -> HealthTone {
        if value >= urgent { return .urgent }
        if value >= elevated { return .elevated }
        if value >= watch { return .watch }
        return .okay
    }

    static func lowIsWorse(_ value: Double, watch: Double, elevated: Double, urgent: Double) -> HealthTone {
        if value <= urgent { return .urgent }
        if value <= elevated { return .elevated }
        if value <= watch { return .watch }
        return .okay
    }
}

// MARK: - Navigation

enum MonitorSection: String, CaseIterable, Identifiable {
    case overview = "Overview", cpu = "CPU & Memory", processes = "Processes", network = "Network", power = "Power", thermal = "Thermals", storage = "Storage"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .overview: "rectangle.grid.2x2"
        case .cpu: "cpu"
        case .processes: "list.bullet.rectangle"
        case .network: "antenna.radiowaves.left.and.right"
        case .power: "battery.75percent"
        case .thermal: "thermometer.medium"
        case .storage: "internaldrive"
        }
    }
}

enum TimeRange: String, CaseIterable, Identifiable {
    case live = "Live", hour = "1h", day = "24h"

    var id: String { rawValue }

    var interval: TimeInterval {
        switch self {
        case .live: 60
        case .hour: 3_600
        case .day: 86_400
        }
    }

    /// Width of the averaging bucket used when charting this range. Live charts every sample.
    var bucket: TimeInterval? {
        switch self {
        case .live: nil
        case .hour: 30
        case .day: 300
        }
    }
}

// MARK: - Thermal and power state

enum ThermalPressure: Equatable, Sendable {
    case nominal, fair, serious, critical, unknown

    init(_ state: ProcessInfo.ThermalState) {
        switch state {
        case .nominal: self = .nominal
        case .fair: self = .fair
        case .serious: self = .serious
        case .critical: self = .critical
        @unknown default: self = .unknown
        }
    }

    var label: String {
        switch self {
        case .nominal: "No thermal pressure"
        case .fair: "Elevated temperature"
        case .serious: "Serious thermal pressure"
        case .critical: "Critical thermal pressure"
        case .unknown: "Thermal state unavailable"
        }
    }

    /// macOS reduces performance in these states.
    var isConstrained: Bool { self == .serious || self == .critical }

    var tone: HealthTone {
        switch self {
        case .nominal, .unknown: .okay
        case .fair: .watch
        case .serious: .elevated
        case .critical: .urgent
        }
    }
}

enum PowerSource: Equatable, Sendable {
    case battery, adapter, unknown

    var label: String {
        switch self {
        case .battery: "Battery"
        case .adapter: "Power adapter"
        case .unknown: "Unavailable"
        }
    }
}

struct BatteryReading: Equatable, Sendable {
    var level: Double
    var source: PowerSource
    var isCharging: Bool
    var isCharged: Bool
    var minutesToFull: Int?
    var minutesToEmpty: Int?
    var health: Double?
    var cycles: Int?
    var temperature: Double?
    /// Measured SMC amperage × voltage while charging.
    var chargeRateWatts: Double?
    /// Measured SMC amperage × voltage while running on battery.
    var dischargeRateWatts: Double?

    var isDischarging: Bool { source == .battery && !isCharging }

    var symbolName: String {
        if isCharging { return "battery.100percent.bolt" }
        switch level {
        case ..<13: return "battery.0percent"
        case ..<38: return "battery.25percent"
        case ..<63: return "battery.50percent"
        case ..<88: return "battery.75percent"
        default: return "battery.100percent"
        }
    }

    var stateDescription: String {
        if isCharging { return "Charging" }
        if source == .adapter { return isCharged ? "Charged" : "Plugged in, not charging" }
        return "On battery"
    }

    var timeTitle: String {
        if isCharging { return "Time to full" }
        return source == .battery ? "Time to empty" : "Time remaining"
    }

    var timeValue: String {
        if isCharging { return minutesToFull.map(formatDuration(minutes:)) ?? "Estimating…" }
        if source == .battery { return minutesToEmpty.map(formatDuration(minutes:)) ?? "Estimating…" }
        return isCharged ? "Fully charged" : "Not charging"
    }
}

// MARK: - Samples

struct StorageCapacity: Equatable, Sendable {
    let volumeName: String
    let totalBytes: Int64
    let availableBytes: Int64

    var usedBytes: Int64 { max(0, totalBytes - availableBytes) }
    var usedFraction: Double { totalBytes > 0 ? min(1, max(0, Double(usedBytes) / Double(totalBytes))) : 0 }
}

struct NetworkThroughput: Equatable, Sendable {
    let receivedPerSecond: Int64
    let sentPerSecond: Int64
}

struct FanReading: Identifiable, Equatable, Sendable {
    let index: Int
    let currentRPM: Double
    let maximumRPM: Double
    var id: Int { index }
    var name: String { "Fan \(index + 1)" }
    var percent: Double { min(100, currentRPM / max(maximumRPM, 1) * 100) }
}

struct ProcessInfoRow: Identifiable, Equatable, Sendable {
    let pid: Int
    let name: String
    let cpu: Double
    let cpuTime: TimeInterval
    let energyImpact: Double?
    let memory: Int64
    /// Absolute executable path from `ps`; nil when `ps` reports only a name.
    var executablePath: String? = nil
    /// Bytes/s over the last sample. Nil on the first sample and for other users' processes.
    var diskReadPerSecond: Int64? = nil
    var diskWritePerSecond: Int64? = nil
    var energyImpactSort: Double { energyImpact ?? -1 }
    var id: Int { pid }
}

struct SystemSnapshot {
    var hasLoaded = false
    /// Average utilisation across active cores, 0–100. Nil until two CPU tick samples exist.
    var cpuUsage: Double?
    var usedMemory: UInt64 = 0
    var totalMemory: UInt64 = 0
    /// Pressure, breakdown, and swap; each member is nil until measured.
    var memoryDetails = MemoryDetails()
    /// Nil when no IOAccelerator reports utilisation.
    var gpu: GPUUtilization?
    var activeProcessors = 0
    var cpuTemperatureMax: Double?
    var cpuTemperatureAverage: Double?
    var fans: [FanReading] = []
    /// Nil when the Mac has no battery.
    var battery: BatteryReading?
    var thermalPressure: ThermalPressure = .nominal
    var storage: StorageCapacity?
    /// Nil until a network baseline exists.
    var network: NetworkThroughput?
    var sessionBytesReceived: UInt64 = 0
    var sessionBytesSent: UInt64 = 0
    var networkDetails: NetworkInterfaceDetails?
    var processes: [ProcessInfoRow] = []
    var processesUpdated: Date?

    var memoryFraction: Double { totalMemory > 0 ? Double(usedMemory) / Double(totalMemory) : 0 }

    var fanLoad: Double? {
        guard !fans.isEmpty else { return nil }
        return fans.map(\.percent).reduce(0, +) / Double(fans.count)
    }
}
