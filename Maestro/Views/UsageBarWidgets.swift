import SwiftUI

// Small pieces of the usage bar (UsageBar.swift).

/// The current 5-hour session window, worked out from your activity (`UsageStats.windowStart`): it starts at
/// the first message after a gap of 5 hours or more, or 5 hours after the previous window started when you
/// work without such a gap. Used when the plan reports no 5-hour limit.
struct SessionEstimate {
    var start: Date, end: Date, tokens: Int, calls: Int

    @MainActor init?(_ usage: UsageStore, now: Date) {
        guard let start = usage.stats(project: nil).windowStart else { return nil }
        let end = start.addingTimeInterval(5 * 3600)
        guard end > now else { return nil }
        let t = usage.totals(since: start)
        self.start = start; self.end = end; tokens = t.tokens; calls = t.messages
    }
}

extension LimitWindow {
    /// Every day of the window, from the day it started to the day it resets (8 days for a week, e.g. Fri … Fri).
    var calendarDays: [Date] {
        var all: [Date] = []
        var day = Calendar.current.startOfDay(for: start)
        while day <= resetsAt { all.append(day); day = Calendar.current.date(byAdding: .day, value: 1, to: day)! }
        return all
    }

    /// "under pace": the share used compared with the share of the window gone.
    var pace: String {
        let diff = usedPercent - elapsedFraction * 100
        return abs(diff) < 5 ? "on pace" : diff > 0 ? "ahead of pace" : "under pace"
    }
}

/// "45%", or "<1%".
func usageShare(_ v: Double, of total: Int) -> String {
    guard total > 0 else { return "—" }
    let p = v / Double(total) * 100
    return p > 0 && p < 1 ? "<1%" : "\(Int(p.rounded()))%"
}

/// Something that changes every second (a countdown); still in the copies that are only measured, whose size it doesn't
/// change: the digits are all as wide.
struct UsageBarClock<Content: View>: View {
    @ViewBuilder let content: (Date) -> Content
    @Environment(\.usageBarMeasuring) private var measuring

    var body: some View {
        if measuring { content(.now) } else { TimelineView(.periodic(from: .now, by: 1)) { content($0.date) } }
    }
}

/// Filled bar with a tick where the window's elapsed time is.
struct UsageBarPace: View {
    var used: Double
    var marker: Double
    var tint: Color
    var showMarker = true
    /// What it measures, for VoiceOver ("This week").
    var title = "Usage"

    /// A gauge's width: 170, or just what its note needs when the bar is tight.
    static func gaugeWidth(_ note: String, dense: Bool, scale: CGFloat = 1) -> CGFloat {
        guard dense else { return 170 * scale }
        return max(120, (note as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 9)]).width.rounded(.up) + 1)
    }

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(.primary.opacity(0.18))
                if used > 0 { Capsule().fill(tint).frame(width: max(4, g.size.width * min(1, used))) }
                if showMarker {
                    Rectangle().fill(.primary.opacity(0.9))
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

/// The small lines under the figures: caption2, or a thinner 9 pt when the bar is tight.
struct UsageBarDetailFont: ViewModifier {
    @Environment(\.usageBarDense) private var dense
    @Environment(\.usageBarScale) private var scale
    func body(content: Content) -> some View { content.font(dense ? .system(size: 9) : .system(size: 10 * scale, weight: .medium)) }
}

/// A size in points, multiplied by the bar's scale.
struct UsageBarFont: ViewModifier {
    let size: CGFloat, weight: Font.Weight, mono: Bool
    @Environment(\.usageBarScale) private var scale
    func body(content: Content) -> some View {
        let font = Font.system(size: size * scale, weight: weight)
        content.font(mono ? font.monospacedDigit() : font)
    }
}

extension View {
    func barFont(_ size: CGFloat, _ weight: Font.Weight = .regular, mono: Bool = false) -> some View {
        modifier(UsageBarFont(size: size, weight: weight, mono: mono))
    }
}

struct UsageBarMetric: View {
    var title: String
    var value: String
    var detail: String
    var alert = false

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).barFont(10).foregroundStyle(.foreground.opacity(0.75))
            Text(value).barFont(15, .semibold, mono: true)
                .foregroundStyle(alert ? AnyShapeStyle(.red) : AnyShapeStyle(.foreground))
            Text(detail).barFont(10, .medium, mono: true).foregroundStyle(.foreground.opacity(0.7))
        }
        .fixedSize()
    }
}

/// The top item with its share, the next two on a small line.
struct UsageBarShareList: View {
    var title: String
    var items: [NamedValue]
    var total: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).barFont(10).foregroundStyle(.foreground.opacity(0.75))
            if let first = items.first {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(first.name).barFont(13, .semibold).lineLimit(1)
                    Text(usageShare(first.value, of: total)).barFont(10, mono: true).foregroundStyle(.foreground.opacity(0.7))
                }
                Text(items.dropFirst().prefix(2).map { "\($0.name) \(usageShare($0.value, of: total))" }.joined(separator: " · "))
                    .modifier(UsageBarDetailFont()).foregroundStyle(.foreground.opacity(0.7)).lineLimit(1)
            } else {
                Text("—").barFont(13, .semibold)
                Text("no tokens yet").modifier(UsageBarDetailFont()).foregroundStyle(.foreground.opacity(0.7))
            }
        }
        .fixedSize()
    }
}

/// A small ring gauge with the % inside and a label under it: green, orange from 75%, red from 90% (`UsageLevel`).
struct UsageBarRing: View {
    var fraction: Double
    var label: String
    var size: CGFloat = 32
    @Environment(\.usageBarDense) private var dense
    @Environment(\.usageBarScale) private var scale

    var body: some View {
        let tint = UsageLevel(fraction: fraction).color(normal: .green)
        VStack(spacing: 1) {
            ZStack {
                Circle().stroke(.primary.opacity(0.18), lineWidth: 3.5 * scale)
                Circle().trim(from: 0, to: min(1, max(0.01, fraction)))
                    .stroke(tint, style: StrokeStyle(lineWidth: 3.5 * scale, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(Int((fraction * 100).rounded()))%")
                    .barFont(size * 0.3, .semibold, mono: true)
            }
            .frame(width: size * scale, height: size * scale)
            Text(label).barFont(dense ? 8.5 : 9).foregroundStyle(.primary.opacity(0.75))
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
