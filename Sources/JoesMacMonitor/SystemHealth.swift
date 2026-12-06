import Foundation

/// One threshold rule. Every status surface must use these instead of ad-hoc limits.
struct HealthThreshold: Sendable {
    let watch: Double
    let elevated: Double
    let urgent: Double
    let highIsWorse: Bool

    static func high(watch: Double, elevated: Double, urgent: Double) -> HealthThreshold {
        HealthThreshold(watch: watch, elevated: elevated, urgent: urgent, highIsWorse: true)
    }

    static func low(watch: Double, elevated: Double, urgent: Double) -> HealthThreshold {
        HealthThreshold(watch: watch, elevated: elevated, urgent: urgent, highIsWorse: false)
    }

    func tone(_ value: Double) -> HealthTone {
        highIsWorse
            ? HealthTone.highIsWorse(value, watch: watch, elevated: elevated, urgent: urgent)
            : HealthTone.lowIsWorse(value, watch: watch, elevated: elevated, urgent: urgent)
    }
}

enum HealthThresholds {
    static let cpu = HealthThreshold.high(watch: 70, elevated: 85, urgent: 95)
    static let storage = HealthThreshold.high(watch: 80, elevated: 90, urgent: 97)
    static let fan = HealthThreshold.high(watch: 65, elevated: 80, urgent: 95)
    static let batteryLevel = HealthThreshold.low(watch: 35, elevated: 20, urgent: 10)
    static let batteryHealth = HealthThreshold.low(watch: 90, elevated: 80, urgent: 60)
}

enum HealthMetric: String, CaseIterable, Sendable {
    case cpu, memory, storage, thermal, batteryLevel, batteryHealth

    var section: MonitorSection {
        switch self {
        case .cpu, .memory: .cpu
        case .storage: .storage
        case .thermal: .thermal
        case .batteryLevel, .batteryHealth: .power
        }
    }
}

struct HealthFinding: Identifiable, Equatable, Sendable {
    let metric: HealthMetric
    let tone: HealthTone
    let summary: String
    var id: HealthMetric { metric }
}

/// The single assessment shared by the sidebar, Overview, and the local briefing.
struct SystemHealth: Equatable, Sendable {
    /// Only metrics outside the okay band, worst first.
    let findings: [HealthFinding]

    var worst: HealthTone { findings.first?.tone ?? .okay }

    func tone(for metric: HealthMetric) -> HealthTone {
        findings.first { $0.metric == metric }?.tone ?? .okay
    }

    func tone(for metrics: HealthMetric...) -> HealthTone {
        metrics.map { tone(for: $0) }.max() ?? .okay
    }

    var headline: String {
        switch findings.count {
        case 0: "Everything is within normal range"
        case 1: findings[0].summary
        default: "\(findings.count) items need attention"
        }
    }

    static func assess(_ snapshot: SystemSnapshot) -> SystemHealth {
        guard snapshot.hasLoaded else { return SystemHealth(findings: []) }
        var findings: [HealthFinding] = []
        func add(_ metric: HealthMetric, _ tone: HealthTone, _ summary: @autoclosure () -> String) {
            if tone > .okay { findings.append(HealthFinding(metric: metric, tone: tone, summary: summary())) }
        }

        if let cpu = snapshot.cpuUsage {
            add(.cpu, HealthThresholds.cpu.tone(cpu), "CPU load is \(formatPercent(cpu, digits: 0))")
        }
        // Memory in use is displayed but does not drive health: the kernel's pressure verdict does.
        if let pressure = snapshot.memoryDetails.pressure {
            add(.memory, pressure.tone, pressure.summary)
        }
        if let storage = snapshot.storage {
            let percent = storage.usedFraction * 100
            add(.storage, HealthThresholds.storage.tone(percent), "\(storage.volumeName) is \(formatPercent(percent, digits: 0)) full")
        }
        add(.thermal, snapshot.thermalPressure.tone, snapshot.thermalPressure.label)
        if let battery = snapshot.battery {
            if battery.isDischarging {
                add(.batteryLevel, HealthThresholds.batteryLevel.tone(battery.level), "Battery is at \(formatPercent(battery.level, digits: 0))")
            }
            if let health = battery.health {
                add(.batteryHealth, HealthThresholds.batteryHealth.tone(health), "Battery health is \(formatPercent(health, digits: 0))")
            }
        }

        // Stable order: worst tone first, then the declaration order of HealthMetric.
        let order = Dictionary(uniqueKeysWithValues: HealthMetric.allCases.enumerated().map { ($1, $0) })
        findings.sort { $0.tone != $1.tone ? $0.tone > $1.tone : order[$0.metric, default: 0] < order[$1.metric, default: 0] }
        return SystemHealth(findings: findings)
    }
}
