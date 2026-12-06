import Foundation
#if canImport(SMCBridge)
import SMCBridge // SwiftPM build; the Xcode build gets JMMReadFans from the bridging header.
#endif

// MARK: - Fans (SMC, no sudo)

func smcFanReadings() -> [FanReading] {
    var current = Array(repeating: 0.0, count: 8), maximum = Array(repeating: 0.0, count: 8)
    let capacity = current.count
    let count = current.withUnsafeMutableBufferPointer { currentBuffer in
        maximum.withUnsafeMutableBufferPointer { maximumBuffer in
            JMMReadFans(currentBuffer.baseAddress, maximumBuffer.baseAddress, Int32(capacity))
        }
    }
    guard count > 0 else { return [] }
    return (0..<min(Int(count), capacity)).compactMap { index in
        guard current[index] > 0, maximum[index] > 0 else { return nil }
        return FanReading(index: index, currentRPM: current[index], maximumRPM: maximum[index])
    }
}

// MARK: - CPU die temperature (IOHIDEventSystem)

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

private let kIOHIDEventTypeTemperature: UInt32 = 15
private let temperatureField = Int32(kIOHIDEventTypeTemperature << 16)

/// Readings from every "tdie" CPU sensor, in °C. Empty when the hardware does not expose them.
func cpuDieTemperatures() -> [Double] {
    guard let client = IOHIDEventSystemClientCreate(kCFAllocatorDefault) else { return [] }
    defer { releaseHIDObject(client) }
    _ = IOHIDEventSystemClientSetMatching(client, ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5] as CFDictionary)
    guard let services = IOHIDEventSystemClientCopyServices(client)?.takeRetainedValue() else { return [] }
    return (0..<CFArrayGetCount(services)).compactMap { index in
        guard let pointer = CFArrayGetValueAtIndex(services, index) else { return nil }
        let service = OpaquePointer(pointer)
        let name = IOHIDServiceClientCopyProperty(service, "Product" as CFString)?.takeRetainedValue() as? String ?? ""
        guard name.localizedCaseInsensitiveContains("tdie"),
              let event = IOHIDServiceClientCopyEvent(service, kIOHIDEventTypeTemperature, 0, 0) else { return nil }
        defer { releaseHIDObject(event) }
        let temperature = IOHIDEventGetFloatValue(event, temperatureField)
        return (0...150).contains(temperature) ? temperature : nil
    }
}
