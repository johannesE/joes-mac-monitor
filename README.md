<p align="center"><img src="docs/images/app-icon.png" width="128" alt="Joe's Mac Monitor icon: a gauge in green, yellow, orange and red"></p>

# Joe's Mac Monitor

A native macOS monitor built with SwiftUI. It keeps the important signals together: CPU and GPU load, memory pressure and memory in use, processes (grouped by app), network throughput, battery charge, health and power draw, CPU temperature and fans, thermal pressure, and storage, including an opt-in folder size inspector. A menu bar item shows the essentials when the window is closed.

<p align="center">
  <img src="docs/images/overview.jpg" width="49%" alt="Overview page with the Mac briefing and resource rows">
  <img src="docs/images/cpu-memory.jpg" width="49%" alt="CPU and Memory page with the live CPU chart">
</p>

## Run

Open `JoesMacMonitor.xcodeproj` in Xcode and press Run. This creates a normal macOS `.app` with the bundle identifier `com.johannese.joesmacmonitor`. Tests run from Xcode or with:

```sh
xcodebuild -project JoesMacMonitor.xcodeproj -scheme "Joe's Mac Monitor" -derivedDataPath /private/tmp/joes-mac-monitor-derived CODE_SIGNING_ALLOWED=NO test
```

A Swift package is also included for command-line builds (no tests):

```sh
swift run JoesMacMonitor
```

The Xcode project uses folder-synchronized groups, so new files under `Sources/` and `Tests/` are picked up without editing the project file.

## Notes

- Metrics refresh every two seconds; processes every five seconds; CPU temperature and fans every four seconds.
- Missing readings show `—` or "Unavailable". The app never substitutes zero for a value it has not measured.
- Status colours are shared: green okay, yellow watch, orange elevated, red urgent. Thresholds live in `SystemHealth.swift`.
- CPU temperature comes from the CPU die sensors exposed through IOHIDEventSystem, and fan speeds from the SMC, both without administrator rights. When a Mac does not expose them, the app says so.
- Process CPU % is measured over each 5-second sample (100% = one core). Energy Impact is a derived score, not Apple's Activity Monitor value.
- The app does not scan Documents, Photos, Music, Movies, Desktop, or Library at launch. Folder analysis is opt-in and stays inside the folder you choose.
- Battery health is reported when macOS exposes it through IOKit. Desktop Macs show a no-battery state instead.
- Memory health follows macOS's memory-pressure level, not the share of memory in use. The CPU & Memory page also shows swap and a memory breakdown.
- GPU utilisation comes from the graphics driver's IOAccelerator statistics; Macs that do not report it show "Unavailable".
- On battery, power draw is measured from the battery's current and voltage.
- History (CPU, memory, GPU, network, CPU temperature) is saved every five minutes and on quit, and the last 24 hours are restored at launch. Time the app was not running shows as a gap in the charts.
- Processes with the same app bundle or executable are grouped into one expandable row. Turn grouping off with the toggle above the table.
- Closing the window keeps the monitor running in the menu bar. Quit from the menu bar item; hide the item in Settings.
- The included system-settings buttons use macOS deep links where available.
- The app icon is an Icon Composer file, `Sources/JoesMacMonitor/Resources/AppIcon.icon`, built from two SVG layers (gauge and needle). Xcode compiles it into the Liquid Glass icon and a classic `.icns` for macOS 14 and 15.
