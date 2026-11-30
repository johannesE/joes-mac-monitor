# Joe's Mac Monitor

A native macOS monitor built with SwiftUI. It keeps the important signals together: CPU and memory pressure, network throughput, battery charge and health, thermal state, storage, and the largest folders on disk.

## Run

Open `Package.swift` in Xcode and press Run, or use:

```sh
swift run
```

## Notes

- Metrics refresh every two seconds.
- Appearance follows macOS by default. Use the toolbar appearance button to choose Light or Dark explicitly; the selection persists.
- The app does not scan Documents, Photos, Music, Movies, Desktop, or Library at launch. Folder analysis is opt-in: choose a folder from the in-app picker when you want to inspect it.
- Battery health is reported when macOS exposes it through IOKit. Desktop Macs show an unavailable state instead.
- Temperature sensors are not publicly exposed consistently by macOS. The app reports the public thermal state and never invents a sensor reading.
- The included system-settings buttons use macOS deep links where available.
