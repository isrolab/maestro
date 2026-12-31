import Charts
import SwiftUI

struct DayTooltip: View {
    let day: Date
    let points: [DailyPoint]
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(day.formatted(.dateTime.weekday(.wide).month().day())).font(.panelDetail.bold())
            ForEach(points.filter { $0.tokens > 0 }) { p in
                HStack(spacing: 4) {
                    Circle().fill(Palette.color(for: p.family)).frame(width: 7, height: 7)
                    Text(p.family.rawValue)
                    Spacer(minLength: 8)
                    Text(Fmt.tokens(p.tokens)).monospacedDigit()
                }
                .font(.panelText)
            }
            Text("Total \(Fmt.tokens(points.map(\.tokens).reduce(0, +))) tokens").font(.panelDetail).foregroundStyle(.secondary)
        }
        .padding(6)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
        .frame(minWidth: 150)
    }
}

/// Tokens by weekday and hour over the last 7 days, today included; red marks where a plan limit was hit.
struct HeatmapView: View {
    let cells: [HeatCell]
    @State private var hover: HeatCell?

    var body: some View {
        let maxT = Double(cells.map(\.tokens).max() ?? 0)
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("When you work, last 7 days").font(.panelHeading)
                Spacer()
                if let h = hover {
                    Text("\(HeatCell.weekdayNames[h.weekday]) \(h.hour):00 · \(Fmt.tokens(h.tokens))"
                         + (h.limitHits > 0 ? " · limit hit \(h.limitHits)×" : ""))
                        .font(.panelDetail.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            if maxT == 0 {
                Text("No activity yet.").font(.panelDetail).foregroundStyle(.secondary)
            } else {
                VStack(spacing: 2) {
                    ForEach(0..<7, id: \.self) { w in
                        HStack(spacing: 2) {
                            Text(HeatCell.weekdayNames[w]).font(.panelDetail).foregroundStyle(.secondary).frame(width: 26, alignment: .leading)
                            ForEach(0..<24, id: \.self) { h in
                                let c = cells[w * 24 + h]
                                // Square-root scale so quieter hours stay visible.
                                let level = c.tokens == 0 ? 0 : 0.12 + 0.88 * (Double(c.tokens) / maxT).squareRoot()
                                RoundedRectangle(cornerRadius: 2)
                                    .fill(c.tokens == 0 ? Color.secondary.opacity(0.08) : Palette.chart.opacity(level))
                                    .overlay {
                                        if c.limitHits > 0 {
                                            RoundedRectangle(cornerRadius: 2).strokeBorder(Color.red, lineWidth: 1.5)
                                        }
                                    }
                                    .aspectRatio(1, contentMode: .fit)
                                    .onHover { inside in hover = inside ? c : (hover?.id == c.id ? nil : hover) }
                                    .accessibilityElement()
                                    .accessibilityLabel("\(HeatCell.weekdayNames[w]) \(h):00")
                                    .accessibilityValue("\(Fmt.tokens(c.tokens)) tokens"
                                                        + (c.limitHits > 0 ? ", plan limit hit \(c.limitHits) times" : ""))
                            }
                        }
                    }
                    HStack(spacing: 2) {
                        Text("").frame(width: 26)
                        ForEach([0, 6, 12, 18], id: \.self) { h in
                            Text("\(h)h").font(.panelDetail).foregroundStyle(.tertiary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                HStack(spacing: 10) {
                    HStack(spacing: 3) {
                        Text("Less").font(.panelDetail).foregroundStyle(.tertiary)
                        ForEach([0.15, 0.4, 0.7, 1.0], id: \.self) { o in
                            RoundedRectangle(cornerRadius: 2).fill(Palette.chart.opacity(o)).frame(width: 9, height: 9)
                        }
                        Text("More tokens").font(.panelDetail).foregroundStyle(.tertiary)
                    }
                    if cells.contains(where: { $0.limitHits > 0 }) {
                        HStack(spacing: 3) {
                            RoundedRectangle(cornerRadius: 2).strokeBorder(Color.red, lineWidth: 1.5).frame(width: 9, height: 9)
                            Text("Plan limit hit").font(.panelDetail).foregroundStyle(.tertiary)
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
            Text(title).font(.panelHeading)
            Spacer()
            if let trailing { Text(trailing).font(.panelDetail).foregroundStyle(.secondary) }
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
                Text("No instance running here — ⌘T starts one.").font(.panelDetail).foregroundStyle(.secondary)
            } else {
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 4) {
                    GridRow {
                        Text("Instance"); Text("Tokens"); Text("Context"); Text("CPU"); Text("RAM")
                    }
                    .font(.panelDetail.bold()).foregroundStyle(.secondary)
                    ForEach(instances) { inst in
                        let u = model.usage.totals(sessions: inst.sessionIDs)
                        let waiting = inst.status == .waiting || inst.status == .idle
                        let waited = Date().timeIntervalSince(inst.statusSince)
                        GridRow {
                            // A button for the keyboard and VoiceOver; the other cells take clicks too.
                            Button { model.focus(inst) } label: {
                                HStack(alignment: .firstTextBaseline, spacing: 5) {
                                    StatusDot(instance: inst)
                                    VStack(alignment: .leading, spacing: 0) {
                                        Text(inst.name).lineLimit(1).truncationMode(.middle)
                                        Text(inst.failure.map { "Stopped: \($0)" } ?? (waiting ? "Waiting \(Fmt.duration(waited))" : inst.status.label))
                                            .font(.panelDetail).lineLimit(1)
                                            .foregroundStyle(inst.failure != nil ? .red : waiting && waited > 600 ? .orange : .secondary)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint("Goes to its terminal")
                            Text(Fmt.tokens(u.tokens)).gridColumnAlignment(.trailing)
                            Text(inst.contextPercent.map { "\(Int($0))%" } ?? "—").gridColumnAlignment(.trailing)
                            Text(String(format: "%.0f%%", inst.cpuPercent)).gridColumnAlignment(.trailing)
                            Text(Fmt.bytes(inst.memoryBytes)).gridColumnAlignment(.trailing)
                        }
                        .font(.panelText.monospacedDigit())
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
                    switch PlanOutlook(usedPercent: week.usedPercent, projectedAtReset: f.projectedAtReset, runsOutAt: f.runsOutAt) {
                    case .reached:
                        ("exclamationmark.octagon.fill", .red, "Weekly limit reached")
                    case .runsOut(let out):
                        ("exclamationmark.octagon.fill", .red,
                         "At this pace you reach 100% " + out.formatted(.dateTime.weekday(.wide).hour().minute())
                         + ", \(Fmt.duration(week.resetsAt.timeIntervalSince(out))) before the reset")
                    case .close:
                        ("exclamationmark.triangle.fill", .orange, "At this pace: about \(projected)% at the reset — close to the limit")
                    case .fine:
                        ("checkmark.circle.fill", .green, "At this pace: about \(projected)% at the reset — fine")
                    }
                }()
                VStack(alignment: .leading, spacing: 2) {
                    Label { Text(text) } icon: { Image(systemName: icon).foregroundStyle(color) }
                        .font(.panelText)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(String(format: "Pace: %.1f%% per hour ", f.ratePerHour)
                         + (f.recentRate ? "over the last 24 hours" : "since the week started")
                         + String(format: " · %.0f%% per day", f.ratePerHour * 24))
                        .font(.panelDetail).foregroundStyle(.secondary)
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
                Text("Tokens per day, last 30 days").font(.panelHeading)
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
        .chartYAxis { AxisMarks { v in AxisGridLine().foregroundStyle(.quaternary); AxisValueLabel { if let d = v.as(Int.self) { Text(Fmt.tokens(d)).font(.panelDetail) } } } }
        .chartXAxis { AxisMarks(values: .stride(by: .day, count: 7)) { _ in AxisValueLabel(format: .dateTime.month(.abbreviated).day()).font(.panelDetail) } }
        .chartLegend(position: .bottom, alignment: .leading)
        .frame(height: 170)
        .help("Hover a day to see its tokens by model")
    }

    private var table: some View {
        let days = Dictionary(grouping: stats.daily, by: \.day).sorted { $0.key > $1.key }.filter { $0.value.contains { $0.tokens > 0 } }
        return Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 2) {
            GridRow { Text("Day"); Text("Tokens") }.font(.panelDetail.bold()).foregroundStyle(.secondary)
            ForEach(days.prefix(30), id: \.key) { day, pts in
                GridRow {
                    Text(day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                    Text(Fmt.tokens(pts.map(\.tokens).reduce(0, +))).gridColumnAlignment(.trailing)
                }
                .font(.panelText.monospacedDigit())
            }
        }
    }
}

/// Tokens per hour today.
struct HourlyTokensChart: View {
    let stats: UsageStats
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Tokens per hour, today").font(.panelHeading)
            Chart(stats.hourly) { p in
                BarMark(x: .value("Hour", p.hour, unit: .hour), y: .value("Tokens", p.tokens))
                    .foregroundStyle(Palette.chart)
                    .cornerRadius(2)
            }
            .chartYAxis { AxisMarks { v in AxisGridLine().foregroundStyle(.quaternary); AxisValueLabel { if let d = v.as(Int.self) { Text(Fmt.tokens(d)).font(.panelDetail) } } } }
            .chartXAxis { AxisMarks(values: .stride(by: .hour, count: 3)) { _ in AxisValueLabel(format: .dateTime.hour()).font(.panelDetail) } }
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
            Text(title).font(.panelHeading)
            if items.isEmpty { Text("No data yet").font(.panelDetail).foregroundStyle(.secondary) }
            ForEach(items) { item in
                HStack(spacing: 8) {
                    Text(item.name).font(.panelText).lineLimit(1).frame(width: 110, alignment: .leading)
                    GeometryReader { g in
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Palette.chart.opacity(0.85))
                            .frame(width: max(2, g.size.width * item.value / max(maxV, 0.0001)))
                    }
                    .frame(height: 8)
                    Text(format(item.value)).font(.panelText.monospacedDigit()).frame(width: 64, alignment: .trailing)
                }
            }
            if let footer { Text(footer).font(.panelDetail).foregroundStyle(.secondary) }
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
                            Text(e.text.isEmpty ? e.kind : e.text).font(.panelText).lineLimit(2)
                            Text("\(e.time.formatted(date: .omitted, time: .shortened)) · \((e.project as NSString).lastPathComponent) · \(e.kind)")
                                .font(.panelDetail).foregroundStyle(.secondary)
                        }
                    }
                }
                Text("Errors Claude Code showed in any session: usage limit reached, server overloaded, authentication… Retries that succeeded aren't listed.")
                    .font(.panelDetail).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
