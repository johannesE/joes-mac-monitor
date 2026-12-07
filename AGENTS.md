# Joe’s Mac Monitor — session guide

Keep this file current whenever a session reveals a lasting implementation, testing, or product decision.

## Product contract

- This is a native macOS SwiftUI monitor, intended to be more useful than Activity Monitor without requesting broad file/media permissions.
- Never terminate other applications or processes during testing. The user explicitly asked for this.
- CPU temperature and fan readings use the bundled SMC bridge; absence must display as unavailable, never as a fabricated zero.
- Process energy impact is a sampled, derived 0–100 score, not Apple’s private Activity Monitor score. Keep that explanation near the table.
- CPU utilisation is normalized to 0–100 as the average across active cores; never show a summed per-core percentage as system load.
- Power must report charging state, macOS’s time-to-full estimate when available, and measured SMC amperage × voltage rate when available. Show an honest estimating/unavailable state otherwise.
- Process actions must be user-selected and confirmation-gated. Use `NSRunningApplication.terminate()` only; never force-quit or terminate the monitor itself during normal operation or testing.
- Longer chart ranges unlock only once recorded history (this session plus restored history) spans the range. Time with no recording, such as while the app was closed, is a real gap: charts break the line there (`segmentedSamples`, 3× the expected spacing) and never draw a connecting segment. Do not imply unavailable historical data.
- History persistence: `HistoryArchive` saves CPU, memory, GPU, network and CPU-temperature history as 30-second buckets to Application Support/<bundle id>/history.json every 5 minutes and on quit, and loads the last 24 h at start. New series are optional fields so older files still decode. A corrupt or unreadable file is ignored and replaced, never fatal. Persistence is off under XCTest.
- The App owns the single `MonitorStore` and starts it at launch; the window and the `MenuBarExtra` share it. The main window is a single-instance `Window` scene (never a `WindowGroup`), so asking for it never duplicates it. Every launch shows it unless the app was launched hidden: `MonitorAppDelegate.applicationDidFinishLaunching` asks for it the way a Dock click does when macOS starts the app without a window. Closing the window does not quit. The menu bar Quit button is the only code path that terminates the monitor, and only on a user click. "Show in menu bar" is `@AppStorage("showsMenuBarItem")`, default on, set in Settings.
- Memory health follows the kernel's memory-pressure level, never the in-use fraction, which stays displayed as context.
- The sidebar health line opens a popover listing every finding; each finding opens its page. Do not make it jump silently.
- Network charts always retain separate incoming and outgoing series. When outbound traffic is zero, preserve a visible dashed baseline and live legend value rather than implying that the series is missing.
- Folder enumeration can be expensive. Run it in a detached task, expose an analysing state, disable competing drilldown actions, and discard a cancelled scan’s result.

## Visual health language

- Green means healthy / okay.
- Yellow means watch; orange means elevated; red means urgent.
- Blue, indigo, mint, and purple are allowed only for non-health categories or series identification (for example incoming vs outgoing network lines, purple GPU, indigo memory in use). Never use them to imply a health state.
- Apply shared `HealthTone` thresholds to status surfaces; do not create ad-hoc alert colors.

## Code map

- `JoesMacMonitorApp.swift`: app entry, window, sidebar, and section routing only.
- `MonitorStore.swift`: the `@MainActor` store. Samples every 2 s; processes every 5 s and sensors every 4 s on detached tasks. Owns history, health, folder analysis, and the briefing.
- `MonitorModels.swift`: `HealthTone`, navigation/time-range types, `ThermalPressure`, `BatteryReading`, `SystemSnapshot`. Optional snapshot fields mean "not measured yet"; never default them to zero.
- `SystemHealth.swift`: the only place thresholds live (`HealthThresholds`) and the shared assessment used by the sidebar, Overview, and briefing.
- `MetricHistory.swift`: 24-hour in-session history. Charts receive `samples(for:)`, which returns raw Live samples and bucket averages for 1h/24h. Never hand a chart the raw 24-hour array.
- `MonitorBriefing.swift`: on-device briefing plus `briefingContext`/`localBriefing` (pure, tested).
- `Formatting.swift`: shared formatters. Missing values render as `—`/"Unavailable". Show PIDs with `Text(verbatim:)` or `String(pid)`; localized Int interpolation adds grouping separators.
- `Metrics/`: sampling, one concern per file (`SystemMetrics`, `NetworkMetrics`, `NetworkInsights`, `BatteryMetrics`, `ProcessMetrics`, `SensorMetrics`, `ProcessInspection`, `StorageInsights`). Keep OS calls thin and put parsing in pure functions with tests.
- `HistoryArchive.swift`: on-disk history format and file I/O (pure decode, tested).
- `ProcessGrouping.swift`: pure grouping for the Processes table. Group key = outermost `.app` bundle, otherwise the full executable path (a bare `ps` name when no path is known). A key with one process stays a plain row. Group rows sum only measured values ("—" if none) and never offer Quit; Quit and inspection apply only to real process rows. Reveal in Finder selects the outermost app bundle, else the executable.
- `Views/MenuBarView.swift`: menu bar label and panel, Settings view, `MonitorScene` ids, and the app delegate. Process icons come from the main-actor `ProcessIconCache` in `ProcessesView.swift`, keyed by bundle path; never call `NSWorkspace` per row per refresh.
- `Metrics/MemoryMetrics.swift` (pressure, breakdown, swap) and `Metrics/GPUMetrics.swift` (IOAccelerator utilisation). MonitorStore also keeps `memoryHistory` and `gpuHistory`, appended every 2 s.
- `Views/`: one file per screen plus `Components.swift` (`monitorPanel`, `PageHeader`, rows/tiles) and `Charts.swift`.
- `Resources/AppIcon.icon`: the app icon (Icon Composer format, SVG layers in `Assets/`; `ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon`). SwiftPM excludes it. Its arc uses the health colours, so keep it in step with `HealthTone`. App UI uses SF Symbols, not bitmap illustrations.
- `Sources/SMCBridge/`: the C SMC fan bridge as its own target (SwiftPM cannot mix C and Swift). Preserve its no-sudo behavior. Xcode reaches it through the bridging header; SwiftPM through `import SMCBridge`.
- The Xcode project uses folder-synchronized groups. Do not add per-file entries to `project.pbxproj`.
- Chart hover code uses `ChartProxy.plotFrame`; do not reintroduce deprecated `plotAreaFrame` usage.
- `NetworkInsights.swift` reports only the primary local interface, address, and link facts using public APIs. Per-process socket attribution, connection history, and blocking require Endpoint Security or a Network Extension; never fabricate these capabilities.
- `ProcessInspection.swift` reads local process identity and static signature status only. It must not attach to, modify, or terminate a process.
- `StorageInsights.swift` is the chosen-folder-only inspector for largest files and folders. Keep its cancellation and privacy boundary intact; "Up one level" never climbs above the folder the user chose.

## Measurement facts (verified on Apple silicon)

- `proc_pid_rusage` CPU times are Mach absolute-time ticks (125/3 ns), not nanoseconds. Convert with `machTicksToSeconds`.
- libproc (`proc_pid_rusage`, `proc_pidinfo`) cannot read processes owned by other users; `ps` can. Keep `ps` for enumeration and as the fallback.
- getifaddrs `if_data` byte counters are 32-bit. Use the `NET_RT_IFLIST2` sysctl (`if_data64`) for throughput.
- getifaddrs returns one record per address family per interface. Combine all records for an interface; do not take the first.
- `kern.memorystatus_vm_pressure_level` is an Int32: 1 normal, 2 warning, 4 critical. `vm.swapusage` is a 32-byte `xsw_usage`. Breakdown from `HOST_VM_INFO64`: app = internal − purgeable, wired, compressed = `compressor_page_count`, cached files = `external_page_count`. Page size on Apple silicon is 16 KB.
- GPU utilisation: `IOAccelerator` → `PerformanceStatistics` → "Device Utilization %" (and "Renderer Utilization %"). No permissions. Report the busiest accelerator; nil when absent.
- AppleSmartBattery "InstantAmperage"/"Amperage" are signed mA (negative while discharging); `ioreg` prints them as wrapped UInt64, NSNumber returns the signed value. Prefer InstantAmperage. Measured power = |mA × mV| / 1e6 W; nil, never 0, when unavailable.
- Per-process disk I/O: rusage `ri_diskio_bytesread`/`ri_diskio_byteswritten` as interval rates; nil on the first sample, on a counter decrease (PID reuse), and for other users' processes.

## Verification

Build with:

`xcodebuild -project JoesMacMonitor.xcodeproj -scheme "Joe's Mac Monitor" -configuration Debug -derivedDataPath /private/tmp/joes-mac-monitor-derived CODE_SIGNING_ALLOWED=NO build`

Launch verification must use the freshly built app. If an earlier app instance is running, do not kill it. Screenshot tools resolve the app by bundle ID, so to inspect a new build beside a running one, build a copy with `PRODUCT_BUNDLE_IDENTIFIER=com.johannese.joesmacmonitor.verify` into a separate derived-data path and launch that.

Run all tests with:

`xcodebuild -project JoesMacMonitor.xcodeproj -scheme "Joe's Mac Monitor" -derivedDataPath /private/tmp/joes-mac-monitor-derived CODE_SIGNING_ALLOWED=NO test`
