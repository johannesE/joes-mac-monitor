import Foundation
import SwiftUI

enum HealthTone: Int, Comparable {
    case okay, watch, elevated, urgent
    static func < (lhs: HealthTone, rhs: HealthTone) -> Bool { lhs.rawValue < rhs.rawValue }
    var color: Color { switch self { case .okay: .green; case .watch: .yellow; case .elevated: .orange; case .urgent: .red } }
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

enum MonitorSection: String, CaseIterable, Identifiable {
    case overview = "Overview", cpu = "CPU & Memory", network = "Network", power = "Power", thermal = "Thermals", storage = "Storage"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .overview: "rectangle.grid.2x2"
        case .cpu: "cpu"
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
    var interval: TimeInterval { switch self { case .live: 60; case .hour: 3_600; case .day: 86_400 } }
}

struct FolderUsage: Identifiable {
    let name: String
    let url: URL
    let size: Int64
    let color: Color
    var id: String { url.path }
}

struct TimeSample: Identifiable { let date: Date; let value: Double; var id: Date { date } }
struct NetworkSample: Identifiable { let date: Date; let received: Double; let sent: Double; var id: Date { date } }
struct FanReading: Identifiable {
    let index: Int
    let currentRPM: Double
    let maximumRPM: Double
    var id: Int { index }
    var name: String { "Fan \(index + 1)" }
    var percent: Double { min(100, currentRPM / max(maximumRPM, 1) * 100) }
}

struct ProcessInfoRow: Identifiable {
    let pid: Int
    let name: String
    let cpu: Double
    let cpuTime: TimeInterval
    let energyImpact: Double?
    let memory: Int64
    var energyImpactSort: Double { energyImpact ?? -1 }
    var id: Int { pid }
}

struct ProcessEnergySample { let nanojoules: UInt64; let date: Date }
struct ProcessScan { let processes: [ProcessInfoRow]; let energySamples: [Int: ProcessEnergySample] }

struct SystemSnapshot {
    var hasLoaded = false
    var cpuUsage = 0.0
    var memoryFraction = 0.0
    var usedMemory: UInt64 = 0
    var totalMemory: UInt64 = 0
    var activeProcessors = 0
    var cpuTemperatureMax: Double?
    var cpuTemperatureAverage: Double?
    var fans: [FanReading] = []
    var batteryLevel = 0.0
    var batteryHealth: Double?
    var batteryCycles: Int?
    var batteryTemperature: Double?
    var isCharging = false
    var chargeRateWatts: Double?
    var minutesToFullCharge: Int?
    var batteryDetail = "Battery unavailable"
    var powerSource = "Unavailable"
    var thermalState = "No thermal pressure"
    var isThermallyConstrained = false
    var freeStorage: Int64 = 0
    var storageUsedFraction = 0.0
    var downloadPerSecond: Int64 = 0
    var uploadPerSecond: Int64 = 0
    var networkInterfaces = 0
    var networkDetails: NetworkInterfaceDetails?
    var processes: [ProcessInfoRow] = []
    var folders: [FolderUsage] = []
    var storageEntries: [StorageEntry] = []
    var storageTotalBytes: Int64 = 0
    var hiddenStorageEntryCount = 0
    var folderRootName: String?
    var fanLoad: Double? {
        guard !fans.isEmpty else { return nil }
        return fans.map(\.percent).reduce(0, +) / Double(fans.count)
    }
}
