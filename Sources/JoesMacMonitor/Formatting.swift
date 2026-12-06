import Foundation

/// Placeholder shown wherever a reading does not exist yet. Never substitute zero.
let unavailableValue = "—"

func formatPercent(_ value: Double?, digits: Int = 1) -> String {
    guard let value else { return unavailableValue }
    return value.formatted(.number.precision(.fractionLength(digits))) + "%"
}

func formatBytes(_ value: Int64) -> String { value.formatted(.byteCount(style: .file)) }

func formatMemory(_ value: UInt64) -> String { Int64(clamping: value).formatted(.byteCount(style: .memory)) }

func formatRate(_ bytesPerSecond: Int64?) -> String {
    guard let bytesPerSecond else { return unavailableValue }
    return formatBytes(bytesPerSecond) + "/s"
}

func formatTemperature(_ celsius: Double?) -> String {
    guard let celsius else { return "Unavailable" }
    return celsius.formatted(.number.precision(.fractionLength(1))) + " °C"
}

func formatWatts(_ watts: Double?) -> String {
    guard let watts else { return "Unavailable" }
    return watts.formatted(.number.precision(.fractionLength(1))) + " W"
}

func formatDuration(minutes: Int) -> String {
    let hours = minutes / 60, remainder = minutes % 60
    return hours > 0 ? "\(hours) hr \(remainder) min" : "\(remainder) min"
}

func formatCPUTime(_ seconds: TimeInterval) -> String {
    let total = max(0, Int(seconds.rounded(.down)))
    let hours = total / 3_600, minutes = (total % 3_600) / 60, remaining = total % 60
    return hours > 0
        ? "\(hours):" + String(format: "%02d:%02d", minutes, remaining)
        : "\(minutes):" + String(format: "%02d", remaining)
}

/// Decodes a NUL-terminated C character buffer.
func string(fromCBuffer buffer: [CChar]) -> String {
    let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
    return String(decoding: bytes, as: UTF8.self)
}
