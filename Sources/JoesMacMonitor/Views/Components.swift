import AppKit
import SwiftUI

extension View {
    /// The single raised surface used for panels. Keep radius and fill consistent.
    func monitorPanel(padding: CGFloat = 16) -> some View {
        self
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.background, in: RoundedRectangle(cornerRadius: 14))
    }
}

struct PageHeader: View {
    let title: String
    let subtitle: String
    var range: Binding<TimeRange>? = nil
    var oldestSample: Date? = nil

    private func isAvailable(_ value: TimeRange) -> Bool {
        value.isAvailable(oldestSample: oldestSample)
    }

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 25, weight: .semibold, design: .rounded))
                Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            if let range {
                HStack(spacing: 2) {
                    ForEach(TimeRange.allCases) { value in
                        if isAvailable(value) {
                            Button(value.rawValue) { range.wrappedValue = value }
                                .buttonStyle(.borderedProminent)
                                .tint(range.wrappedValue == value ? .blue : .gray.opacity(0.35))
                                .controlSize(.small)
                        } else {
                            Label(value.rawValue, systemImage: "lock.fill")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 7)
                                .help("\(value.rawValue) unlocks after \(value.rawValue) of recorded history.")
                        }
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Time range")
            }
        }
    }
}

extension HealthTone {
    /// Status glyph shared by the sidebar and the menu bar item.
    var statusSymbolName: String {
        switch self {
        case .urgent: "exclamationmark.octagon.fill"
        case .elevated: "exclamationmark.triangle.fill"
        case .watch: "exclamationmark.circle.fill"
        case .okay: "checkmark.circle.fill"
        }
    }
}

/// Small health marker shown only when a metric is outside the okay band.
struct HealthDot: View {
    let tone: HealthTone
    var body: some View {
        if tone > .okay {
            Circle().fill(tone.color).frame(width: 8, height: 8).accessibilityLabel("Needs attention")
        }
    }
}

struct ResourceRow: View {
    let title: String
    let value: String
    let detail: String
    let icon: String
    let tint: Color
    var tone: HealthTone = .okay
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 13) {
                Image(systemName: icon).foregroundStyle(tint).frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).fontWeight(.medium)
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                HealthDot(tone: tone)
                Text(value).font(.headline).monospacedDigit()
                    .foregroundStyle(tone > .okay ? AnyShapeStyle(tone.color) : AnyShapeStyle(.primary))
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title), \(value)")
        .accessibilityHint("Open \(title) details")
    }
}

struct DetailTile: View {
    let title: String
    let value: String
    let icon: String
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Image(systemName: icon).foregroundStyle(.blue)
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.weight(.semibold)).monospacedDigit()
        }
        .monitorPanel()
        .accessibilityElement(children: .combine)
    }
}

struct Reading: View {
    let title: String
    let value: String
    let icon: String
    var body: some View {
        HStack {
            Label(title, systemImage: icon).foregroundStyle(.secondary)
            Spacer()
            Text(value).fontWeight(.medium).monospacedDigit()
        }
        .padding(.vertical, 13)
        .overlay(alignment: .bottom) { Divider() }
        .accessibilityElement(children: .combine)
    }
}

struct SystemLink: View {
    let title: String
    let icon: String
    let url: String
    var body: some View {
        Button {
            if let url = URL(string: url) { NSWorkspace.shared.open(url) }
        } label: {
            Label(title, systemImage: icon)
        }
        .buttonStyle(.bordered)
    }
}
