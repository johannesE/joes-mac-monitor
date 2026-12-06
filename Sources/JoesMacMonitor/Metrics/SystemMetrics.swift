import Foundation
import Darwin

// MARK: - CPU

struct CPUTicks: Sendable { let user: UInt32; let system: UInt32; let idle: UInt32; let nice: UInt32 }

func cpuTicks() -> CPUTicks? {
    var info = host_cpu_load_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
        }
    }
    guard result == KERN_SUCCESS else { return nil }
    return CPUTicks(user: info.cpu_ticks.0, system: info.cpu_ticks.1, idle: info.cpu_ticks.2, nice: info.cpu_ticks.3)
}

/// Average utilisation across all cores (0–100) between two tick samples.
func cpuUsage(current: CPUTicks, previous: CPUTicks?) -> Double {
    guard let previous else { return 0 }
    let user = UInt64(current.user &- previous.user)
    let system = UInt64(current.system &- previous.system)
    let nice = UInt64(current.nice &- previous.nice)
    let idle = UInt64(current.idle &- previous.idle)
    let total = user + system + nice + idle
    return total > 0 ? Double(user + system + nice) / Double(total) * 100 : 0
}

/// Holds the previous tick sample so callers get nil, not a fabricated zero, on the first read.
struct CPUSampler {
    private var previous: CPUTicks?

    mutating func sample() -> Double? {
        guard let current = cpuTicks() else { return nil }
        defer { previous = current }
        guard let previous else { return nil }
        return cpuUsage(current: current, previous: previous)
    }
}

// MARK: - Memory

/// Active + wired + compressed pages, matching the "memory in use" label.
func usedMemory() -> UInt64 {
    var pageSize: vm_size_t = 0
    host_page_size(mach_host_self(), &pageSize)
    var stats = vm_statistics64_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
    let result = withUnsafeMutablePointer(to: &stats) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
        }
    }
    guard result == KERN_SUCCESS else { return 0 }
    return UInt64(stats.active_count + stats.wire_count + stats.compressor_page_count) * UInt64(pageSize)
}

// MARK: - Storage

func startupVolumeCapacity() -> StorageCapacity? {
    let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey, .volumeLocalizedNameKey]
    guard let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: keys),
          let total = values.volumeTotalCapacity,
          let available = values.volumeAvailableCapacityForImportantUsage else { return nil }
    return StorageCapacity(volumeName: values.volumeLocalizedName ?? "Startup disk", totalBytes: Int64(total), availableBytes: available)
}
