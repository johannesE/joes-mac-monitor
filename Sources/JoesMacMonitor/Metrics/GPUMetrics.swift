import Foundation
import IOKit

/// GPU utilisation from an IOAccelerator's "PerformanceStatistics", 0–100.
struct GPUUtilization: Equatable, Sendable {
    let device: Double
    /// Not every driver reports a separate renderer figure.
    let renderer: Double?
}

// MARK: - Parsing (pure)

/// Nil when the dictionary has no "Device Utilization %"; never a fabricated zero.
func parseGPUUtilization(_ statistics: [String: Any]) -> GPUUtilization? {
    func percent(_ key: String) -> Double? {
        guard let value = (statistics[key] as? NSNumber)?.doubleValue else { return nil }
        return min(100, max(0, value))
    }
    guard let device = percent("Device Utilization %") else { return nil }
    return GPUUtilization(device: device, renderer: percent("Renderer Utilization %"))
}

/// Macs with more than one GPU report the busiest one.
func busiestGPU(_ readings: [GPUUtilization]) -> GPUUtilization? {
    readings.max { $0.device < $1.device }
}

// MARK: - Sampling (thin OS call, no permissions)

func readGPUUtilization() -> GPUUtilization? {
    var iterator: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS else { return nil }
    defer { IOObjectRelease(iterator) }
    var readings: [GPUUtilization] = []
    var service = IOIteratorNext(iterator)
    while service != IO_OBJECT_NULL {
        if let reading = performanceStatistics(of: service).flatMap(parseGPUUtilization) {
            readings.append(reading)
        }
        IOObjectRelease(service)
        service = IOIteratorNext(iterator)
    }
    return busiestGPU(readings)
}

private func performanceStatistics(of service: io_registry_entry_t) -> [String: Any]? {
    let property = IORegistryEntryCreateCFProperty(service, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)
    return property?.takeRetainedValue() as? [String: Any]
}
