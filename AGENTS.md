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
- Longer chart ranges are disabled until enough in-session history exists. Do not imply unavailable historical data.
- Network charts always retain separate incoming and outgoing series. When outbound traffic is zero, preserve a visible dashed baseline and live legend value rather than implying that the series is missing.
- Folder enumeration can be expensive. Run it in a detached task, expose an analysing state, disable competing drilldown actions, and discard a cancelled scan’s result.

## Visual health language

- Green means healthy / okay.
- Yellow means watch; orange means elevated; red means urgent.
- Blue, indigo, mint, and purple are allowed only for non-health categories or series identification (for example incoming vs outgoing network lines). Never use them to imply a health state.
- Apply shared `HealthTone` thresholds to status surfaces; do not create ad-hoc alert colors.

## Code map

- `Sources/JoesMacMonitor/JoesMacMonitorApp.swift`: SwiftUI screens, charts, and `MonitorStore` orchestration.
- `Sources/JoesMacMonitor/MonitorModels.swift`: shared view/store data models and navigation/time-range types.
- `Sources/JoesMacMonitor/SystemMetrics.swift`: hardware and OS sampling (CPU, memory, storage, network, processes, SMC fans, battery).
- `SMCReader.c`: direct SMC fan bridge. Preserve its no-sudo behavior.
- Chart hover code uses `ChartProxy.plotFrame`; do not reintroduce deprecated `plotAreaFrame` usage.
- `NetworkInsights.swift` reports only the primary local interface, address, and link facts using public APIs. Per-process socket attribution, connection history, and blocking require Endpoint Security or a Network Extension; never fabricate these capabilities.
- `ProcessInspection.swift` reads local process identity and static signature status only. It must not attach to, modify, or terminate a process.
- `StorageInsights.swift` is the chosen-folder-only inspector for largest files and folders. Keep its cancellation and privacy boundary intact.

## Verification

Build with:

`xcodebuild -project JoesMacMonitor.xcodeproj -scheme "Joe's Mac Monitor" -configuration Debug -derivedDataPath /private/tmp/joes-mac-monitor-derived CODE_SIGNING_ALLOWED=NO build`

Launch verification must use the freshly built app. If an earlier app instance is running, do not kill it; ask the user to relaunch or use a new build only when safe.

Run all tests with:

`xcodebuild -project JoesMacMonitor.xcodeproj -scheme "Joe's Mac Monitor" -derivedDataPath /private/tmp/joes-mac-monitor-derived CODE_SIGNING_ALLOWED=NO test`
