import SwiftUI

struct NetworkView: View {
    let snapshot: SystemSnapshot
    let history: MetricHistory<NetworkSample>
    @Binding var range: TimeRange

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            PageHeader(title: "Network", subtitle: "Primary interface throughput and connectivity", range: $range, oldestSample: history.oldestDate)
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Network flow").font(.headline)
                        Text("Incoming and outgoing traffic on the primary interface").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                NetworkTimelineChart(samples: history.samples(for: range), range: range)
            }
            .monitorPanel(padding: 19)
            HStack(spacing: 12) {
                DetailTile(title: "Receiving", value: formatRate(snapshot.network?.receivedPerSecond), icon: "arrow.down.circle")
                DetailTile(title: "Sending", value: formatRate(snapshot.network?.sentPerSecond), icon: "arrow.up.circle")
                DetailTile(
                    title: "This session",
                    value: "↓ \(formatBytes(Int64(clamping: snapshot.sessionBytesReceived)))  ↑ \(formatBytes(Int64(clamping: snapshot.sessionBytesSent)))",
                    icon: "sum"
                )
            }
            if let details = snapshot.networkDetails { NetworkInterfacePanel(details: details) }
            SystemLink(title: "Open Network settings", icon: "gearshape", url: "x-apple.systempreferences:com.apple.Network-Settings.extension")
        }
    }
}

private struct NetworkInterfacePanel: View {
    let details: NetworkInterfaceDetails
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: details.isUp ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle(details.isUp ? HealthTone.okay.color : HealthTone.elevated.color)
            VStack(alignment: .leading, spacing: 2) {
                Text(details.displayName).font(.subheadline.weight(.medium))
                Text(details.ipv4Address ?? "No IPv4 address").font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
            Spacer()
            Text(details.statusDescription).font(.subheadline.weight(.medium))
                .foregroundStyle(details.isUp ? HealthTone.okay.color : HealthTone.elevated.color)
        }
        .monitorPanel()
    }
}
