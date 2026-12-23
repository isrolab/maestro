import SwiftUI

/// Plan usage bars, like claude.ai › Settings › Usage.
struct PlanUsageView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let plan = model.plan
        TimelineView(.periodic(from: .now, by: 30)) { _ in
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Plan usage").font(.headline)
                    Spacer()
                    if let t = plan.updatedAt {
                        Text("updated \(Fmt.since(t))").font(.caption).foregroundStyle(.secondary)
                    }
                }
                if plan.hasData {
                    if let s = plan.session {
                        LimitBar(title: "Current session", window: s, resetText: Self.resetIn(s))
                        ResetCountdown(label: "Session resets in", date: s.resetsAt, compact: true)
                    }
                    if let w = plan.week {
                        LimitBar(title: "This week", window: w, resetText: Self.resetDay(w))
                        WeekForecastView(week: w, history: plan.history)
                    }
                } else {
                    Text(model.trackingAllSessions
                         ? "Waiting for the next reply in any Claude Code session: Claude Code reports your plan usage (the same as claude.ai › Settings › Usage) after each reply."
                         : "Waiting for a reply in a Maestro instance: Claude Code reports your plan usage (the same as claude.ai › Settings › Usage) after each reply. To also use your other Claude Code sessions, track all sessions below.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 6) {
                    Image(systemName: model.trackingAllSessions ? "checkmark.circle.fill" : "circle.dashed")
                        .foregroundStyle(model.trackingAllSessions ? Color.green : Color.secondary)
                    Text(model.trackingAllSessions ? "Tracking all your Claude Code sessions" : "Tracking Maestro instances only")
                    Spacer()
                    Button(model.trackingAllSessions ? "Stop…" : "Track all sessions…") { model.toggleTrackAllSessions() }
                        .controlSize(.small)
                        .help(model.trackingAllSessions
                              ? "Stop reading plan usage from Claude Code sessions outside Maestro (restores your status line)"
                              : "Also read plan usage from Claude Code sessions outside Maestro (edits your status line, with a backup)")
                }
                .font(.caption)
            }
        }
    }

    static func resetIn(_ w: LimitWindow) -> String {
        if w.hasReset { return "Reset — new window starts with your next message" }
        let s = Int(w.resetsAt.timeIntervalSinceNow)
        let h = s / 3600, m = (s % 3600) / 60
        return "Resets in " + (h > 0 ? "\(h) h \(m) min" : "\(m) min")
    }

    static func resetDay(_ w: LimitWindow) -> String {
        if w.hasReset { return "Reset" }
        return "Resets " + w.resetsAt.formatted(.dateTime.weekday(.wide).hour().minute())
    }
}

private struct LimitBar: View {
    let title: String
    let window: LimitWindow
    let resetText: String

    var body: some View {
        let pct = window.hasReset ? 0 : window.usedPercent
        let level: (Color, String?) = pct >= 90 ? (.red, "exclamationmark.octagon.fill")
            : pct >= 75 ? (.orange, "exclamationmark.triangle.fill") : (.accentColor, nil)
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                    Text(resetText).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if let icon = level.1 { Image(systemName: icon).foregroundStyle(level.0) }
                Text("\(Int(pct.rounded()))% used").monospacedDigit()
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule().fill(level.0).frame(width: max(4, g.size.width * min(pct, 100) / 100))
                    // Where "now" is within the window: compare it with the fill to see your pace.
                    Rectangle()
                        .fill(Color.primary.opacity(0.7))
                        .frame(width: 2, height: 14)
                        .offset(x: g.size.width * window.elapsedFraction - 1)
                }
            }
            .frame(height: 8)
            .padding(.vertical, 3)
            Text(paceText(pct)).font(.caption2).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func paceText(_ pct: Double) -> String {
        let elapsed = window.elapsedFraction * 100
        guard !window.hasReset, elapsed > 2 else { return "" }
        let diff = pct - elapsed
        if abs(diff) < 5 { return "On pace (\(Int(elapsed))% of the window elapsed)" }
        return diff > 0
            ? "Ahead of pace: \(Int(pct))% used, \(Int(elapsed))% of the window elapsed"
            : "Under pace: \(Int(pct))% used, \(Int(elapsed))% of the window elapsed"
    }
}

/// One-line version for the sidebar.
struct PlanUsageCompact: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let plan = model.plan
        if plan.hasData {
            HStack {
                if let s = plan.session {
                    Text("Session \(s.hasReset ? 0 : Int(s.usedPercent.rounded()))%")
                        .foregroundStyle(color(s))
                }
                Spacer()
                if let w = plan.week {
                    Text("Week \(w.hasReset ? 0 : Int(w.usedPercent.rounded()))%")
                        .foregroundStyle(color(w))
                }
            }
            .help("Your plan usage, as on claude.ai › Settings › Usage")
            if let w = plan.week, !w.hasReset {
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    HStack {
                        Text("Week resets in").foregroundStyle(.secondary)
                        Spacer()
                        Text(Fmt.countdown(w.resetsAt.timeIntervalSince(ctx.date))).monospacedDigit()
                    }
                }
                .help("Live countdown to the weekly reset (" + w.resetsAt.formatted(.dateTime.weekday(.wide).hour().minute()) + ")")
            }
        }
    }
    private func color(_ w: LimitWindow) -> Color {
        let p = w.hasReset ? 0 : w.usedPercent
        return p >= 90 ? .red : p >= 75 ? .orange : .primary
    }
}


/// A live countdown to a reset, updated every second.
struct ResetCountdown: View {
    let label: String
    let date: Date
    var compact = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let left = date.timeIntervalSince(ctx.date)
            if compact {
                HStack {
                    Text(label).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Text(left > 0 ? Fmt.countdown(left) : "now").font(.caption.monospacedDigit())
                }
            } else {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(label).font(.caption).foregroundStyle(.secondary)
                        Text(date.formatted(.dateTime.weekday(.wide).day().month().hour().minute()))
                            .font(.caption2).foregroundStyle(.tertiary)
                    }
                    Spacer()
                    Text(left > 0 ? Fmt.countdown(left) : "Reset")
                        .font(.system(size: 22, weight: .semibold, design: .rounded).monospacedDigit())
                        .contentTransition(.numericText())
                }
                .padding(10)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// Live countdown, forecast at the reset, and how much each day of the window used.
struct WeekForecastView: View {
    let week: LimitWindow
    let history: PlanHistory
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ResetCountdown(label: "Weekly reset in", date: week.resetsAt)
            TimelineView(.periodic(from: .now, by: 60)) { ctx in
                let usage = model.usage
                let _ = usage.version
                if let f = history.forecast(for: week, now: ctx.date, tokens: { usage.tokens(from: $0, to: $1) }) {
                    forecastLine(f)
                    dayBars(f)
                }
            }
        }
    }

    @ViewBuilder private func forecastLine(_ f: WeekForecast) -> some View {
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
                 + (f.recentRate ? "over the last 24 hours" : "since the window started")
                 + String(format: " · %.0f%% per day", f.ratePerHour * 24))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func dayBars(_ f: WeekForecast) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Share of the week used each day").font(.caption.bold())
            let maxP = max(5, f.days.compactMap(\.percent).max() ?? 0)
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(f.days) { d in
                    VStack(spacing: 2) {
                        Text(d.percent.map { (d.estimated ? "≈" : "") + "\(Int($0.rounded()))%" } ?? "—")
                            .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                        UnevenRoundedRectangle(topLeadingRadius: 3, topTrailingRadius: 3)
                            .fill(d.isToday ? Color.accentColor : Color.accentColor.opacity(0.6))
                            .opacity(d.estimated ? 0.45 : 1)
                            .overlay(UnevenRoundedRectangle(topLeadingRadius: 3, topTrailingRadius: 3)
                                .strokeBorder(Color.accentColor.opacity(d.estimated ? 0.8 : 0), style: StrokeStyle(lineWidth: 1, dash: [2, 2])))
                            .frame(height: max(2, 44 * (d.percent ?? 0) / maxP))
                        Text(d.day.formatted(.dateTime.weekday(.abbreviated)))
                            .font(.caption2).foregroundStyle(d.isToday ? .primary : .secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .help(d.day.formatted(.dateTime.weekday(.wide).day().month()) + ": "
                          + (d.percent.map { String(format: "%.1f", $0) + "% of the weekly limit" } ?? "no data")
                          + (d.estimated ? " (estimated from tokens used that day)" : ""))
                }
            }
            .frame(height: 76)
            if f.days.contains(where: \.estimated) {
                Text("≈ Estimated: the change between two readings is split by the tokens used each day. Days become exact as Maestro records readings while it runs.")
                    .font(.caption2).foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
