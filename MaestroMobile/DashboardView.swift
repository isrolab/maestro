import SwiftUI
import Charts

/// The usage bar's figures as a dashboard: one column on iPhone, a grid on iPad.
struct DashboardView: View {
    @Environment(DashboardStore.self) private var store
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var showSettings = false

    var body: some View {
        NavigationStack {
            ScrollView {
                // Gauges and the "live" state move every 30 s; only the countdowns and "x ago" texts tick every
                // second (`Countdown`, `SinceText`), so the cards aren't rebuilt every second.
                TimelineView(.periodic(from: .now, by: 30)) { ctx in
                    let now = ctx.date
                    VStack(alignment: .leading, spacing: 14) {
                        header(now: now)
                        if let e = store.error { Card { Text(e).font(.callout).foregroundStyle(.orange) } }
                        if !store.snapshots.isEmpty {
                            let columns = sizeClass == .regular ? [GridItem(.adaptive(minimum: 340), spacing: 14, alignment: .top)]
                                                                : [GridItem(.flexible())]
                            LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
                                SessionCard(now: now)
                                WeekCard(now: now)
                                let current = store.current(at: now)
                                ActivityCard(macs: current)
                                TokensCard(macs: current)
                                TopCard(title: "Models, \(store.topPeriod)", items: current.merged(\.topModels))
                                TopCard(title: "Projects, \(store.topPeriod)", items: current.merged(\.topProjects))
                                DailyChartCard()
                                ComputersCard(now: now)
                            }
                        }
                    }
                    .padding()
                }
            }
            .refreshable { store.refresh() }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Maestro")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("Settings")
                }
            }
            .sheet(isPresented: $showSettings) { MobileSettingsView() }
        }
    }

    @ViewBuilder private func header(now: Date) -> some View {
        HStack(alignment: .firstTextBaseline) {
            if let a = store.account {
                VStack(alignment: .leading, spacing: 2) {
                    Text(a.signedIn ? "\(a.plan) plan" : "Signed out").font(.headline)
                        .foregroundStyle(a.signedIn ? Color.primary : Color.orange)
                    Text(a.name.isEmpty ? a.email : a.name).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if let p = store.planSource?.planUpdatedAt {
                SinceText(prefix: "plan read ", date: p).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: Cards

struct Card<Content: View>: View {
    var title: String?
    var help: String?
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title {
                HStack {
                    Text(title).font(.headline)
                    Spacer()
                }
            }
            content
            if let help { Text(help).font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }
}

private struct SessionCard: View {
    @Environment(DashboardStore.self) private var store
    let now: Date
    var body: some View {
        let live = store.session.flatMap { $0.hasReset(at: now) ? nil : $0 }
        let est = store.sessionEstimate(now: now)
        Card(title: "Session (5 hours)", help: live != nil
             ? "Your plan's 5-hour limit, as Claude Code reports it."
             : "Your plan reports no 5-hour limit: this is the current 5-hour window estimated from activity on your Macs (≈).") {
            if let live {
                Gauge(percent: live.usedPercent, marker: live.elapsedFraction(at: now) * 100, title: "Session")
                HStack {
                    Text("\(Int(live.usedPercent.rounded()))% used").font(.title3.weight(.semibold))
                    Spacer()
                    Countdown(label: "resets in", to: live.resetsAt)
                }
            } else if let e = est {
                let gone = min(1, max(0, now.timeIntervalSince(e.start) / (5 * 3600)))
                Gauge(percent: gone * 100, marker: nil, tint: .teal, title: "Session, time gone")
                HStack {
                    VStack(alignment: .leading) {
                        Text("≈ \(Fmt.tokens(e.tokens)) tokens").font(.title3.weight(.semibold))
                        Text("\(e.calls) calls since \(e.start.formatted(date: .omitted, time: .shortened))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Countdown(label: "≈ ends in", to: e.end)
                }
            } else {
                Text("No session open: it starts with your next Claude Code message.").foregroundStyle(.secondary)
            }
        }
    }
}

private struct WeekCard: View {
    @Environment(DashboardStore.self) private var store
    let now: Date
    var body: some View {
        let src = store.planSource
        Card(title: "This week", help: "Blue: share of your weekly limit used (all computers and claude.ai). Tick: how much of the 7 days has passed.") {
            if let w = src?.week, !w.hasReset(at: now) {
                let elapsed = w.elapsedFraction(at: now) * 100
                let diff = w.usedPercent - elapsed
                Gauge(percent: w.usedPercent, marker: elapsed, title: "This week")
                HStack(alignment: .firstTextBaseline) {
                    Text("\(Int(w.usedPercent.rounded()))% used").font(.title3.weight(.semibold))
                    Text(abs(diff) < 5 ? "on pace" : diff > 0 ? "ahead of pace" : "under pace")
                        .font(.caption).foregroundStyle(diff > 5 ? .orange : .secondary)
                    Spacer()
                    Countdown(label: "resets in", to: w.resetsAt)
                }
                if let f = src?.forecast {
                    let (icon, color, text) = Self.outlook(.init(usedPercent: w.usedPercent, projectedAtReset: f.projectedAtReset, runsOutAt: f.runsOutAt))
                    Label(text, systemImage: icon).font(.callout).foregroundStyle(color)
                }
                if let days = src?.weekDays, !days.isEmpty { DayBars(days: days, week: w, now: now) }
            } else {
                Text("Shows after the next Claude Code reply on a Mac.").foregroundStyle(.secondary)
            }
        }
    }
}

private extension WeekCard {
    static func outlook(_ o: PlanOutlook) -> (icon: String, color: Color, text: String) {
        switch o {
        case .reached: ("exclamationmark.octagon.fill", .red, "Weekly limit reached")
        case .runsOut(let date): ("exclamationmark.triangle.fill", .orange, "At this pace you reach 100% on \(date.formatted(.dateTime.weekday(.wide).hour().minute()))")
        case .close(let p): ("exclamationmark.triangle.fill", .orange, "At this pace: about \(Int(p.rounded()))% at the reset, close to the limit")
        case .fine(let p): ("checkmark.circle.fill", .green, "At this pace: about \(Int(p.rounded()))% at the reset")
        }
    }
}

private struct DayBars: View {
    let days: [DashboardSnapshot.DayShare]
    let week: DashboardSnapshot.Limit
    let now: Date
    var body: some View {
        let maxP = max(5, days.compactMap(\.percent).max() ?? 0)
        let cal = Calendar.current
        // Every day of the window, up to the reset (days still to come stay empty), as in the Mac's bar.
        let known = Dictionary(days.map { (cal.startOfDay(for: $0.day), $0) }, uniquingKeysWith: { a, _ in a })
        let all = cal.days(from: week.start, through: week.resetsAt).map { known[$0] ?? .init(day: $0, percent: nil, estimated: false) }
        HStack(alignment: .bottom, spacing: 6) {
            ForEach(all, id: \.day) { d in
                let p = d.percent ?? 0
                let today = cal.isDate(d.day, inSameDayAs: now)
                VStack(spacing: 3) {
                    Text(d.percent == nil ? " " : "\(d.estimated ? "≈" : "")\(Int(p.rounded()))%")
                        .font(.system(size: 10).monospacedDigit()).foregroundStyle(.secondary)
                    ZStack(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: 3).fill(Color.secondary.opacity(0.12)).frame(height: 40)
                        if d.percent != nil {
                            RoundedRectangle(cornerRadius: 3).fill(Color.accentColor.opacity(today ? 1 : 0.55))
                                .frame(height: max(2, 40 * p / maxP))
                        }
                    }
                    Text(d.day.formatted(.dateTime.weekday(.abbreviated)))
                        .font(.system(size: 10, weight: today ? .bold : .regular))
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}

private struct ActivityCard: View {
    let macs: [DashboardSnapshot]
    var body: some View {
        Card(title: "Today", help: "From the transcripts on your Macs: time Claude spent on turns, and time between a reply and your next prompt.") {
            HStack {
                Metric(title: "Claude worked", value: Fmt.duration(macs.sum(\.workedToday)))
                Metric(title: "Waited for you", value: Fmt.duration(macs.sum(\.waitedToday)))
            }
        }
    }
}

private struct TokensCard: View {
    let macs: [DashboardSnapshot]
    var body: some View {
        let today = macs.sum(\.today), h5 = macs.sum(\.last5h), d7 = macs.sum(\.last7d), d30 = macs.sum(\.last30d)
        Card(title: "Tokens", help: macs.count > 1 ? "Added up over \(macs.count) Macs." : nil) {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 12) {
                Metric(title: "Today", value: Fmt.tokens(today.tokens), detail: "\(today.calls) calls")
                Metric(title: "Last 5 h", value: Fmt.tokens(h5.tokens), detail: "\(h5.calls) calls")
                Metric(title: "7 days", value: Fmt.tokens(d7.tokens), detail: "\(d7.calls) calls")
                Metric(title: "30 days", value: Fmt.tokens(d30.tokens), detail: "\(d30.calls) calls")
                Metric(title: "Output today", value: Fmt.tokens(macs.sum(\.outputToday)))
                Metric(title: "Sessions", value: "\(macs.sum(\.sessions))", detail: "\(macs.sum(\.activeSessions24h)) active in 24 h")
                Metric(title: "Compactions", value: "\(macs.sum(\.compactions7d))", detail: "7 days")
                Metric(title: "API errors", value: "\(macs.sum(\.errors7d))", detail: "\(macs.sum(\.errorsToday)) today",
                       alert: macs.sum(\.errors7d) > 0)
            }
        }
    }
}

private struct TopCard: View {
    let title: String
    let items: [DashboardSnapshot.Named]
    var body: some View {
        Card(title: title) {
            let top = items.first?.tokens ?? 1
            if items.isEmpty { Text("—").foregroundStyle(.secondary) }
            ForEach(items, id: \.name) { i in
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(i.name).lineLimit(1)
                        Spacer()
                        Text(Fmt.tokens(Int(i.tokens))).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .font(.callout)
                    GeometryReader { g in
                        Capsule().fill(Color.accentColor.opacity(0.6)).frame(width: max(3, g.size.width * i.tokens / max(top, 1)))
                    }
                    .frame(height: 4)
                }
            }
        }
    }
}

private struct DailyChartCard: View {
    @Environment(DashboardStore.self) private var store
    var body: some View {
        Card(title: "Tokens per day, 30 days") {
            Chart(store.tokensPerDay, id: \.day) { d in
                BarMark(x: .value("Day", d.day, unit: .day), y: .value("Tokens", d.tokens))
                    .foregroundStyle(Color.accentColor)
            }
            .chartYAxis { AxisMarks { v in AxisGridLine(); AxisValueLabel { if let n = v.as(Int.self) { Text(Fmt.tokens(n)) } } } }
            .frame(height: 160)
        }
    }
}

private struct ComputersCard: View {
    @Environment(DashboardStore.self) private var store
    let now: Date
    var body: some View {
        Card(title: "Computers", help: "Tokens, sessions and activity come from each Mac's transcripts; plan usage comes from your account (every computer and claude.ai).") {
            ForEach(store.snapshots, id: \.key) { s in
                let live = s.isLive(at: now)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Image(systemName: "desktopcomputer").foregroundStyle(live ? .green : .secondary)
                        Text(s.computer).font(.callout.weight(.semibold))
                        Spacer()
                        Group {
                            if live { Text("live") } else { SinceText(prefix: "updated ", date: s.generatedAt) }
                        }
                        .font(.caption).foregroundStyle(live ? .green : .orange)
                    }
                    if let sys = s.system, live {
                        Text("CPU \(Fmt.percent(sys.cpu)) · load \(String(format: "%.1f", sys.load1)) / \(sys.cores) · RAM \(Fmt.percent(sys.memory))" + (sys.disk.map { " · Disk \(Fmt.percent($0))" } ?? ""))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if !live {
                        Text("The Mac is asleep, or Maestro is closed.").font(.caption).foregroundStyle(.secondary)
                    }
                    // What they did when the Mac last wrote, not what they do now.
                    ForEach(s.instances, id: \.name) { i in
                        HStack(spacing: 8) {
                            Circle().fill(live ? Color.status(i) : .gray).frame(width: 8, height: 8)
                            Text(i.name).font(.callout).lineLimit(1)
                            Spacer()
                            Group {
                                if live { SinceText(prefix: "\(i.status) · ", date: i.since) } else { Text("Last seen: \(i.status.lowercased())") }
                            }
                            .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }
}

// MARK: Pieces

struct Gauge: View {
    var percent: Double
    var marker: Double?
    var tint: Color?
    /// What it measures, for VoiceOver.
    var title = "Usage"
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.15))
                Capsule().fill(tint ?? UsageLevel(percent: percent).color)
                    .frame(width: max(4, g.size.width * min(percent, 100) / 100))
                if let marker {
                    Rectangle().fill(Color.primary.opacity(0.8)).frame(width: 2, height: 14)
                        .offset(x: g.size.width * min(marker, 100) / 100 - 1)
                }
            }
        }
        .frame(height: 10)
        .accessibilityElement()
        .accessibilityLabel(title)
        .accessibilityValue("\(Int(min(percent, 100).rounded()))%"
                            + (marker.map { ", \(Int(min($0, 100).rounded()))% of the time gone" } ?? ""))
    }
}

/// A countdown that ticks every second on its own.
struct Countdown: View {
    let label: String
    let to: Date
    var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            Text(label).font(.caption2).foregroundStyle(.secondary)
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                Text(Fmt.countdown(to.timeIntervalSince(ctx.date))).font(.title3.monospacedDigit().weight(.semibold))
            }
        }
    }
}

/// "prefix" + "5m ago", kept current every second on its own.
struct SinceText: View {
    var prefix = ""
    let date: Date
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            Text(prefix + Fmt.since(date, now: ctx.date))
        }
    }
}

struct Metric: View {
    var title: String
    var value: String
    var detail: String?
    var alert = false
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.weight(.semibold).monospacedDigit()).foregroundStyle(alert ? .orange : .primary)
            // Always one detail line, so metrics side by side stay aligned.
            Text(detail ?? " ").font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension Color {
    /// Colour of an instance's status (its stable key; worked out from the label in an older Mac's file).
    static func status(_ instance: DashboardSnapshot.Instance) -> Color {
        switch instance.kind {
        case "working": .green
        case "waiting": .orange
        case "starting": .blue
        default: .gray
        }
    }
}
