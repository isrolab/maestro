import Charts
import SwiftUI

struct StatTile: View {
    let title: String
    let value: String
    let detail: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.weight(.semibold).monospacedDigit())
            Text(detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }
}

struct DayTooltip: View {
    let day: Date
    let points: [DailyPoint]
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(day.formatted(.dateTime.weekday(.wide).month().day())).font(.caption.bold())
            ForEach(points.filter { $0.tokens > 0 }) { p in
                HStack(spacing: 4) {
                    Circle().fill(Palette.color(for: p.family)).frame(width: 7, height: 7)
                    Text(p.family.rawValue)
                    Spacer(minLength: 8)
                    Text(Fmt.tokens(p.tokens)).monospacedDigit()
                }
                .font(.caption)
            }
            Text("Total \(Fmt.tokens(points.map(\.tokens).reduce(0, +))) tokens").font(.caption2).foregroundStyle(.secondary)
        }
        .padding(6)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
        .frame(minWidth: 150)
    }
}

/// Categorical colors (validated reference palette), light and dark variants.
enum Palette {
    private static let slots: [(light: UInt32, dark: UInt32)] = [
        (0x257de0, 0x338ced), (0xf47230, 0xe76624), (0x00b894, 0x00a888), (0xf2a600, 0xd28e05),
        (0xee7fac, 0xe24d8b), (0x008a17, 0x0aac23), (0x6a4ce2, 0x9887ef), (0xec4647, 0xeb6263),
    ]
    static func adaptive(_ slot: Int) -> Color {
        let sl = slots[slot]
        return Color(nsColor: NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(hex: dark ? sl.dark : sl.light)
        })
    }
    /// Timeline states, matching the status dots: working green, waiting for you orange.
    static let working = adaptive(5)
    static let waiting = adaptive(1)

    static func color(for family: ModelFamily) -> Color {
        let idx = ModelFamily.allCases.firstIndex(of: family) ?? 0
        let slot = family == .other ? slots[6] : slots[idx]
        return Color(nsColor: NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(hex: dark ? slot.dark : slot.light)
        })
    }
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
                  blue: CGFloat(hex & 0xff) / 255, alpha: 1)
    }
}


/// Tokens by weekday and hour over the last 4 weeks; red marks where a plan limit was hit.
struct HeatmapView: View {
    let cells: [HeatCell]
    @State private var hover: HeatCell?

    var body: some View {
        let maxT = Double(cells.map(\.tokens).max() ?? 0)
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("When you work, last 4 weeks").font(.headline)
                Spacer()
                if let h = hover {
                    Text("\(HeatCell.weekdayNames[h.weekday]) \(h.hour):00 · \(Fmt.tokens(h.tokens))"
                         + (h.limitHits > 0 ? " · limit hit \(h.limitHits)×" : ""))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            if maxT == 0 {
                Text("No activity yet.").font(.caption).foregroundStyle(.secondary)
            } else {
                VStack(spacing: 2) {
                    ForEach(0..<7, id: \.self) { w in
                        HStack(spacing: 2) {
                            Text(HeatCell.weekdayNames[w]).font(.caption2).foregroundStyle(.secondary).frame(width: 26, alignment: .leading)
                            ForEach(0..<24, id: \.self) { h in
                                let c = cells[w * 24 + h]
                                // Square-root scale so quieter hours stay visible.
                                let level = c.tokens == 0 ? 0 : 0.12 + 0.88 * (Double(c.tokens) / maxT).squareRoot()
                                RoundedRectangle(cornerRadius: 2)
                                    .fill(c.tokens == 0 ? Color.secondary.opacity(0.08) : Palette.adaptive(0).opacity(level))
                                    .overlay {
                                        if c.limitHits > 0 {
                                            RoundedRectangle(cornerRadius: 2).strokeBorder(Color.red, lineWidth: 1.5)
                                        }
                                    }
                                    .aspectRatio(1, contentMode: .fit)
                                    .onHover { inside in hover = inside ? c : (hover?.id == c.id ? nil : hover) }
                            }
                        }
                    }
                    HStack(spacing: 2) {
                        Text("").frame(width: 26)
                        ForEach([0, 6, 12, 18], id: \.self) { h in
                            Text("\(h)h").font(.caption2).foregroundStyle(.tertiary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                HStack(spacing: 10) {
                    HStack(spacing: 3) {
                        Text("Less").font(.caption2).foregroundStyle(.tertiary)
                        ForEach([0.15, 0.4, 0.7, 1.0], id: \.self) { o in
                            RoundedRectangle(cornerRadius: 2).fill(Palette.adaptive(0).opacity(o)).frame(width: 9, height: 9)
                        }
                        Text("More tokens").font(.caption2).foregroundStyle(.tertiary)
                    }
                    if cells.contains(where: { $0.limitHits > 0 }) {
                        HStack(spacing: 3) {
                            RoundedRectangle(cornerRadius: 2).strokeBorder(Color.red, lineWidth: 1.5).frame(width: 9, height: 9)
                            Text("Plan limit hit").font(.caption2).foregroundStyle(.tertiary)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Sections of the Activity panel built from the transcripts

/// A section title with an optional line on the right.
struct SectionTitle: View {
    let title: String
    var trailing: String?
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.headline)
            Spacer()
            if let trailing { Text(trailing).font(.caption).foregroundStyle(.secondary) }
        }
    }
}

/// Every running instance in scope: status, tokens, context, CPU and RAM. Click a row to go to it.
struct InstancesTable: View {
    let instances: [ClaudeInstance]
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionTitle(title: "Running instances", trailing: "\(instances.count)")
            if instances.isEmpty {
                Text("No instance in this project yet — ⌘T starts one.").font(.caption).foregroundStyle(.secondary)
            } else {
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 4) {
                    GridRow {
                        Text("Instance"); Text("Tokens"); Text("Context"); Text("CPU"); Text("RAM")
                    }
                    .font(.caption.bold()).foregroundStyle(.secondary)
                    ForEach(instances) { inst in
                        let u = model.usage.totals(sessions: inst.sessionIDs)
                        let waiting = inst.status == .waiting || inst.status == .idle
                        let waited = Date().timeIntervalSince(inst.statusSince)
                        GridRow {
                            HStack(alignment: .firstTextBaseline, spacing: 5) {
                                StatusDot(instance: inst)
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(inst.name).lineLimit(1).truncationMode(.middle)
                                    Text(inst.failure.map { "Stopped: \($0)" } ?? (waiting ? "Waiting \(Fmt.duration(waited))" : inst.status.label))
                                        .font(.caption2).lineLimit(1)
                                        .foregroundStyle(inst.failure != nil ? .red : waiting && waited > 600 ? .orange : .secondary)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            Text(Fmt.tokens(u.tokens)).gridColumnAlignment(.trailing)
                            Text(inst.contextPercent.map { "\(Int($0))%" } ?? "—").gridColumnAlignment(.trailing)
                            Text(String(format: "%.0f%%", inst.cpuPercent)).gridColumnAlignment(.trailing)
                            Text(Fmt.bytes(inst.memoryBytes)).gridColumnAlignment(.trailing)
                        }
                        .font(.caption.monospacedDigit())
                        .contentShape(Rectangle())
                        .onTapGesture { model.focus(inst) }
                        .help("\(inst.name): click to go to it. Tokens: this instance's sessions. Context: how full its context window is")
                    }
                }
            }
        }
    }
}

/// Where the week is heading: projected % at the reset and the pace (the usage bar shows the week itself).
struct WeekForecastLine: View {
    let week: LimitWindow
    @Environment(AppModel.self) private var model

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { ctx in
            let _ = model.usage.version
            if let f = model.plan.weekForecast(usage: model.usage, now: ctx.date) {
                let projected = Int(min(f.projectedAtReset, 999).rounded())
                let (icon, color, text): (String, Color, String) = {
                    if let out = f.runsOutAt {
                        return ("exclamationmark.octagon.fill", .red,
                                "At this pace you reach 100% " + out.formatted(.dateTime.weekday(.wide).hour().minute())
                                + ", \(Fmt.duration(week.resetsAt.timeIntervalSince(out))) before the reset")
                    }
                    if f.projectedAtReset >= 80 {
                        return ("exclamationmark.triangle.fill", .orange, "At this pace: about \(projected)% at the reset — close to the limit")
                    }
                    return ("checkmark.circle.fill", .green, "At this pace: about \(projected)% at the reset — fine")
                }()
                VStack(alignment: .leading, spacing: 2) {
                    Label { Text(text) } icon: { Image(systemName: icon).foregroundStyle(color) }
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(String(format: "Pace: %.1f%% per hour ", f.ratePerHour)
                         + (f.recentRate ? "over the last 24 hours" : "since the week started")
                         + String(format: " · %.0f%% per day", f.ratePerHour * 24))
                        .font(.caption).foregroundStyle(.secondary)
                }
                .help("Weekly forecast: where your weekly limit is heading if you keep the same pace")
            }
        }
    }
}

/// Tokens per day over 30 days, by model family, with a table view.
struct DailyTokensChart: View {
    let stats: UsageStats
    @State private var selectedDay: Date?
    @State private var showTable = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Tokens per day, last 30 days").font(.headline)
                Spacer()
                Toggle("Table", isOn: $showTable).toggleStyle(.switch).controlSize(.mini)
                    .help("Show the figures as a table instead of a chart")
            }
            if showTable { table } else { chart }
        }
    }

    private var chart: some View {
        Chart(stats.daily) { p in
            BarMark(x: .value("Day", p.day, unit: .day), y: .value("Tokens", p.tokens))
                .foregroundStyle(by: .value("Model", p.family.rawValue))
                .cornerRadius(2)
            if let sel = selectedDay, Calendar.current.isDate(sel, inSameDayAs: p.day) {
                RuleMark(x: .value("Day", sel, unit: .day))
                    .foregroundStyle(.secondary.opacity(0.25))
                    .zIndex(-1)
                    .annotation(position: .top, overflowResolution: .init(x: .fit, y: .disabled)) {
                        DayTooltip(day: sel, points: stats.daily.filter { Calendar.current.isDate($0.day, inSameDayAs: sel) })
                    }
            }
        }
        .chartForegroundStyleScale(domain: stats.familiesPresent.map(\.rawValue),
                                   range: stats.familiesPresent.map { Palette.color(for: $0) })
        .chartXSelection(value: $selectedDay)
        .chartYAxis { AxisMarks { v in AxisGridLine().foregroundStyle(.quaternary); AxisValueLabel { if let d = v.as(Int.self) { Text(Fmt.tokens(d)) } } } }
        .chartXAxis { AxisMarks(values: .stride(by: .day, count: 7)) { _ in AxisValueLabel(format: .dateTime.month(.abbreviated).day()) } }
        .chartLegend(position: .bottom, alignment: .leading)
        .frame(height: 170)
        .help("Hover a day to see its tokens by model")
    }

    private var table: some View {
        let days = Dictionary(grouping: stats.daily, by: \.day).sorted { $0.key > $1.key }.filter { $0.value.contains { $0.tokens > 0 } }
        return Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 2) {
            GridRow { Text("Day"); Text("Tokens") }.font(.caption.bold()).foregroundStyle(.secondary)
            ForEach(days.prefix(30), id: \.key) { day, pts in
                GridRow {
                    Text(day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                    Text(Fmt.tokens(pts.map(\.tokens).reduce(0, +))).gridColumnAlignment(.trailing)
                }
                .font(.caption.monospacedDigit())
            }
        }
    }
}

/// Tokens per hour today.
struct HourlyTokensChart: View {
    let stats: UsageStats
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Tokens per hour, today").font(.headline)
            Chart(stats.hourly) { p in
                BarMark(x: .value("Hour", p.hour, unit: .hour), y: .value("Tokens", p.tokens))
                    .foregroundStyle(Palette.color(for: .opus))
                    .cornerRadius(2)
            }
            .chartYAxis { AxisMarks { v in AxisGridLine().foregroundStyle(.quaternary); AxisValueLabel { if let d = v.as(Int.self) { Text(Fmt.tokens(d)) } } } }
            .chartXAxis { AxisMarks(values: .stride(by: .hour, count: 3)) { _ in AxisValueLabel(format: .dateTime.hour()) } }
            .frame(height: 110)
        }
    }
}

/// A titled list of horizontal bars.
struct BarList: View {
    let title: String
    let items: [NamedValue]
    let format: (Double) -> String
    var footer: String?

    var body: some View {
        let maxV = items.map(\.value).max() ?? 1
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline)
            if items.isEmpty { Text("No data yet").font(.caption).foregroundStyle(.secondary) }
            ForEach(items) { item in
                HStack(spacing: 8) {
                    Text(item.name).font(.caption).lineLimit(1).frame(width: 110, alignment: .leading)
                    GeometryReader { g in
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Palette.color(for: .opus).opacity(0.85))
                            .frame(width: max(2, g.size.width * item.value / max(maxV, 0.0001)))
                    }
                    .frame(height: 8)
                    Text(format(item.value)).font(.caption.monospacedDigit()).frame(width: 64, alignment: .trailing)
                }
            }
            if let footer { Text(footer).font(.caption).foregroundStyle(.secondary) }
        }
    }
}

/// The API errors Claude Code showed today, newest first (the usage bar shows only how many).
struct ErrorsList: View {
    let stats: UsageStats
    var body: some View {
        if !stats.errorsToday.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                SectionTitle(title: "API errors today", trailing: "\(stats.errorsToday.count)")
                ForEach(stats.errorsToday.prefix(20)) { e in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: e.isLimit ? "gauge.with.dots.needle.100percent" : "exclamationmark.circle")
                            .foregroundStyle(e.isLimit ? .red : .orange)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(e.text.isEmpty ? e.kind : e.text).font(.callout).lineLimit(2)
                            Text("\(e.time.formatted(date: .omitted, time: .shortened)) · \((e.project as NSString).lastPathComponent) · \(e.kind)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Text("Errors Claude Code showed in any session: usage limit reached, server overloaded, authentication… Retries that succeeded aren't listed.")
                    .font(.caption2).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
