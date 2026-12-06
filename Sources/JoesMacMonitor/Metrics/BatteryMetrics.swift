import Foundation
import IOKit
import IOKit.ps

/// Raw AppleSmartBattery registry values. Capacities in mAh, amperage in mA, voltage in mV.
struct SmartBatteryDetails: Equatable, Sendable {
    var designCapacity: Double
    var maximumCapacity: Double
    var cycleCount: Int?
    var temperature: Double?
    var amperage: Double?
    var voltage: Double?
}

func readBattery() -> BatteryReading? {
    guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
          let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
    for source in sources {
        guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
              (description[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType else { continue }
        return parseBattery(description: description, smartBattery: smartBatteryDetails())
    }
    return nil
}

/// Pure mapping from IOPowerSources + AppleSmartBattery values. macOS reports -1 minutes while estimating.
func parseBattery(description: [String: Any], smartBattery: SmartBatteryDetails?) -> BatteryReading {
    func number(_ key: String) -> Double? { (description[key] as? NSNumber)?.doubleValue }
    func minutes(_ key: String) -> Int? { number(key).map(Int.init).flatMap { $0 > 0 ? $0 : nil } }

    let current = number(kIOPSCurrentCapacityKey) ?? 0
    let maximum = number(kIOPSMaxCapacityKey) ?? 100
    let sourceState = description[kIOPSPowerSourceStateKey] as? String
    let source: PowerSource = sourceState == kIOPSBatteryPowerValue ? .battery : sourceState == kIOPSACPowerValue ? .adapter : .unknown
    let isCharging = (description[kIOPSIsChargingKey] as? NSNumber)?.boolValue ?? false

    var reading = BatteryReading(
        level: maximum > 0 ? min(100, current / maximum * 100) : 0,
        source: source,
        isCharging: isCharging,
        isCharged: (description[kIOPSIsChargedKey] as? NSNumber)?.boolValue ?? false,
        minutesToFull: isCharging ? minutes(kIOPSTimeToFullChargeKey) : nil,
        minutesToEmpty: source == .battery ? minutes(kIOPSTimeToEmptyKey) : nil
    )
    if let battery = smartBattery {
        if battery.designCapacity > 0, battery.maximumCapacity > 0 {
            reading.health = min(100, battery.maximumCapacity / battery.designCapacity * 100)
        }
        reading.cycles = battery.cycleCount
        reading.temperature = battery.temperature
        let rate = measuredWatts(amperage: battery.amperage, voltage: battery.voltage)
        if isCharging {
            reading.chargeRateWatts = rate
        } else if reading.isDischarging {
            reading.dischargeRateWatts = rate
        }
    }
    return reading
}

/// |amperage (mA) × voltage (mV)| in watts. Nil when either is missing or the current is zero.
func measuredWatts(amperage: Double?, voltage: Double?) -> Double? {
    guard let amperage, let voltage, amperage != 0, voltage > 0 else { return nil }
    return abs(amperage * voltage) / 1_000_000
}

/// Pure mapping from AppleSmartBattery registry properties. "InstantAmperage" is preferred over the
/// averaged "Amperage"; both are signed mA (negative while discharging).
func parseSmartBattery(_ properties: [String: Any]) -> SmartBatteryDetails {
    func number(_ key: String) -> Double? { (properties[key] as? NSNumber)?.doubleValue }
    return SmartBatteryDetails(
        designCapacity: number("DesignCapacity") ?? 0,
        maximumCapacity: number("AppleRawMaxCapacity") ?? number("MaxCapacity") ?? 0,
        cycleCount: number("CycleCount").map(Int.init),
        temperature: number("Temperature").map { $0 / 100 },
        amperage: number("InstantAmperage") ?? number("Amperage"),
        voltage: number("Voltage")
    )
}

private let smartBatteryKeys = [
    "DesignCapacity", "AppleRawMaxCapacity", "MaxCapacity", "CycleCount",
    "Temperature", "InstantAmperage", "Amperage", "Voltage",
]

private func smartBatteryDetails() -> SmartBatteryDetails? {
    let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
    guard service != IO_OBJECT_NULL else { return nil }
    defer { IOObjectRelease(service) }
    var properties: [String: Any] = [:]
    for key in smartBatteryKeys {
        properties[key] = IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }
    return parseSmartBattery(properties)
}

extension BatteryReading {
    /// State plus measured draw while on battery, e.g. "On battery · 14.2 W".
    var stateWithPowerDraw: String {
        guard isDischarging, let watts = dischargeRateWatts else { return stateDescription }
        return "\(stateDescription) · \(formatWatts(watts))"
    }
}
