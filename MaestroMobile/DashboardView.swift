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
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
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
                                ActivityCard()
                                TokensCard()
                                TopCard(title: "Models, 30 days", items: store.merged(\.topModels))
                                TopCard(title: "Projects, 30 days", items: store.merged(\.topProjects))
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
                Text("plan read \(MFmt.since(p, now: now))").font(.caption).foregroundStyle(.secondary)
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
        let live = store.planSource?.session.flatMap { $0.hasReset(at: now) ? nil : $0 }
        let est = store.sessionEstimate(now: now)
        Card(title: "Session (5 hours)", help: live != nil
             ? "Your plan's 5-hour limit, as Claude Code reports it."
             : "Your plan reports no 5-hour limit: this is the current 5-hour window estimated from activity on your Macs (≈).") {
            if let live {
                Gauge(percent: live.usedPercent, marker: live.elapsedFraction(at: now) * 100)
                HStack {
                    Text("\(Int(live.usedPercent.rounded()))% used").font(.title3.weight(.semibold))
                    Spacer()
                    Countdown(label: "resets in", to: live.resetsAt, now: now)
                }
            } else if let e = est {
                let gone = min(1, max(0, now.timeIntervalSince(e.start) / (5 * 3600)))
                Gauge(percent: gone * 100, marker: nil, tint: .teal)
                HStack {
                    VStack(alignment: .leading) {
                        Text("≈ \(MFmt.tokens(e.tokens)) tokens").font(.title3.weight(.semibold))
                        Text("\(e.calls) calls since \(e.start.formatted(date: .omitted, time: .shortened))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Countdown(label: "≈ ends in", to: e.end, now: now)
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
                Gauge(percent: w.usedPercent, marker: elapsed)
                HStack(alignment: .firstTextBaseline) {
                    Text("\(Int(w.usedPercent.rounded()))% used").font(.title3.weight(.semibold))
                    Text(abs(diff) < 5 ? "on pace" : diff > 0 ? "ahead of pace" : "under pace")
                        .font(.caption).foregroundStyle(diff > 5 ? .orange : .secondary)
                    Spacer()
                    Countdown(label: "resets in", to: w.resetsAt, now: now)
                }
                if let f = src?.forecast {
                    Label(f.runsOutAt.map { "At this pace you reach 100% on \($0.formatted(.dateTime.weekday(.wide).hour().minute()))" }
                          ?? "At this pace: about \(Int(f.projectedAtReset.rounded()))% at the reset",
                          systemImage: f.runsOutAt == nil ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(f.runsOutAt == nil ? .green : .orange)
                }
                if let days = src?.weekDays, !days.isEmpty { DayBars(days: days, week: w, now: now) }
            } else {
                Text("Shows after the next Claude Code reply on a Mac.").foregroundStyle(.secondary)
            }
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
        let all: [DashboardSnapshot.DayShare] = {
            var list: [DashboardSnapshot.DayShare] = []
            var day = cal.startOfDay(for: week.start)
            while day <= week.resetsAt {
                list.append(known[day] ?? .init(day: day, percent: nil, estimated: false))
                day = cal.date(byAdding: .day, value: 1, to: day)!
            }
            return list
        }()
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
    @Environment(DashboardStore.self) private var store
    var body: some View {
        Card(title: "Today", help: "From the transcripts on your Macs: time Claude spent on turns, and time between a reply and your next prompt.") {
            HStack {
                Metric(title: "Claude worked", value: MFmt.duration(store.sum(\.workedToday)))
                Metric(title: "Waited for you", value: MFmt.duration(store.sum(\.waitedToday)))
            }
        }
    }
}

private struct TokensCard: View {
    @Environment(DashboardStore.self) private var store
    var body: some View {
        let today = store.sum(\.today), h5 = store.sum(\.last5h), d7 = store.sum(\.last7d), d30 = store.sum(\.last30d)
        Card(title: "Tokens", help: store.snapshots.count > 1 ? "Added up over \(store.snapshots.count) Macs." : nil) {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 12) {
                Metric(title: "Today", value: MFmt.tokens(today.tokens), detail: "\(today.calls) calls")
                Metric(title: "Last 5 h", value: MFmt.tokens(h5.tokens), detail: "\(h5.calls) calls")
                Metric(title: "7 days", value: MFmt.tokens(d7.tokens), detail: "\(d7.calls) calls")
                Metric(title: "30 days", value: MFmt.tokens(d30.tokens), detail: "\(d30.calls) calls")
                Metric(title: "Output today", value: MFmt.tokens(store.sum(\.outputToday)))
                Metric(title: "Sessions", value: "\(store.sum(\.sessions))", detail: "\(store.sum(\.activeSessions24h)) active in 24 h")
                Metric(title: "Compactions", value: "\(store.sum(\.compactions7d))", detail: "7 days")
                Metric(title: "API errors", value: "\(store.sum(\.errors7d))", detail: "\(store.sum(\.errorsToday)) today",
                       alert: store.sum(\.errors7d) > 0)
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
                        Text(MFmt.tokens(Int(i.tokens))).monospacedDigit().foregroundStyle(.secondary)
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
            .chartYAxis { AxisMarks { v in AxisGridLine(); AxisValueLabel { if let n = v.as(Int.self) { Text(MFmt.tokens(n)) } } } }
            .frame(height: 160)
        }
    }
}

private struct ComputersCard: View {
    @Environment(DashboardStore.self) private var store
    let now: Date
    var body: some View {
        Card(title: "Computers", help: "Tokens, sessions and activity come from each Mac's transcripts; plan usage comes from your account (every computer and claude.ai).") {
            ForEach(store.snapshots, id: \.computer) { s in
                let age = now.timeIntervalSince(s.generatedAt)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Image(systemName: "desktopcomputer").foregroundStyle(age < 180 ? .green : .secondary)
                        Text(s.computer).font(.callout.weight(.semibold))
                        Spacer()
                        Text(age < 180 ? "live" : "updated \(MFmt.since(s.generatedAt, now: now))")
                            .font(.caption).foregroundStyle(age < 180 ? .green : .orange)
                    }
                    if let sys = s.system, age < 180 {
                        Text("CPU \(MFmt.percent(sys.cpu)) · load \(String(format: "%.1f", sys.load1)) / \(sys.cores) · RAM \(MFmt.percent(sys.memory))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if age >= 180 {
                        Text("The Mac is asleep, or Maestro is closed.").font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(s.instances, id: \.name) { i in
                        HStack(spacing: 8) {
                            Circle().fill(MFmt.statusColor(i.status)).frame(width: 8, height: 8)
                            Text(i.name).font(.callout).lineLimit(1)
                            Spacer()
                            Text("\(i.status) · \(MFmt.since(i.since, now: now))").font(.caption).foregroundStyle(.secondary)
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
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.15))
                Capsule().fill(tint ?? (percent >= 90 ? .red : percent >= 75 ? .orange : .accentColor))
                    .frame(width: max(4, g.size.width * min(percent, 100) / 100))
                if let marker {
                    Rectangle().fill(Color.primary.opacity(0.8)).frame(width: 2, height: 14)
                        .offset(x: g.size.width * min(marker, 100) / 100 - 1)
                }
            }
        }
        .frame(height: 10)
    }
}

struct Countdown: View {
    let label: String
    let to: Date
    let now: Date
    var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            Text(label).font(.caption2).foregroundStyle(.secondary)
            Text(MFmt.countdown(to.timeIntervalSince(now))).font(.title3.monospacedDigit().weight(.semibold))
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

enum MFmt {
    static func tokens(_ n: Int) -> String {
        let d = Double(n)
        switch d {
        case 1_000_000_000...: return String(format: "%.2fB", d / 1e9)
        case 1_000_000...: return String(format: "%.1fM", d / 1e6)
        case 1_000...: return String(format: "%.1fk", d / 1e3)
        default: return "\(n)"
        }
    }
    static func duration(_ t: Double) -> String {
        let s = Int(max(0, t))
        if s < 60 { return "\(s) s" }
        if s < 3600 { return "\(s / 60) min" }
        return String(format: "%d h %02d", s / 3600, (s % 3600) / 60)
    }
    /// 2d 05:19:33, or 04:12:09 under a day.
    static func countdown(_ t: TimeInterval) -> String {
        let s = Int(max(0, t))
        let d = s / 86400, h = (s % 86400) / 3600, m = (s % 3600) / 60, sec = s % 60
        return d > 0 ? String(format: "%dd %02d:%02d:%02d", d, h, m, sec) : String(format: "%02d:%02d:%02d", h, m, sec)
    }
    static func since(_ d: Date, now: Date = Date()) -> String {
        let s = Int(max(0, now.timeIntervalSince(d)))
        if s < 60 { return "\(s) s ago" }
        if s < 3600 { return "\(s / 60) min ago" }
        if s < 86400 { return "\(s / 3600) h ago" }
        return "\(s / 86400) d ago"
    }
    static func percent(_ f: Double) -> String { "\(Int((f * 100).rounded()))%" }
    static func statusColor(_ status: String) -> Color {
        switch status {
        case "Working": .green
        case "Waiting for you": .orange
        case "Starting": .blue
        default: .gray
        }
    }
}
