import SwiftUI

@main
struct JoesMacMonitorApp: App {
    @NSApplicationDelegateAdaptor(MonitorAppDelegate.self) private var appDelegate
    /// One store and one sampling timer, shared by the window and the menu bar item.
    @StateObject private var store: MonitorStore
    @AppStorage(MonitorScene.showsMenuBarItemKey) private var showsMenuBarItem = true

    init() {
        let store = MonitorStore()
        store.start() // Sample from launch, not only once a window appears.
        _store = StateObject(wrappedValue: store)
    }

    var body: some Scene {
        // A single-instance Window: asking for it (launch, Dock click, menu bar) can never duplicate it.
        Window("Joe’s Mac Monitor", id: MonitorScene.mainWindowID) {
            MonitorWindow(store: store)
                .frame(minWidth: 980, minHeight: 680)
        }
        .windowStyle(.hiddenTitleBar)

        MenuBarExtra(isInserted: $showsMenuBarItem) {
            MenuBarPanel(store: store)
        } label: {
            MenuBarLabel(store: store)
        }
        .menuBarExtraStyle(.window)

        Settings {
            MonitorSettingsView()
        }
    }
}

private struct MonitorWindow: View {
    @ObservedObject var store: MonitorStore
    @State private var selection: MonitorSection = .overview
    @State private var range: TimeRange = .live

    var body: some View {
        NavigationSplitView {
            Sidebar(selection: $selection, health: store.health)
                .navigationSplitViewColumnWidth(min: 205, ideal: 220, max: 240)
        } detail: {
            ScrollView {
                detail
                    .frame(maxWidth: 1180, alignment: .topLeading)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .padding(24)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .alert("Folder analysis", isPresented: Binding(get: { store.folderError != nil }, set: { if !$0 { store.folderError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(store.folderError ?? "")
        }
    }

    @ViewBuilder private var detail: some View {
        switch selection {
        case .overview:
            OverviewView(snapshot: store.snapshot, health: store.health, briefing: store.briefing, selectSection: { selection = $0 })
        case .cpu:
            CPUView(snapshot: store.snapshot, history: store.cpuHistory, gpuHistory: store.gpuHistory, memoryHistory: store.memoryHistory, range: $range)
        case .processes:
            ProcessesView(processes: store.snapshot.processes, updated: store.snapshot.processesUpdated, canRequestQuit: store.canRequestQuit, requestQuit: store.requestQuit)
        case .network:
            NetworkView(snapshot: store.snapshot, history: store.networkHistory, range: $range)
        case .power:
            PowerView(battery: store.snapshot.battery, health: store.health)
        case .thermal:
            ThermalView(snapshot: store.snapshot, history: store.cpuTemperatureHistory, range: $range)
        case .storage:
            StorageView(
                storage: store.snapshot.storage,
                tone: store.health.tone(for: .storage),
                drilldown: store.folderDrilldown,
                isAnalyzing: store.isAnalyzingFolder,
                canGoUp: store.canAnalyzeParentFolder,
                chooseFolder: store.chooseFolderForAnalysis,
                drillInto: store.analyzeFolder,
                goUp: store.analyzeParentFolder
            )
        }
    }
}

private struct Sidebar: View {
    @Binding var selection: MonitorSection
    let health: SystemHealth

    var body: some View {
        List(selection: $selection) {
            Section {
                ForEach(MonitorSection.allCases) { item in
                    Label(item.rawValue, systemImage: item.icon).tag(item)
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .top) {
            HStack(spacing: 7) {
                Image(systemName: "scope").foregroundStyle(.blue)
                Text("Joe’s Mac Monitor").font(.headline)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
        }
        .safeAreaInset(edge: .bottom) {
            SidebarStatus(health: health, selection: $selection)
                .padding(10)
        }
    }
}

/// The sidebar health line. Clicking it lists every finding; choosing one opens its page.
private struct SidebarStatus: View {
    let health: SystemHealth
    @Binding var selection: MonitorSection
    @State private var showingFindings = false
    @State private var isHovering = false

    var body: some View {
        Button {
            showingFindings.toggle()
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Label(health.headline, systemImage: health.worst.statusSymbolName)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 4)
                if !health.findings.isEmpty {
                    Image(systemName: "chevron.up").font(.caption2.weight(.semibold))
                }
            }
            .font(.caption)
            .foregroundStyle(health.worst.color)
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(isHovering && !health.findings.isEmpty ? Color.primary.opacity(0.07) : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(health.findings.isEmpty)
        .onHover { isHovering = $0 }
        .help(health.findings.isEmpty ? health.headline : "Show what needs attention")
        .accessibilityHint(health.findings.isEmpty ? "" : "Lists each item that needs attention")
        .popover(isPresented: $showingFindings, arrowEdge: .top) {
            HealthFindingsList(findings: health.findings) { finding in
                selection = finding.metric.section
                showingFindings = false
            }
        }
        .onChange(of: health.findings.isEmpty) { _, isEmpty in
            if isEmpty { showingFindings = false }
        }
    }
}

struct HealthFindingsList: View {
    let findings: [HealthFinding]
    let open: (HealthFinding) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Needs attention").font(.headline).padding(.horizontal, 8).padding(.bottom, 4)
            ForEach(findings) { finding in
                Button { open(finding) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: finding.tone.statusSymbolName).foregroundStyle(finding.tone.color)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(finding.summary)
                            Text("Open \(finding.metric.section.rawValue)").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 12)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .frame(minWidth: 280)
    }
}
