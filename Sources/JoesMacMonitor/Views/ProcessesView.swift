import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ProcessesView: View {
    let processes: [ProcessInfoRow]
    let updated: Date?
    let canRequestQuit: (Int) -> Bool
    let requestQuit: (Int) -> Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            PageHeader(title: "Processes", subtitle: "Live process activity, resource use, and inspection")
            ProcessPanel(processes: processes, updated: updated, canRequestQuit: canRequestQuit, requestQuit: requestQuit)
        }
    }
}

private struct ProcessPanel: View {
    let processes: [ProcessInfoRow]
    let updated: Date?
    let canRequestQuit: (Int) -> Bool
    let requestQuit: (Int) -> Bool
    @AppStorage("processes.groupByApp") private var groupByApp = true
    @State private var query = ""
    @State private var sortOrder = [KeyPathComparator(\ProcessTableRow.cpu, order: .reverse)]
    @State private var selection = Set<ProcessTableRowID>()
    @State private var showingQuitConfirmation = false
    @State private var actionMessage: String?
    @State private var inspection: ProcessInspection?

    private var matchingProcesses: [ProcessInfoRow] {
        processes.filter { processMatches($0, query: query) }
    }

    private var visibleRows: [ProcessTableRow] {
        sortedProcessRows(processTableRows(matchingProcesses, grouped: groupByApp), using: sortOrder)
    }

    /// Looked up in the unfiltered rows so a selection survives typing in the filter.
    private var selectedRow: ProcessTableRow? {
        guard let id = selection.first else { return nil }
        return processRow(withID: id, in: processTableRows(processes, grouped: groupByApp))
    }

    /// Only real process rows can be inspected or asked to quit; app groups cannot.
    private var selectedProcess: ProcessInfoRow? {
        guard case .process(let pid) = selection.first else { return nil }
        return processes.first { $0.pid == pid }
    }

    var body: some View {
        let rows = visibleRows
        let countLabel = processCountLabel(
            total: processes.count,
            matching: query.isEmpty ? processes.count : matchingProcesses.count,
            topLevelRows: rows.count,
            isFiltering: !query.isEmpty,
            grouped: groupByApp
        )
        VStack(alignment: .leading, spacing: 10) {
            header(countLabel: countLabel)
            TextField("Filter by process, app name, or PID", text: $query)
                .textFieldStyle(.roundedBorder)
            Text("CPU is measured over the last 5-second sample (100% = one core). Energy Impact is a 0–100 score derived from each process’s measured energy use over the same sample; it is not Apple’s Activity Monitor score. Disk read and write are bytes per second over the same sample. Energy and disk figures are unavailable (—) for processes owned by other users and until a second sample exists. Group rows sum the measured values of their processes.")
                .font(.caption)
                .foregroundStyle(.secondary)
            if let selectedRow {
                selectionBar(for: selectedRow)
                if selectedProcess != nil, let inspection { ProcessInspectorPanel(inspection: inspection) }
            }
            if rows.isEmpty {
                Text(processes.isEmpty ? "Reading processes…" : "No processes match that filter.")
                    .font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 10)
            } else {
                processTable(rows)
            }
        }
        .monitorPanel()
        .confirmationDialog("Quit \(selectedProcess?.name ?? "this app")?", isPresented: $showingQuitConfirmation, titleVisibility: .visible) {
            Button("Quit", role: .destructive) { confirmQuit() }
        } message: {
            Text("The app receives a normal quit request and may ask to save changes. Nothing is force-quit.")
        }
        .alert("Process action", isPresented: Binding(get: { actionMessage != nil }, set: { if !$0 { actionMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(actionMessage ?? "")
        }
        .onChange(of: selection) { _, _ in
            inspection = selectedProcess.map { inspectProcess(pid: $0.pid) }
        }
    }

    private func header(countLabel: String) -> some View {
        HStack {
            Label("Processes", systemImage: "list.bullet.rectangle").font(.headline)
            Spacer()
            Toggle("Group by app", isOn: $groupByApp)
                .toggleStyle(.checkbox)
                .help("Collapse an app’s helper processes under the app, and identical executables (for example many node or zsh instances) into one row")
            Text(countLabel)
                .font(.caption).foregroundStyle(.secondary)
            if let updated {
                Text("· updated \(updated, style: .relative) ago").font(.caption).foregroundStyle(.tertiary)
            }
        }
    }

    private func selectionBar(for row: ProcessTableRow) -> some View {
        let quittable = row.pid.map(canRequestQuit) ?? false
        let revealURL = row.revealURL
        return HStack {
            Label(selectionTitle(for: row), systemImage: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Reveal in Finder") {
                if let revealURL { NSWorkspace.shared.activateFileViewerSelecting([revealURL]) }
            }
            .buttonStyle(.bordered)
            .disabled(revealURL == nil)
            .help(revealURL == nil ? "The executable path of this process is unknown." : "Show the app or executable in Finder")
            Button("Quit…", role: .destructive) { showingQuitConfirmation = true }
                .buttonStyle(.bordered)
                .disabled(!quittable)
                .help(quitHelp(for: row, quittable: quittable))
        }
    }

    private func selectionTitle(for row: ProcessTableRow) -> String {
        guard let pid = row.pid else { return "Selected: \(row.name) (\(String(row.processCount)) processes)" }
        return "Selected: \(row.name) (PID \(String(pid)))"
    }

    private func quitHelp(for row: ProcessTableRow, quittable: Bool) -> String {
        if row.isGroup { return "Groups cannot be quit. Expand the group and select a single app process." }
        if quittable { return "Request that the selected app quits" }
        return "Only apps can be asked to quit. Background and system processes are never terminated from here."
    }

    private func confirmQuit() {
        guard let selectedProcess else { return }
        actionMessage = requestQuit(selectedProcess.pid)
            ? "Quit request sent to \(selectedProcess.name)."
            : "This process cannot be quit from Joe’s Mac Monitor."
    }

    private func processTable(_ rows: [ProcessTableRow]) -> some View {
        Table(rows, children: \.children, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("Process", value: \.name) { row in ProcessNameCell(row: row) }
                .width(min: 180, ideal: 240)
            // Verbatim: a localized Int would add grouping separators (e.g. 86'732).
            TableColumn("PID", value: \.pidSort) { row in Text(verbatim: row.pid.map(String.init) ?? "").monospacedDigit() }
                .width(min: 64, ideal: 76)
            TableColumn("CPU", value: \.cpu) { row in Text(formatPercent(row.cpu)).monospacedDigit() }
                .width(min: 66, ideal: 78)
            TableColumn("CPU time", value: \.cpuTime) { row in Text(formatCPUTime(row.cpuTime)).monospacedDigit() }
                .width(min: 80, ideal: 94)
            TableColumn("Energy impact", value: \.energyImpactSort) { row in Text(formatEnergyImpact(row.energyImpact)).monospacedDigit() }
                .width(min: 96, ideal: 108)
            TableColumn("Memory", value: \.memory) { row in Text(formatBytes(row.memory)).monospacedDigit() }
                .width(min: 84, ideal: 100)
            TableColumn("Disk read", value: \.diskReadSort) { row in Text(formatRate(row.diskReadPerSecond)).monospacedDigit() }
                .width(min: 84, ideal: 100)
            TableColumn("Disk write", value: \.diskWriteSort) { row in Text(formatRate(row.diskWritePerSecond)).monospacedDigit() }
                .width(min: 84, ideal: 100)
        }
        .frame(minHeight: 420, idealHeight: 480, maxHeight: 540)
    }
}

private func formatEnergyImpact(_ value: Double?) -> String {
    guard let value else { return unavailableValue }
    return value.formatted(.number.precision(.fractionLength(1)))
}

private struct ProcessNameCell: View {
    let row: ProcessTableRow

    var body: some View {
        HStack(spacing: 6) {
            Image(nsImage: ProcessIconCache.icon(forBundle: row.bundlePath))
                .resizable()
                .frame(width: 16, height: 16)
                .accessibilityHidden(true)
            Text(verbatim: row.displayName).lineLimit(1)
        }
    }
}

/// App icons keyed by bundle path, so NSWorkspace is asked once per app rather than per row per refresh.
@MainActor
private enum ProcessIconCache {
    private static var appIcons: [String: NSImage] = [:]
    private static let executableIcon = NSWorkspace.shared.icon(for: .unixExecutable)

    static func icon(forBundle bundlePath: String?) -> NSImage {
        guard let bundlePath else { return executableIcon }
        if let cached = appIcons[bundlePath] { return cached }
        let icon = NSWorkspace.shared.icon(forFile: bundlePath)
        appIcons[bundlePath] = icon
        return icon
    }
}

private struct ProcessInspectorPanel: View {
    let inspection: ProcessInspection
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Label("Process details", systemImage: "checkmark.seal").font(.caption.weight(.medium))
            HStack { Text("Signature").foregroundStyle(.secondary); Spacer(); Text(inspection.signature.label) }
            HStack { Text("User").foregroundStyle(.secondary); Spacer(); Text(inspection.user ?? "Unavailable") }
            HStack { Text("Parent PID").foregroundStyle(.secondary); Spacer(); Text(verbatim: inspection.parentPID.map(String.init) ?? "Unavailable") }
            if let path = inspection.executablePath {
                Text(path).font(.caption2.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
        }
        .font(.caption)
        .padding(12)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
    }
}
