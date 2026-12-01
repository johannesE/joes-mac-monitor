import Foundation
import SwiftUI
import Darwin
import IOKit
import IOKit.ps
import SystemConfiguration

struct CPUTicks { let user: UInt32; let system: UInt32; let idle: UInt32; let nice: UInt32 }
func cpuTicks() -> CPUTicks {
    var info = host_cpu_load_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
    let result = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count) } }
    guard result == KERN_SUCCESS else { return CPUTicks(user: 0, system: 0, idle: 0, nice: 0) }
    return CPUTicks(user: info.cpu_ticks.0, system: info.cpu_ticks.1, idle: info.cpu_ticks.2, nice: info.cpu_ticks.3)
}
func cpuUsage(current: CPUTicks, previous: CPUTicks?) -> Double {
    guard let previous else { return 0 }
    let user = UInt64(current.user &- previous.user), system = UInt64(current.system &- previous.system)
    let nice = UInt64(current.nice &- previous.nice), idle = UInt64(current.idle &- previous.idle)
    let total = user + system + nice + idle
    return total > 0 ? Double(user + system + nice) / Double(total) * 100 : 0
}
func usedMemory() -> UInt64 {
    var pageSize: vm_size_t = 0; host_page_size(mach_host_self(), &pageSize)
    var stats = vm_statistics64_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
    let result = withUnsafeMutablePointer(to: &stats) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) } }
    return result == KERN_SUCCESS ? UInt64(stats.active_count + stats.wire_count + stats.compressor_page_count) * UInt64(pageSize) : 0
}
func storageCapacity() -> (available: Int64, usedFraction: Double) {
    let root = URL(fileURLWithPath: "/")
    let values = try? root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey])
    let available = values?.volumeAvailableCapacityForImportantUsage ?? 0
    let total = Int64(values?.volumeTotalCapacity ?? 1)
    return (available, max(0, min(1, Double(total - available) / Double(max(total, 1)))) )
}
func childFolderUsage(at root: URL) -> [FolderUsage] {
    let colors: [Color] = [.purple, .blue, .mint, .orange, .pink, .teal]
    let urls = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
    return urls.compactMap { url -> (URL, Int64)? in
        guard (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { return nil }
        return (url, directorySize(url))
    }.sorted { $0.1 > $1.1 }.prefix(6).enumerated().map { index, item in
        FolderUsage(name: item.0.lastPathComponent, url: item.0, size: item.1, color: colors[index % colors.count])
    }
}
func directorySize(_ url: URL) -> Int64 {
    guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return 0 }
    var size: Int64 = 0
    for case let item as URL in enumerator where (try? item.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true { size += Int64((try? item.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    return size
}
func thermalLabel() -> String { switch ProcessInfo.processInfo.thermalState { case .nominal: "No thermal pressure"; case .fair: "Elevated temperature"; case .serious: "Serious thermal pressure"; case .critical: "Critical thermal pressure"; @unknown default: "Thermal state unavailable" } }
func thermalIsConstrained() -> Bool { switch ProcessInfo.processInfo.thermalState { case .serious, .critical: true; default: false } }
struct NetworkCounter { let received: UInt64; let sent: UInt64 }
struct NetworkRates { let received: Int64; let sent: Int64 }
func primaryNetworkInterface() -> String? { guard let store = SCDynamicStoreCreate(nil, "Joe's Mac Monitor" as CFString, nil, nil), let values = SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4" as CFString) as? [String: Any] else { return nil }; return values[kSCDynamicStorePropNetPrimaryInterface as String] as? String }
func networkCounters() -> [String: NetworkCounter] {
    let primary = primaryNetworkInterface(); var addresses: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&addresses) == 0, let first = addresses else { return [:] }; defer { freeifaddrs(addresses) }
    var result: [String: NetworkCounter] = [:]; var cursor: UnsafeMutablePointer<ifaddrs>? = first
    while let item = cursor {
        let interface = item.pointee, name = String(cString: interface.ifa_name), flags = Int32(interface.ifa_flags)
        let fallback = name.hasPrefix("en") || name.hasPrefix("eth") || name.hasPrefix("pdp_ip")
        if interface.ifa_addr?.pointee.sa_family == UInt8(AF_LINK), flags & IFF_LOOPBACK == 0, flags & IFF_UP != 0, primary.map({ name == $0 }) ?? fallback, let data = interface.ifa_data?.assumingMemoryBound(to: if_data.self) { result[name] = NetworkCounter(received: UInt64(data.pointee.ifi_ibytes), sent: UInt64(data.pointee.ifi_obytes)) }
        cursor = interface.ifa_next
    }
    return result
}
func networkRates(current: [String: NetworkCounter], previous: [String: NetworkCounter], elapsed: TimeInterval) -> NetworkRates {
    let totals = current.reduce(into: (received: UInt64(0), sent: UInt64(0))) { result, item in guard let old = previous[item.key], item.value.received >= old.received, item.value.sent >= old.sent else { return }; result.received += item.value.received - old.received; result.sent += item.value.sent - old.sent }
    return NetworkRates(received: Int64(Double(totals.received) / elapsed), sent: Int64(Double(totals.sent) / elapsed))
}

func runningProcesses(previousEnergySamples: [Int: ProcessEnergySample]) -> ProcessScan {
    let task = Process(), output = Pipe()
    task.executableURL = URL(fileURLWithPath: "/bin/ps")
    task.arguments = ["-axo", "pid=,pcpu=,rss=,time=,comm="]
    task.standardOutput = output
    do { try task.run() } catch { return ProcessScan(processes: [], energySamples: previousEnergySamples) }
    let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    task.waitUntilExit()
    let now = Date(); var nextEnergySamples: [Int: ProcessEnergySample] = [:]
    let processes = text.split(whereSeparator: \.isNewline).compactMap { line -> ProcessInfoRow? in
        let fields = line.split(maxSplits: 4, whereSeparator: \.isWhitespace)
        guard fields.count == 5, let pid = Int(fields[0]), let cpu = Double(fields[1]), let rssKB = Int64(fields[2]) else { return nil }
        let usage = processUsage(pid: pid)
        let cpuTime = usage.map { Double($0.userTime + $0.systemTime) / 1_000_000_000 } ?? parseCPUTime(String(fields[3]))
        var energyImpact: Double?
        if let energy = usage?.energyNanojoules {
            let current = ProcessEnergySample(nanojoules: energy, date: now)
            if let previous = previousEnergySamples[pid], energy >= previous.nanojoules {
                energyImpact = min(100, Double(energy - previous.nanojoules) / max(now.timeIntervalSince(previous.date), 0.1) / 100_000_000)
            }
            nextEnergySamples[pid] = current
        }
        let path = String(fields[4]), name = URL(fileURLWithPath: path).lastPathComponent
        return ProcessInfoRow(pid: pid, name: name.isEmpty ? path : name, cpu: cpu, cpuTime: cpuTime, energyImpact: energyImpact, memory: rssKB * 1024)
    }
    return ProcessScan(processes: processes, energySamples: nextEnergySamples)
}
struct ProcessUsage { let userTime: UInt64; let systemTime: UInt64; let energyNanojoules: UInt64 }
@_silgen_name("proc_pid_rusage") private func rawProcPIDRusage(_ pid: Int32, _ flavor: Int32, _ buffer: UnsafeMutableRawPointer) -> Int32
func processUsage(pid: Int) -> ProcessUsage? { var info = rusage_info_v6(); let result = withUnsafeMutablePointer(to: &info) { rawProcPIDRusage(Int32(pid), RUSAGE_INFO_V6, UnsafeMutableRawPointer($0)) }; return result == 0 ? ProcessUsage(userTime: info.ri_user_time, systemTime: info.ri_system_time, energyNanojoules: info.ri_energy_nj) : nil }
func parseCPUTime(_ value: String) -> TimeInterval { let parts = value.split(separator: ":").map(String.init); guard let seconds = Double(parts.last ?? "") else { return 0 }; let minutes = parts.dropLast().last.flatMap(Double.init) ?? 0; let hours = parts.count > 2 ? (Double(parts[0]) ?? 0) : 0; return hours * 3_600 + minutes * 60 + seconds }
func formatCPUTime(_ seconds: TimeInterval) -> String {
    let total = max(0, Int(seconds.rounded(.down)))
    let hours = total / 3_600, minutes = (total % 3_600) / 60, remaining = total % 60
    return hours > 0 ? "\(hours):\(String(format: "%02d", minutes)):\(String(format: "%02d", remaining))" : "\(minutes):\(String(format: "%02d", remaining))"
}

func smcFanReadings() -> [FanReading] {
    var current = Array(repeating: 0.0, count: 8), maximum = Array(repeating: 0.0, count: 8)
    let capacity = current.count
    let count = current.withUnsafeMutableBufferPointer { currentBuffer in
        maximum.withUnsafeMutableBufferPointer { maximumBuffer in JMMReadFans(currentBuffer.baseAddress, maximumBuffer.baseAddress, Int32(capacity)) }
    }
    guard count > 0 else { return [] }
    return (0..<min(Int(count), current.count)).compactMap { index in
        guard current[index] > 0, maximum[index] > 0 else { return nil }
        return FanReading(index: index, currentRPM: current[index], maximumRPM: maximum[index])
    }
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
func cpuDieTemperatures() -> [Double] { guard let client = IOHIDEventSystemClientCreate(kCFAllocatorDefault) else { return [] }; defer { releaseHIDObject(client) }; _ = IOHIDEventSystemClientSetMatching(client, ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5] as CFDictionary); guard let services = IOHIDEventSystemClientCopyServices(client)?.takeRetainedValue() else { return [] }; return (0..<CFArrayGetCount(services)).compactMap { index in guard let pointer = CFArrayGetValueAtIndex(services, index) else { return nil }; let service = OpaquePointer(pointer); let name = IOHIDServiceClientCopyProperty(service, "Product" as CFString)?.takeRetainedValue() as? String ?? ""; guard name.localizedCaseInsensitiveContains("tdie"), let event = IOHIDServiceClientCopyEvent(service, 15, 0, 0) else { return nil }; defer { releaseHIDObject(event) }; let temperature = IOHIDEventGetFloatValue(event, 15 << 16); return (0...150).contains(temperature) ? temperature : nil } }
func applyBattery(to snapshot: inout SystemSnapshot) {
    guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(), let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef], let source = sources.first, let details = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any] else { snapshot.batteryDetail = "No battery detected"; return }
    let current = (details[kIOPSCurrentCapacityKey] as? NSNumber)?.doubleValue ?? 0, maximum = (details[kIOPSMaxCapacityKey] as? NSNumber)?.doubleValue ?? 100
    snapshot.batteryLevel = maximum > 0 ? current / maximum * 100 : 0
    snapshot.powerSource = (details[kIOPSPowerSourceStateKey] as? String) ?? "Battery"
    snapshot.isCharging = (details[kIOPSIsChargingKey] as? NSNumber)?.boolValue ?? false
    let minutes = (details[kIOPSTimeToFullChargeKey] as? NSNumber)?.intValue
    snapshot.minutesToFullCharge = (minutes ?? 0) > 0 ? minutes : nil
    snapshot.batteryDetail = snapshot.isCharging ? "Charging" : "\(snapshot.batteryLevel.formatted(.number.precision(.fractionLength(0))))% charged"
    if let battery = smartBatteryDetails() {
        snapshot.batteryHealth = battery.designCapacity > 0 && battery.maximumCapacity > 0 ? min(100, battery.maximumCapacity / battery.designCapacity * 100) : nil
        snapshot.batteryCycles = battery.cycleCount
        snapshot.batteryTemperature = battery.temperature
        if snapshot.isCharging, let amperage = battery.amperage, let voltage = battery.voltage { snapshot.chargeRateWatts = abs(amperage * voltage) / 1_000_000 }
    }
}
private struct SmartBatteryDetails { let designCapacity: Double; let maximumCapacity: Double; let cycleCount: Int?; let temperature: Double?; let amperage: Double?; let voltage: Double? }
private func smartBatteryDetails() -> SmartBatteryDetails? { let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery")); guard service != IO_OBJECT_NULL else { return nil }; defer { IOObjectRelease(service) }; func number(_ key: String) -> Double? { (IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber)?.doubleValue }; return SmartBatteryDetails(designCapacity: number("DesignCapacity") ?? 0, maximumCapacity: number("AppleRawMaxCapacity") ?? number("MaxCapacity") ?? 0, cycleCount: number("CycleCount").map(Int.init), temperature: number("Temperature").map { $0 / 100 }, amperage: number("Amperage"), voltage: number("Voltage")) }
