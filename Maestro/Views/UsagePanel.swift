import Charts
import SwiftUI

struct UsagePanel: View {
    let projectPath: String
    @Environment(AppModel.self) private var model
    @AppStorage("usageScopeAll") private var allProjects = false
    @State private var selectedDay: Date?
    @State private var showTable = false

    var body: some View {
        let usage = model.usage
        let st = usage.stats(project: allProjects ? nil : projectPath)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                AccountSummary()
                PlanUsageView()
                Divider()
                HStack {
                    Picker("", selection: $allProjects) {
                        Text("This project").tag(false)
                        Text("All projects").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .help("This project: tokens and sessions in this folder and its subfolders. All projects: everything on this Mac")
                    .fixedSize()
                    Spacer()
                    if usage.isIndexing {
                        ProgressView().controlSize(.small)
                        Text("Reading transcripts…").font(.caption).foregroundStyle(.secondary)
                    } else if let t = usage.snapshot.lastScan {
                        Text("\(usage.snapshot.files) transcripts · \(Fmt.since(t))").font(.caption).foregroundStyle(.tertiary)
                    }
                }

                tiles(st)
                instancesTable
                dailyChart(st)
                hourlyChart(st)
                HeatmapView(cells: st.heat)
                errorsSection(st)
                barList("Tool calls, last 7 days", st.tools7d.prefix(10), format: { "\(Int($0))" },
                        footer: "\(st.editedFiles7d) files edited in the last 7 days")
                barList("Tokens by model, last 30 days", st.byModel.prefix(8), format: { Fmt.tokens(Int($0)) })
                if allProjects { barList("Tokens by project, last 30 days", st.byProject.prefix(8), format: { Fmt.tokens(Int($0)) }) }
                sessions(st)
                notes
            }
            .padding(12)
        }
    }

    // MARK: Tiles

    private func tiles(_ st: UsageStats) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 8)], spacing: 8) {
            StatTile(title: "Tokens today", value: Fmt.tokens(st.today.tokens), detail: "\(st.today.messages) API calls")
            StatTile(title: "Last 5 hours", value: Fmt.tokens(st.last5h.tokens), detail: "\(st.last5h.messages) API calls")
            StatTile(title: "Last 7 days", value: Fmt.tokens(st.last7d.tokens), detail: "\(st.last7d.messages) API calls")
            StatTile(title: "Last 30 days", value: Fmt.tokens(st.last30d.tokens), detail: "\(st.last30d.messages) API calls")
            StatTile(title: "Output today", value: Fmt.tokens(st.today.output), detail: "cache hits \(Fmt.percent(cacheHit(st.today)))")
            StatTile(title: "Sessions", value: "\(st.sessions.count)", detail: "\(st.sessions.filter { $0.last > Date().addingTimeInterval(-86400) }.count) active in 24h")
            StatTile(title: "Compactions, 7 days", value: "\(st.compactions7d)", detail: "\(st.autoCompactions7d) automatic")
            StatTile(title: "API errors, 7 days", value: "\(st.errors7d)", detail: "\(st.errorsToday.count) today")
        }
    }

    @ViewBuilder private func errorsSection(_ st: UsageStats) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("API errors today").font(.headline)
            if st.errorsToday.isEmpty {
                Text(st.errors7d == 0 ? "None in the last 7 days." : "None today (\(st.errors7d) in the last 7 days).")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(st.errorsToday.prefix(20)) { e in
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

    private func cacheHit(_ t: UsageTotals) -> Double { t.cacheHitRate }

    // MARK: Live instances

    @ViewBuilder private var instancesTable: some View {
        let list = model.instances.filter { allProjects || inProject($0.cwd, projectPath) }
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Running instances").font(.headline)
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 4) {
                    GridRow {
                        Text("Instance"); Text("Status"); Text("Tokens"); Text("Context"); Text("CPU"); Text("RAM")
                    }
                    .font(.caption.bold()).foregroundStyle(.secondary)
                    ForEach(list) { inst in
                        let u = model.usage.totals(sessions: inst.sessionIDs)
                        GridRow {
                            HStack(spacing: 5) { StatusDot(instance: inst); Text(inst.name).lineLimit(1) }
                            Text(inst.status.label).foregroundStyle(.secondary)
                            Text(Fmt.tokens(u.tokens)).gridColumnAlignment(.trailing)
                            Text(inst.contextPercent.map { "\(Int($0))%" } ?? "—").gridColumnAlignment(.trailing)
                            Text(String(format: "%.0f%%", inst.cpuPercent)).gridColumnAlignment(.trailing)
                            Text(Fmt.bytes(inst.memoryBytes)).gridColumnAlignment(.trailing)
                        }
                        .font(.caption.monospacedDigit())
                        .onTapGesture { model.focus(inst) }
                    }
                }
            }
        }
    }

    // MARK: Charts

    private func dailyChart(_ st: UsageStats) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Tokens per day, last 30 days").font(.headline)
                Spacer()
                Toggle("Table", isOn: $showTable).toggleStyle(.switch).controlSize(.mini)
                    .help("Show the figures as a table instead of a chart")
            }
            if showTable {
                dailyTable(st)
            } else {
                Chart(st.daily) { p in
                    BarMark(x: .value("Day", p.day, unit: .day), y: .value("Tokens", p.tokens))
                        .foregroundStyle(by: .value("Model", p.family.rawValue))
                        .cornerRadius(2)
                    if let sel = selectedDay, Calendar.current.isDate(sel, inSameDayAs: p.day) {
                        RuleMark(x: .value("Day", sel, unit: .day))
                            .foregroundStyle(.secondary.opacity(0.25))
                            .zIndex(-1)
                            .annotation(position: .top, overflowResolution: .init(x: .fit, y: .disabled)) {
                                DayTooltip(day: sel, points: st.daily.filter { Calendar.current.isDate($0.day, inSameDayAs: sel) })
                            }
                    }
                }
                .chartForegroundStyleScale(domain: st.familiesPresent.map(\.rawValue),
                                           range: st.familiesPresent.map { Palette.color(for: $0) })
                .chartXSelection(value: $selectedDay)
                .chartYAxis { AxisMarks { v in AxisGridLine().foregroundStyle(.quaternary); AxisValueLabel { if let d = v.as(Int.self) { Text(Fmt.tokens(d)) } } } }
                .chartXAxis { AxisMarks(values: .stride(by: .day, count: 7)) { _ in AxisValueLabel(format: .dateTime.month(.abbreviated).day()) } }
                .chartLegend(position: .bottom, alignment: .leading)
                .frame(height: 170)
            }
        }
    }

    private func dailyTable(_ st: UsageStats) -> some View {
        let days = Dictionary(grouping: st.daily, by: \.day).sorted { $0.key > $1.key }.filter { $0.value.contains { $0.tokens > 0 } }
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

    private func hourlyChart(_ st: UsageStats) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Tokens per hour, today").font(.headline)
            Chart(st.hourly) { p in
                BarMark(x: .value("Hour", p.hour, unit: .hour), y: .value("Tokens", p.tokens))
                    .foregroundStyle(Palette.color(for: .opus))
                    .cornerRadius(2)
            }
            .chartYAxis { AxisMarks { v in AxisGridLine().foregroundStyle(.quaternary); AxisValueLabel { if let d = v.as(Int.self) { Text(Fmt.tokens(d)) } } } }
            .chartXAxis { AxisMarks(values: .stride(by: .hour, count: 3)) { _ in AxisValueLabel(format: .dateTime.hour()) } }
            .frame(height: 110)
        }
    }

    private func barList<S: Sequence>(_ title: String, _ items: S, format: @escaping (Double) -> String, footer: String? = nil) -> some View where S.Element == NamedValue {
        let list = Array(items)
        let maxV = list.map(\.value).max() ?? 1
        return VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline)
            if list.isEmpty { Text("No data yet").font(.caption).foregroundStyle(.secondary) }
            ForEach(list) { item in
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

    private func sessions(_ st: UsageStats) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Recent sessions").font(.headline)
            ForEach(st.sessions.prefix(15)) { s in
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(s.title ?? "Session \(s.id.prefix(8))").lineLimit(1)
                        Text("\((s.project as NSString).lastPathComponent) · \(ModelNames.display(s.model)) · \(s.toolCalls) tool calls · \(Fmt.since(s.last))")
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    Text(Fmt.tokens(s.tokens)).font(.caption.monospacedDigit())
                }
                .contextMenu {
                    Button("Resume in a New Instance") { resume(s) }
                    Button("Copy Session ID") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(s.id, forType: .string) }
                }
            }
        }
    }

    private func resume(_ s: SessionInfo) {
        guard let w = model.openWindows.first(where: { model.config($0).role == .terminals }) ?? model.openWindows.first else { return }
        model.newInstance(in: w, resume: SavedInstance(id: UUID(), name: s.title ?? "Resumed", cwd: s.project, windowID: w, sessionID: s.id))
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Token counts come from your Claude Code transcripts in ~/.claude/projects (cache reads included). Plan usage comes from Claude Code itself.")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
}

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

private struct DayTooltip: View {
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
