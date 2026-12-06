# Functional audit — Joe's Mac Monitor

Scope: static review of `Sources/JoesMacMonitor/JoesMacMonitorApp.swift` after the process-scan startup fix. No source files changed by this audit.

## Must fix before calling it an Activity Monitor

1. **Correct network totals.** `networkTotals()` currently adds `ifa_data` for every address record. An interface commonly has a link, IPv4, and IPv6 record, which can multiply byte totals and interface count. Count only records where `ifa_addr?.pointee.sa_family == AF_LINK`; exclude loopback there. Keep a per-interface name set for the interface count. Bootstrap `lastNetwork` on the first refresh so startup does not report all lifetime traffic as a two-second rate.

   Test: compare the app's receive/send rates to Activity Monitor's Network tab while downloading a known file; disconnect Wi-Fi and ensure the count drops to the remaining active link(s).

2. **Give 1h/24h an honest contract.** The selector filters RAM-only samples. It therefore cannot show an hour/day until the app has remained open that long and loses all data at relaunch. Either persist a bounded ring buffer to Application Support/UserDefaults (timestamp + CPU/network/battery samples), or label ranges as “session history” and show `Collecting since 14:32` plus an empty-state chart. Persisting 24h at a 2-second cadence is ~43,200 samples/metric—fine as a compressed/downsampled rolling buffer, not ideal as raw UserDefaults JSON. A pragmatic design is 2-second Live samples for 5 minutes, 30-second aggregates to 24 hours.

   Test: switch ranges at 30 seconds, relaunch, then verify the app accurately communicates what history exists rather than making 1h/24h look operational when empty.

3. **Use real memory pressure, not “used RAM / physical RAM.”** `memoryFraction` uses active + wired + compressed pages and labels the result “Memory pressure.” Those are unrelated concepts: macOS memory pressure is based on availability/compression/swap behavior. Rename the field to `Memory in use`, or compute and display free, compressed, and swap used separately. The requested `used / physical` display is correct; the percentage must not be branded as pressure.

   Test: create memory load and compare the wording/value to macOS Activity Monitor's Memory Pressure graph; avoid presenting a green/yellow/red health claim from the fraction.

4. **Throttle the process scan and report its status.** The background `/bin/ps` call is now safe for startup but runs again immediately after each completion—normally every two seconds. Throttle to 5 seconds, preserve the last successful list on failure, and surface a quiet “Updated just now” label. Avoid a new `Process` every refresh where possible. CPU from `ps pcpu` is a sampled/lifetime scheduler percentage rather than a delta owned by this app; label it simply CPU and do not promise per-interval precision.

   Test: leave the app open for ten minutes; verify no growing process count, no UI hitch, and CPU use remains low in Activity Monitor.

5. **Make folder analysis cancellable and truthful.** The UI says “immediate contents,” while `directorySize` recursively walks every chosen child directory, skips direct files, and has no cancellation/progress. For a home folder it can take a long time. Either: (a) show direct items only and compute directory sizes asynchronously with progress/cancel; or (b) change the copy to “recursive scan of the selected folder's top-level folders.” Include direct files as an “Files” entry.

   Test: choose a large directory, cancel or navigate away, and ensure the app stays responsive and no additional privacy prompts occur.

## High-value monitoring additions

6. **CPU temperature needs a dedicated sensor strategy.** The current text correctly avoids fabrication, but “Power & Heat” implies it. Do not use battery temperature as a CPU proxy. Add CPU package/SoC temperature only through a tested sensor provider with an explicit availability state. This machine exposes AppleARM PMU temperature sensor services in IORegistry, but the public data APIs only expose thermal pressure; a private IOKit/HID path or a privileged helper must be validated per hardware/OS. The view should say “CPU sensor unavailable on this Mac” rather than generic API explanation when unavailable.

7. **Separate CPU and memory chart signals.** `ActivityField` accepts `memory` but no longer uses it. Render CPU as the primary line; add a memory-used / physical-memory overlay or a companion compact chart. That makes the CPU & Memory page materially more useful.

8. **Show network in and out, not only incoming.** The app already calculates upload rate but charts only download. Add two clearly-labelled lines, with a shared MB/s y-axis and hover values for both directions. Keep the current live receive/send tiles.

9. **Improve storage facts.** `systemFreeSize` can be misleading on APFS; label it “Available” unless confirmed as truly free. Display capacity, used, available, and used percentage. The drive name is hard-coded `Macintosh HD`; obtain the mounted volume's display name or call it “Startup disk.”

10. **Battery data must distinguish condition from level.** The gauge is level; health is a reading. Add charge state/time remaining when `IOPS` provides them and use `“Charging”/“On battery”` rather than raw power-source values. Keep health as maximum capacity ÷ design capacity with an availability fallback.

## Interaction and resilience

11. **Useful empty/loading states.** Initial snapshot values appear as `0 active cores`, `Zero kB free`, etc. Use `—` and an unobtrusive “Reading system…” state until the first refresh has completed. The graph should render a single point/“Collecting first sample” without misleading axes.

12. **Repair scrolling at narrow/small window sizes.** Several pages have tall stacked content but no enclosing ScrollView. At the declared 680px minimum height the Process panel / battery graph can fall below the window. Wrap detail content in a `ScrollView` with a constrained readable max width.

13. **Remove stale code and warnings.** `graphPoints` and `ActivityField.memory` are unused. Replace deprecated `proxy.plotAreaFrame` with `proxy.plotFrame` (with optional handling) to keep a clean build. This is low risk and makes CI signal meaningful.

14. **Accessibility and discoverability.** The process filter has no result count; add “N of M processes.” Keep sortable headings as actual buttons/controls (not only the segmented picker). Add accessibility labels to charts that include latest value, unit, range, and hover help.

## Suggested delivery order

1. Network accuracy/bootstrap + no-data UI.
2. Memory wording/counter corrections + CPU/memory and bidirectional network charts.
3. Process throttle/status + scroll/responsive behavior.
4. Storage/battery detail quality + cancellable folder analysis.
5. Validated CPU sensor provider; show an explicit sensor-availability state if unavailable.

## Regression checklist

- Cold start: window renders in under one second and never waits for process enumeration.
- Navigate each sidebar page after a fresh launch; no zeros masquerading as valid data.
- Live/1h/24h selector changes visible sample domain and explains unavailable history.
- Compare CPU, RAM, network rates, disk capacity and battery level/health against Activity Monitor/System Settings.
- Search by known PID and name; toggle CPU/memory sort; no process-control action is present.
- Choose/cancel a large folder and verify no automatic Documents/Desktop/Media permission request.
- Test light, dark and system appearances; resize to min window height and verify content remains reachable.
