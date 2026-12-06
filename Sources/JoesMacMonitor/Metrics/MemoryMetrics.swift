import Darwin
import Foundation

// MARK: - Models

/// The kernel's own memory-pressure verdict, as `kern.memorystatus_vm_pressure_level` reports it.
enum MemoryPressure: Equatable, Sendable {
    case normal, warning, critical

    /// The sysctl returns dispatch levels: 1 normal, 2 warning, 4 critical. Anything else is unknown.
    init?(sysctlLevel: Int32) {
        switch sysctlLevel {
        case 1: self = .normal
        case 2: self = .warning
        case 4: self = .critical
        default: return nil
        }
    }

    var label: String {
        switch self {
        case .normal: "Normal"
        case .warning: "High"
        case .critical: "Critical"
        }
    }

    var tone: HealthTone {
        switch self {
        case .normal: .okay
        case .warning: .elevated
        case .critical: .urgent
        }
    }

    var summary: String { "Memory pressure is \(label.lowercased())" }
}

/// Activity Monitor–style breakdown from `HOST_VM_INFO64`, in bytes.
struct MemoryBreakdown: Equatable, Sendable {
    /// Anonymous (internal) pages that are not purgeable.
    let appMemory: UInt64
    let wired: UInt64
    let compressed: UInt64
    /// File-backed (external) pages the system can drop when memory is needed.
    let cachedFiles: UInt64
}

struct SwapUsage: Equatable, Sendable {
    let usedBytes: UInt64
    let totalBytes: UInt64
}

/// Every member is optional: nil means the OS call failed, never zero.
struct MemoryDetails: Equatable, Sendable {
    var pressure: MemoryPressure?
    var breakdown: MemoryBreakdown?
    var swap: SwapUsage?
}

// MARK: - Parsing (pure)

func memoryBreakdown(from stats: vm_statistics64, pageSize: UInt64) -> MemoryBreakdown {
    func bytes(_ pages: UInt32) -> UInt64 { UInt64(pages) * pageSize }
    let appPages = stats.internal_page_count >= stats.purgeable_count
        ? stats.internal_page_count - stats.purgeable_count
        : 0
    return MemoryBreakdown(
        appMemory: bytes(appPages),
        wired: bytes(stats.wire_count),
        compressed: bytes(stats.compressor_page_count),
        cachedFiles: bytes(stats.external_page_count)
    )
}

func swapUsage(from usage: xsw_usage) -> SwapUsage {
    SwapUsage(usedBytes: usage.xsu_used, totalBytes: usage.xsu_total)
}

// MARK: - Sampling (thin OS calls)

func readMemoryDetails() -> MemoryDetails {
    MemoryDetails(pressure: readMemoryPressure(), breakdown: readMemoryBreakdown(), swap: readSwapUsage())
}

private func readMemoryPressure() -> MemoryPressure? {
    var level: Int32 = 0
    var size = MemoryLayout<Int32>.size
    guard sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 else { return nil }
    return MemoryPressure(sysctlLevel: level)
}

private func readSwapUsage() -> SwapUsage? {
    var usage = xsw_usage()
    var size = MemoryLayout<xsw_usage>.size
    guard sysctlbyname("vm.swapusage", &usage, &size, nil, 0) == 0 else { return nil }
    return swapUsage(from: usage)
}

private func readMemoryBreakdown() -> MemoryBreakdown? {
    var pageSize: vm_size_t = 0
    guard host_page_size(mach_host_self(), &pageSize) == KERN_SUCCESS else { return nil }
    var stats = vm_statistics64_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
    let result = withUnsafeMutablePointer(to: &stats) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
        }
    }
    guard result == KERN_SUCCESS else { return nil }
    return memoryBreakdown(from: stats, pageSize: UInt64(pageSize))
}
