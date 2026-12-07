import AppKit
import SwiftUI

enum MonitorScene {
    /// The main window's scene id. SwiftUI names its NSWindow "<id>" or "<id>-AppWindow-<n>".
    static let mainWindowID = "monitor-main"
    /// `@AppStorage` key for the "Show in menu bar" preference (default on).
    static let showsMenuBarItemKey = "showsMenuBarItem"

    @MainActor static func isMainWindow(_ window: NSWindow) -> Bool {
        guard let identifier = window.identifier?.rawValue else { return false }
        return identifier == mainWindowID || identifier.hasPrefix(mainWindowID + "-")
    }

    @MainActor static var hasMainWindow: Bool {
        NSApp.windows.contains { isMainWindow($0) && ($0.isVisible || $0.isMiniaturized) }
    }

    /// A launch always shows the monitor, unless the app was launched hidden on purpose.
    static func shouldShowMainWindowAtLaunch(hasMainWindow: Bool, isHidden: Bool) -> Bool {
        !hasMainWindow && !isHidden
    }
}

/// Keeps the app (and its sampling) running after the main window is closed, and makes sure
/// a launch shows the main window.
@MainActor
final class MonitorAppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// macOS can relaunch the app with no window, for example when window restoration remembers
    /// that it was closed at quit. Once launch has settled, ask for the window the way a Dock click
    /// does; SwiftUI then opens the single main `Window` (or just activates it if one appeared).
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Hosting unit tests: leave windows alone.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        Task { @MainActor in
            guard MonitorScene.shouldShowMainWindowAtLaunch(hasMainWindow: MonitorScene.hasMainWindow, isHidden: NSApp.isHidden) else { return }
            NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: NSWorkspace.OpenConfiguration())
        }
    }
}

/// Compact menu bar label: a status glyph plus CPU load. The glyph is coloured only when
/// overall health is not okay, using the shared tone; otherwise it is a template image.
struct MenuBarLabel: View {
    @ObservedObject var store: MonitorStore

    private var tone: HealthTone { store.health.worst }

    private var icon: NSImage {
        let name = tone == .okay ? "gauge.with.dots.needle.33percent" : tone.statusSymbolName
        let base = NSImage(systemSymbolName: name, accessibilityDescription: nil) ?? NSImage()
        guard tone > .okay, let tinted = base.withSymbolConfiguration(.init(paletteColors: [NSColor(tone.color)])) else {
            base.isTemplate = true
            return base
        }
        tinted.isTemplate = false
        return tinted
    }

    var body: some View {
        HStack(spacing: 3) {
            Image(nsImage: icon)
            Text(formatPercent(store.snapshot.cpuUsage, digits: 0)).monospacedDigit()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Joe’s Mac Monitor, CPU \(formatPercent(store.snapshot.cpuUsage, digits: 0)), \(store.health.headline)")
    }
}

struct MenuBarPanel: View {
    @ObservedObject var store: MonitorStore
    @Environment(\.openWindow) private var openWindow

    private var snapshot: SystemSnapshot { store.snapshot }
    private var health: SystemHealth { store.health }

    private var memoryValue: String {
        guard snapshot.totalMemory > 0 else { return unavailableValue }
        return "\(formatMemory(snapshot.usedMemory)) · \(formatPercent(snapshot.memoryFraction * 100, digits: 0))"
    }

    private var networkValue: String {
        guard let network = snapshot.network else { return unavailableValue }
        return "↓ \(formatRate(network.receivedPerSecond))  ↑ \(formatRate(network.sentPerSecond))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(health.headline, systemImage: health.worst.statusSymbolName)
                .font(.headline)
                .foregroundStyle(health.worst.color)
                .fixedSize(horizontal: false, vertical: true)
            Divider()
            MenuBarReading(title: "CPU", value: formatPercent(snapshot.cpuUsage), icon: "cpu", tone: health.tone(for: .cpu))
            MenuBarReading(title: "Memory in use", value: memoryValue, icon: "memorychip", tone: health.tone(for: .memory))
            MenuBarReading(title: "Network", value: networkValue, icon: "network")
            if let battery = snapshot.battery {
                MenuBarReading(
                    title: "Battery",
                    value: "\(formatPercent(battery.level, digits: 0)) · \(battery.stateDescription)",
                    icon: battery.symbolName,
                    tone: health.tone(for: .batteryLevel, .batteryHealth)
                )
            }
            MenuBarReading(title: "CPU temperature", value: formatTemperature(snapshot.cpuTemperatureMax), icon: "thermometer.medium")
            Divider()
            Button("Open Joe’s Mac Monitor", action: openMainWindow)
                .keyboardShortcut("o")
            Button("Quit Joe’s Mac Monitor") { NSApplication.shared.terminate(nil) }
                .keyboardShortcut("q")
        }
        .buttonStyle(.borderless)
        .padding(14)
        .frame(width: 310)
    }

    /// Brings an open main window forward, or re-creates it if it was closed.
    private func openMainWindow() {
        NSApp.activate()
        if let window = NSApp.windows.first(where: { MonitorScene.isMainWindow($0) && ($0.isVisible || $0.isMiniaturized) }) {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        } else {
            openWindow(id: MonitorScene.mainWindowID)
        }
    }
}

private struct MenuBarReading: View {
    let title: String
    let value: String
    let icon: String
    var tone: HealthTone = .okay

    var body: some View {
        HStack {
            Label(title, systemImage: icon).foregroundStyle(.secondary)
            Spacer()
            HealthDot(tone: tone)
            Text(value).fontWeight(.medium).monospacedDigit()
                .foregroundStyle(tone > .okay ? AnyShapeStyle(tone.color) : AnyShapeStyle(.primary))
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }
}

struct MonitorSettingsView: View {
    @AppStorage(MonitorScene.showsMenuBarItemKey) private var showsMenuBarItem = true

    var body: some View {
        Form {
            Toggle("Show in menu bar", isOn: $showsMenuBarItem)
            Text("Shows CPU load and overall health in the menu bar. Joe’s Mac Monitor keeps recording while its window is closed.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
        .frame(width: 380)
    }
}
