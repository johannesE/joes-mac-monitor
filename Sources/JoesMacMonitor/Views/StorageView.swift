import SwiftUI

struct StorageView: View {
    let storage: StorageCapacity?
    let tone: HealthTone
    let drilldown: FolderDrilldown?
    let isAnalyzing: Bool
    let canGoUp: Bool
    let chooseFolder: () -> Void
    let drillInto: (StorageEntry) -> Void
    let goUp: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            PageHeader(title: "Storage", subtitle: "A practical map of your disk")
            if let storage { CapacityPanel(storage: storage, tone: tone) }
            FolderPanel(drilldown: drilldown, isAnalyzing: isAnalyzing, canGoUp: canGoUp, chooseFolder: chooseFolder, drillInto: drillInto, goUp: goUp)
            SystemLink(title: "Open Storage Management", icon: "externaldrive", url: "x-apple.systempreferences:com.apple.settings.Storage")
        }
    }
}

private struct CapacityPanel: View {
    let storage: StorageCapacity
    let tone: HealthTone

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(storage.volumeName).font(.headline)
                Spacer()
                Text("\(formatBytes(storage.availableBytes)) available of \(formatBytes(storage.totalBytes))").foregroundStyle(.secondary)
            }
            GeometryReader { proxy in
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 7)
                        .fill(tone.color)
                        .frame(width: max(20, proxy.size.width * storage.usedFraction))
                        .overlay(alignment: .bottomLeading) {
                            Text("Used \(formatBytes(storage.usedBytes)) · \(formatPercent(storage.usedFraction * 100, digits: 0))")
                                .font(.caption2.weight(.medium)).foregroundStyle(.black.opacity(0.75)).padding(8)
                        }
                    RoundedRectangle(cornerRadius: 7)
                        .fill(Color.secondary.opacity(0.18))
                        .frame(width: max(20, proxy.size.width * (1 - storage.usedFraction)))
                        .overlay(alignment: .bottomLeading) {
                            Text("Available").font(.caption2.weight(.medium)).foregroundStyle(.secondary).padding(8)
                        }
                }
            }
            .frame(height: 90)
            .accessibilityElement()
            .accessibilityLabel("\(storage.volumeName) capacity")
            .accessibilityValue("\(formatPercent(storage.usedFraction * 100, digits: 0)) used, \(formatBytes(storage.availableBytes)) available")
        }
        .padding(20)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14))
    }
}

private struct FolderPanel: View {
    let drilldown: FolderDrilldown?
    let isAnalyzing: Bool
    let canGoUp: Bool
    let chooseFolder: () -> Void
    let drillInto: (StorageEntry) -> Void
    let goUp: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Folder analysis", systemImage: "folder").font(.headline)
                Spacer()
                if isAnalyzing {
                    ProgressView().controlSize(.small)
                    Text("Analysing…").font(.caption).foregroundStyle(.secondary)
                }
            }
            if let drilldown {
                HStack {
                    Text("Viewing \(drilldown.root.lastPathComponent) · \(formatBytes(drilldown.totalBytes))").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    if canGoUp {
                        Button("Up one level", action: goUp).buttonStyle(.borderless).font(.caption).disabled(isAnalyzing)
                    }
                }
                ForEach(drilldown.entries) { entry in
                    EntryRow(entry: entry, totalBytes: drilldown.totalBytes, isAnalyzing: isAnalyzing, drillInto: drillInto)
                }
                if drilldown.hiddenEntryCount > 0 {
                    Text("Plus \(drilldown.hiddenEntryCount) smaller items").font(.caption).foregroundStyle(.secondary)
                }
                Button("Choose another folder…", action: chooseFolder)
                    .buttonStyle(.borderless).font(.caption).padding(.top, 4).disabled(isAnalyzing)
            } else {
                Text("No folders are scanned automatically.").font(.subheadline).foregroundStyle(.secondary)
                Text("Choose one folder to rank the files and folders inside it by size. Folder sizes include everything they contain.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Choose a folder…", action: chooseFolder)
                    .buttonStyle(.bordered).padding(.top, 4).disabled(isAnalyzing)
            }
        }
        .monitorPanel()
    }
}

private struct EntryRow: View {
    let entry: StorageEntry
    let totalBytes: Int64
    let isAnalyzing: Bool
    let drillInto: (StorageEntry) -> Void

    private var share: Double { totalBytes > 0 ? Double(entry.size) / Double(totalBytes) : 0 }

    var body: some View {
        let content = HStack {
            Image(systemName: entry.kind == .folder ? "folder.fill" : "doc.fill")
                .foregroundStyle(entry.kind == .folder ? AnyShapeStyle(.blue) : AnyShapeStyle(.secondary))
            Text(entry.name).lineLimit(1)
            Spacer()
            ProgressView(value: share).frame(width: 80).tint(.blue)
            Text(formatBytes(entry.size)).foregroundStyle(.secondary).monospacedDigit().frame(minWidth: 70, alignment: .trailing)
            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(entry.kind == .folder ? .tertiary : .quaternary)
        }
        .font(.subheadline)
        .padding(.vertical, 2)
        .contentShape(Rectangle())

        if entry.kind == .folder {
            Button { drillInto(entry) } label: { content }
                .buttonStyle(.plain)
                .help("Inspect \(entry.name)")
                .disabled(isAnalyzing)
        } else {
            content
        }
    }
}
