# Joe's Mac Monitor — design and interaction audit

## Design direction

This should feel like a calm, tactile *instrument console* for a Mac, not a generic analytics dashboard. The user’s job is to notice a problem in seconds, then inspect the responsible resource or process with confidence.

**Tokens**

- Base: use the system `windowBackgroundColor` / `controlBackgroundColor` rather than custom near-black surfaces.
- Signal blue: `#0A84FF` for navigation and neutral activity.
- Caution amber: `#FF9F0A` only for threshold crossings and heat/power attention.
- Healthy mint: `#30D158` only for healthy state, never as a second decorative accent.
- Neutral ink: primary/secondary system labels. No purple storage fill: it competes with state colours and has no semantic meaning.
- Type: SF Pro throughout; `rounded` only for one big live value (not every heading). Use `.monospacedDigit()` exclusively for changing numerical values.

**Layout concept**

```
┌sidebar────┬──── status strip / data freshness ─────────────────────┐
│ Overview  │ CPU & Memory                      [Live | 1h | 24h]     │
│ CPU...    │  24% CPU     14.3 / 32 GB memory     Nominal            │
│ Network   │ ┌──────────── annotated time-series ─────────────────┐ │
│ Power     │ └────────────────────────────────────────────────────┘ │
│ Storage   │ Processes                                    filter ⌕   │
│           │  name / PID        CPU                 memory           │
└───────────┴────────────────────────────────────────────────────────┘
```

One live status strip, then a large primary inspection surface, then the related table/list. Align all major content to a shared left edge. Avoid a separate rounded container for every component.

## Audit findings and precise fixes

### 1. The overview is not an overview

It presently duplicates the CPU chart and then places unrelated Process and Folder panels side by side. This forces users to decode a dashboard instead of answering “what needs attention?”

**Change:** replace the body of `OverviewView` after `PageHeader` with a compact **resource rail** (CPU, memory, network, storage, battery) plus one “Needs attention” section. Each rail row has icon, name, current value, small sparkline, and alert state; make the complete row a `Button` to its detail page. Put process search only on CPU/Memory, and folder analysis only on Storage.

**SwiftUI:** create `ResourceRow` rather than reusing `MetricTile`; use `List` or a single `VStack` with `Divider()` between rows. `MetricTile` uses a percentage `ProgressView` for three semantically different metrics, which is misleading for battery health and free storage.

### 2. The design reads as a repeated card kit

`ActivityField`, `MetricTile`, `DetailTile`, `ProcessPanel`, `FolderPanel`, and `StorageView` all use the same 14px rounded rectangle. That flattens hierarchy and makes data-heavy pages visually heavy.

**Change:** retain a contained, raised surface only for the active chart and the process table. Make summary readings plain aligned rows inside a `GroupBox` or `Form`-like surface with dividers. Give Storage its own identity: a single capacity bar with labels above and a legend beneath—not two giant rounded coloured blocks.

**SwiftUI:** define `MonitorSurfaceStyle` once (12px radius, `controlBackgroundColor`, no shadow) and apply it only to `TimelinePanel` and `ProcessTable`; remove backgrounds from `DetailTile` and make it a `Reading`-style row.

### 3. Charts do not explain their state before enough history exists

On a fresh launch, a blank chart and a selectable 1h/24h mode looks broken. The range is technically correct, but the interface does not say that data collection only started just now.

**Change:** next to the range picker, show an explicit freshness line: `Collecting since 14:08 · 18 samples`. When the requested range predates retained data, overlay the empty region with `History is building — showing the last 36 seconds`. Add an inline legend only if two series are actually plotted.

**SwiftUI:** add `firstSampleDate` and `sampleCount` to `TimelineChart`; use `chartPlotStyle` / `.overlay(alignment: .center)` for the empty/partial-history message. Do not use a subtitle saying “selected range” if the selected range is not yet available.

### 4. Memory pressure is presented incorrectly

`memoryFraction` is a used-memory calculation, but it is labelled “Memory pressure.” On macOS, pressure is a different signal. This is a trust-breaking mismatch in a monitor.

**Change:** call it `Memory in use`, and add true pressure only when implemented using `host_statistics64` / swap/compression data or omit it. Summary: `14.3 GB of 32 GB` and a capacity bar; detail: used, wired, compressed, cached, swap used.

**SwiftUI:** change the third `DetailTile` label and use `Gauge` or a capacity `ProgressView` labelled “Memory in use,” not “pressure.”

### 5. The process list needs table behaviour, not eight stacked cards

The current process panel is a first 8-item list with a filter; it cannot answer which process is actually consuming resources, nor does it advertise that results are partial.

**Change:** make CPU & Memory a dedicated `Table` on macOS: Name, PID, CPU, Memory, State. Use sortable `TableColumn`s, a `searchable` toolbar field, and a status footer `Showing 8 of 412 processes`. Keep rows to 28–32pt, stripe only on hover/selection, and use an inspector/detail popover for a selected process rather than hiding more data in cards.

**SwiftUI:** replace `ProcessPanel`’s `ForEach(visible.prefix(8))` with `Table(visible, selection:)`. Preserve `ProcessSort` only as default sort; let table headers work. A toolbar `ToolbarItem(placement: .primaryAction)` containing `TextField` avoids consuming vertical reading space.

### 6. The Power & Heat page conflates battery status and thermal state

An oversized scaled `Gauge` dominates a page about two distinct systems. It is visually impressive but poor at monitoring: it hides charge time/state and gives equal prominence to health and current charge.

**Change:** use a two-column “Power” and “Thermals” layout. Power shows charge, source, health, cycle count. Thermals shows CPU/package temperature (when available), battery temperature, and thermal pressure. The page’s visual hero should be the *thermal timeline*, because it answers how heat changes under load.

**SwiftUI:** remove `.scaleEffect(2.1)` on the `Gauge`; use a standard `Gauge` or a `BatteryLevelRow`. Add a `ThermalStatusPanel` that is unavailable-aware: show `CPU sensor unavailable on this Mac` as a normal secondary row, not a footnote that looks like an excuse. Never silently substitute battery temperature for CPU temperature.

### 7. Status language and colour need thresholds

“No pressure”, “Everything is within normal range”, and “High load” are vague. The orange high-load label may fire based on a 2-second spike, while the sidebar can still say normal.

**Change:** model one `MonitorSeverity` (`normal`, `watch`, `attention`) with explicit triggers and use it across sidebar, overview rail, chart annotations, and page header. Examples: CPU >85% sustained 30 seconds; memory capacity >85%; free disk <10%; thermal `.serious` or CPU temp threshold. State copy: `All systems normal`, `1 item to watch`, `Thermal pressure is limiting performance`.

**SwiftUI:** add severity to `SystemSnapshot`, a `StatusStrip` view, and make `ActivityField` query the same state. Do not couple normal/attention colours to arbitrary metric colours.

### 8. Use the window more intelligently

The fixed 24pt outer padding makes content feel marooned at large window sizes, and the min width 980 prevents a narrow but useful inspection mode.

**Change:** set content max width around 1180 and keep it leading-aligned; use `ViewThatFits` / `AnyLayout` to collapse Power’s columns and Overview’s rail at <900pt. At wide sizes, let the chart grow; do not add empty whitespace above pages.

**SwiftUI:** wrap details in `ScrollView { VStack(...).frame(maxWidth: 1180, alignment: .leading) }`. Use `.frame(maxWidth: .infinity, alignment: .leading)` on the scroll content. This prevents bottom clipping once the Process table holds real data.

## Recommended implementation order

1. Correct memory semantics and make process data a real sortable/filterable `Table`.
2. Create `StatusStrip`, `MonitorSeverity`, and shared threshold rules; rebuild Overview as the alert/resource rail.
3. Rebuild Power & Heat as Power + Thermals, including CPU sensor availability, rather than an oversized battery gauge.
4. Improve chart incomplete-history state and data freshness; then polish Storage’s capacity visual.
5. Review in light and dark mode at 980px and 1400px widths, with zero history, 60 seconds history, no battery, and high CPU states.

## Critique of the direction itself

The proposed “instrument console” is specific to a real-time Mac monitor: state change, data freshness, and drill-down are the visual language. It avoids the generic dashboard recipe of decorative gradients, every-item cards, oversized headline values, and arbitrary accent colours. The one memorable element is the annotated live trace; everything else stays quiet and macOS-native.
