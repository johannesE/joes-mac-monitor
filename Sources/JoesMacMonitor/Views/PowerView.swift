import SwiftUI

struct PowerView: View {
    let battery: BatteryReading?
    let health: SystemHealth

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            PageHeader(title: "Power", subtitle: "Battery level, condition, charging, and power draw")
            if let battery {
                BatteryPanel(battery: battery, tone: health.tone(for: .batteryLevel, .batteryHealth))
            } else {
                Label("This Mac has no internal battery.", systemImage: "powerplug")
                    .foregroundStyle(.secondary)
                    .monitorPanel()
            }
            SystemLink(title: "Open Battery settings", icon: "battery.100.bolt", url: "x-apple.systempreferences:com.apple.Battery-Settings.extension")
        }
    }
}

private struct BatteryPanel: View {
    let battery: BatteryReading
    let tone: HealthTone

    private var chargingRate: String {
        guard battery.isCharging else { return "Not charging" }
        return battery.chargeRateWatts.map(formatWatts) ?? "Calculating…"
    }

    var body: some View {
        HStack(spacing: 28) {
            VStack(spacing: 9) {
                Image(systemName: battery.symbolName)
                    .font(.system(size: 76, weight: .regular))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(tone.color)
                Text(formatPercent(battery.level, digits: 0))
                    .font(.system(size: 34, weight: .semibold, design: .rounded))
                Text(battery.stateDescription).font(.caption).foregroundStyle(.secondary)
            }
            .frame(width: 170, height: 170)
            .accessibilityElement(children: .combine)
            VStack(spacing: 0) {
                Reading(title: "Battery health", value: battery.health.map { formatPercent($0, digits: 0) } ?? "Unavailable", icon: "heart.text.square")
                Reading(title: "Cycle count", value: battery.cycles.map(String.init) ?? "Unavailable", icon: "arrow.triangle.2.circlepath")
                Reading(title: "Battery temperature", value: formatTemperature(battery.temperature), icon: "thermometer.variable")
                if battery.isDischarging {
                    Reading(title: "Power draw", value: formatWatts(battery.dischargeRateWatts), icon: "bolt.circle")
                } else {
                    Reading(title: "Charging rate", value: chargingRate, icon: "bolt.circle")
                }
                Reading(title: battery.timeTitle, value: battery.timeValue, icon: "clock")
                Reading(title: "Power source", value: battery.source.label, icon: "bolt.batteryblock")
            }
            .frame(maxWidth: 410)
        }
    }
}
