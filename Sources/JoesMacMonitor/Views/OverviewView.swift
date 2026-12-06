import SwiftUI

struct OverviewView: View {
    let snapshot: SystemSnapshot
    let health: SystemHealth
    @ObservedObject var briefing: MonitorBriefing
    let selectSection: (MonitorSection) -> Void

    private var gpuDetail: String {
        if snapshot.gpu != nil { return "Graphics processor utilisation" }
        return snapshot.hasLoaded ? "Not reported by this Mac" : "Reading system…"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            PageHeader(title: "Overview", subtitle: "What needs your attention right now")
            BriefingPanel(briefing: briefing)
            VStack(spacing: 0) {
                ResourceRow(
                    title: "CPU",
                    value: formatPercent(snapshot.cpuUsage),
                    detail: snapshot.cpuUsage == nil ? "Reading system…" : "Average across \(snapshot.activeProcessors) active cores",
                    icon: "cpu", tint: .blue, tone: health.tone(for: .cpu),
                    action: { selectSection(.cpu) }
                )
                Divider()
                ResourceRow(
                    title: "Memory",
                    value: snapshot.totalMemory > 0 ? "\(formatMemory(snapshot.usedMemory)) / \(formatMemory(snapshot.totalMemory))" : unavailableValue,
                    detail: "Memory in use",
                    icon: "memorychip", tint: .indigo, tone: health.tone(for: .memory),
                    action: { selectSection(.cpu) }
                )
                Divider()
                ResourceRow(
                    title: "GPU",
                    value: formatPercent(snapshot.gpu?.device, digits: 0),
                    detail: gpuDetail,
                    icon: "rectangle.3.group", tint: .purple,
                    action: { selectSection(.cpu) }
                )
                Divider()
                ResourceRow(
                    title: "Network",
                    value: snapshot.network.map { "↓ \(formatRate($0.receivedPerSecond))  ↑ \(formatRate($0.sentPerSecond))" } ?? unavailableValue,
                    detail: snapshot.network == nil ? "Measuring…" : "Incoming and outgoing",
                    icon: "network", tint: .mint,
                    action: { selectSection(.network) }
                )
                Divider()
                ResourceRow(
                    title: "Power",
                    value: snapshot.battery.map { formatPercent($0.level, digits: 0) } ?? unavailableValue,
                    detail: snapshot.battery?.stateWithPowerDraw ?? "No battery",
                    icon: snapshot.battery?.symbolName ?? "powerplug", tint: .orange,
                    tone: health.tone(for: .batteryLevel, .batteryHealth),
                    action: { selectSection(.power) }
                )
                Divider()
                ResourceRow(
                    title: "Storage",
                    value: snapshot.storage.map { formatBytes($0.availableBytes) + " available" } ?? unavailableValue,
                    detail: snapshot.storage.map { "Available on \($0.volumeName)" } ?? "Reading disk…",
                    icon: "internaldrive", tint: .teal, tone: health.tone(for: .storage),
                    action: { selectSection(.storage) }
                )
            }
            .background(.background, in: RoundedRectangle(cornerRadius: 12))
        }
        .task { briefing.refresh(for: snapshot, health: health) }
        .onChange(of: snapshot.cpuUsage) { _, _ in briefing.refresh(for: snapshot, health: health) }
    }
}

private struct BriefingPanel: View {
    @ObservedObject var briefing: MonitorBriefing
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "sparkles").foregroundStyle(.blue).padding(.top, 2)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Mac briefing").font(.headline)
                    Spacer()
                    if briefing.isGenerating { ProgressView().controlSize(.small) }
                }
                Text(briefing.text).font(.subheadline)
                Text(briefing.source).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .background(.background, in: RoundedRectangle(cornerRadius: 12))
    }
}
