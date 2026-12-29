import SwiftUI

// Small pieces of the usage bar (UsageBar.swift).

/// Filled bar with a tick where the window's elapsed time is.
struct UsageBarPace: View {
    var used: Double
    var marker: Double
    var tint: Color
    var showMarker = true
    /// What it measures, for VoiceOver ("This week").
    var title = "Usage"

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.18))
                if used > 0 { Capsule().fill(tint).frame(width: max(4, g.size.width * min(1, used))) }
                if showMarker {
                    Rectangle().fill(.white.opacity(0.9))
                        .frame(width: 1.5, height: g.size.height + 4)
                        .offset(x: g.size.width * min(1, marker) - 0.75)
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel(title)
        .accessibilityValue("\(Int((min(1, used) * 100).rounded()))%"
                            + (showMarker ? ", \(Int((min(1, marker) * 100).rounded()))% of the time gone" : ""))
    }
}

struct UsageBarMetric: View {
    var title: String
    var value: String
    var detail: String
    var alert = false

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.caption).foregroundStyle(.white.opacity(0.75))
            Text(value).font(.system(size: 15, weight: .semibold).monospacedDigit())
                .foregroundStyle(alert ? Color.red : Color.white)
            Text(detail).font(.caption2.monospacedDigit()).foregroundStyle(.white.opacity(0.7))
        }
        .fixedSize()
    }
}

/// The top item with its share, the next two on a small line.
struct UsageBarShareList: View {
    var title: String
    var items: [NamedValue]
    var total: Int

    private func share(_ v: Double) -> String {
        guard total > 0 else { return "—" }
        let p = v / Double(total) * 100
        return p > 0 && p < 1 ? "<1%" : "\(Int(p.rounded()))%"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.caption).foregroundStyle(.white.opacity(0.75))
            if let first = items.first {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(first.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text(share(first.value)).font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.7))
                }
                Text(items.dropFirst().prefix(2).map { "\($0.name) \(share($0.value))" }.joined(separator: " · "))
                    .font(.caption2).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
            } else {
                Text("—").font(.system(size: 13, weight: .semibold))
                Text("no tokens yet").font(.caption2).foregroundStyle(.white.opacity(0.7))
            }
        }
        .fixedSize()
    }
}

/// A small ring gauge with the % inside and a label under it: green, orange from 75%, red from 90% (`UsageLevel`).
struct UsageBarRing: View {
    var fraction: Double
    var label: String

    var body: some View {
        let tint = UsageLevel(fraction: fraction).color(normal: .green)
        VStack(spacing: 1) {
            ZStack {
                Circle().stroke(.white.opacity(0.18), lineWidth: 3.5)
                Circle().trim(from: 0, to: min(1, max(0.01, fraction)))
                    .stroke(tint, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(Int((fraction * 100).rounded()))%")
                    .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
            }
            .frame(width: 32, height: 32)
            Text(label).font(.system(size: 9)).foregroundStyle(.white.opacity(0.75))
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue("\(Int((fraction * 100).rounded()))% used")
    }
}

extension UsageTotals {
    /// Share of input tokens read from the cache.
    var cacheHitRate: Double {
        let inTotal = input + cacheRead + cacheWrite
        return inTotal == 0 ? 0 : Double(cacheRead) / Double(inTotal)
    }
}
