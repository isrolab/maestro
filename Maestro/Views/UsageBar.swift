import SwiftUI
import AppKit

/// A slim, half-transparent bar that floats above every app, on every Space and over full-screen apps:
/// plan usage (5-hour session and week, pace, live reset countdowns, share per day), Claude worked / waited,
/// token totals, the top models and projects of the last 7 days, CPU / RAM / disk, and which computers the figures cover; one or two rows.
/// While a Maestro window is visible on any screen it is docked across the top of that window instead (`docked`).
/// The figures the rest of the main window doesn't repeat. Window ▸ Show or Hide Usage Bar (⌥⌘U); drag it anywhere, right-click for
/// sections, rows and opacity.
///
/// Each section is a view of its own that reads only the model figures it shows, so a CPU change every 3 s redraws the
/// rings and not the whole bar.
struct UsageBarView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("usageBarOpacity") private var opacity = 0.5
    @AppStorage("usageBarShowAccount") private var showAccount = true
    @AppStorage("usageBarShowSession") private var showSession = true
    @AppStorage("usageBarShowWeek") private var showWeek = true
    @AppStorage("usageBarShowTokens") private var showTokens = true
    @AppStorage("usageBarShowTop") private var showTop = true
    @AppStorage("usageBarShowActivity") private var showActivity = true
    @AppStorage("usageBarShowSystem") private var showSystem = true
    @AppStorage("usageBarShowComputers") private var showComputers = true
    @AppStorage("usageBarTwoRows") private var twoRows = false
    /// The floating bar as a narrow column (Settings › General); the docked one is always horizontal.
    @AppStorage("usageBarVertical") private var vertical = false
    @AppStorage("usageBarTwoColumns") private var twoColumns = false

    /// Fixed across the top of a Maestro window instead of floating.
    var docked = false
    @AppStorage("usageBarRowsChosen") private var rowsChosen = false

    var body: some View {
        // Totals refresh every 30 s (and whenever new transcript lines are read);
        // the countdowns tick every second on their own.
        TimelineView(.periodic(from: .now, by: 30)) { ctx in
            if docked { dockedRows(now: ctx.date) }
            else if vertical { columns(two: twoColumns, now: ctx.date).environment(\.usageBarVertical, true) }
            else { rows(two: twoRows, now: ctx.date) }
        }
        .modifier(UsageBarFrame(docked: docked, opacity: opacity))
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }

    /// One row if the window is wide enough (unless you picked two), else two, else two that scroll sideways.
    private func dockedRows(now: Date) -> some View {
        ViewThatFits(in: .horizontal) {
            if !(twoRows && rowsChosen) { rows(two: false, now: now) }
            rows(two: true, now: now)
            ScrollView(.horizontal, showsIndicators: false) { rows(two: true, now: now) }
        }
    }

    private func rows(two: Bool, now: Date) -> some View {
        let first = row1, second = row2
        return VStack(alignment: .leading, spacing: 0) {
            if two {
                VStack(alignment: .leading, spacing: 8) {
                    // fixedSize on each row: a row must never be squeezed to the other row's width.
                    if !first.isEmpty { HStack(alignment: .center, spacing: 16) { sections(first, now: now) }.fixedSize() }
                    if !first.isEmpty && !second.isEmpty { Rectangle().fill(.white.opacity(0.12)).frame(height: 1) }
                    if !second.isEmpty { HStack(alignment: .center, spacing: 16) { sections(second, now: now) }.fixedSize() }
                }
            } else {
                HStack(alignment: .center, spacing: 16) { sections(first + second, now: now) }.fixedSize()
            }
            if first.isEmpty && second.isEmpty {
                Text("Usage bar: right-click to choose what to show").font(.caption)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .fixedSize()
    }

    /// The rows' sections stacked instead, in one column or two.
    private func columns(two: Bool, now: Date) -> some View {
        let first = row1, second = row2
        return HStack(alignment: .top, spacing: 14) {
            if first.isEmpty && second.isEmpty {
                Text("Usage bar: right-click to choose what to show").font(.caption).frame(width: UsageBarColumn.width)
            } else if two && !first.isEmpty && !second.isEmpty {
                column(first, now: now)
                Rectangle().fill(.white.opacity(0.18)).frame(width: 1)
                column(second, now: now)
            } else {
                column(first + second, now: now)
            }
        }
        .padding(14)
        .fixedSize()
    }

    private func column(_ list: [UsageBarSection], now: Date) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(list.enumerated()), id: \.element) { i, section in
                if i > 0 { Rectangle().fill(.white.opacity(0.18)).frame(height: 1) }
                section.view(now: now)
            }
        }
        .frame(width: UsageBarColumn.width, alignment: .leading)
    }

    /// Plan usage and Claude's time on the first row; tokens, top lists, machine and computers on the second.
    private var row1: [UsageBarSection] {
        var v: [UsageBarSection] = []
        // Always first and never hidden: Claude stopped answering, or just came back.
        if model.outage != nil { v.append(.outage) }
        else if model.outageRecovered != nil { v.append(.recovered) }
        if showAccount, model.account.info != nil { v.append(.account) }
        if showSession { v.append(.session) }
        if showWeek { v.append(.week) }
        if showActivity { v.append(.activity) }
        return v
    }

    private var row2: [UsageBarSection] {
        var v: [UsageBarSection] = []
        if showTokens { v.append(.tokens) }
        if showTop { v.append(.top) }
        if showSystem { v.append(.system) }
        if showComputers { v.append(.computers) }
        return v
    }

    /// Sections separated by thin dividers.
    @ViewBuilder private func sections(_ list: [UsageBarSection], now: Date) -> some View {
        ForEach(Array(list.enumerated()), id: \.element) { i, section in
            if i > 0 { divider }
            section.view(now: now)
        }
    }

    private var divider: some View {
        Rectangle().fill(.white.opacity(0.18)).frame(width: 1, height: 38)
    }
}

/// Floating: a half-transparent rounded strip the size of its content. Docked: the window's full width, opaque, with
/// the same right-click menu. It stays while Maestro is in the background: you read it there when the window is on
/// another screen, and taking it out would resize every terminal.
private struct UsageBarFrame: ViewModifier {
    let docked: Bool
    let opacity: Double

    func body(content: Content) -> some View {
        if docked {
            content
                .frame(maxWidth: .infinity)
                .fixedSize(horizontal: false, vertical: true)
                .background(Color(white: 0.09))
                .overlay(alignment: .bottom) { Rectangle().fill(.white.opacity(0.12)).frame(height: 1) }
                .overlay(UsageBarMouse())
        } else {
            content
                .fixedSize()
                .shadow(color: .black.opacity(0.6), radius: 1, y: 0.5)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.black.opacity(opacity)))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.12)))
        }
    }
}

/// Lays the docked bar over the top of the window's split view, under the toolbar; the columns pad themselves by its
/// `height`. (Stacking it above the split view needs a window without `.fullSizeContentView`: see CLAUDE.md.)
struct DockedUsageBar: ViewModifier {
    let shown: Bool
    @Binding var height: CGFloat

    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            if shown {
                UsageBarView(docked: true)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            }
        }
    }
}

/// The sections of the bar, in the order they can appear.
enum UsageBarSection: Hashable {
    case outage, recovered, account, session, week, activity, tokens, top, system, computers

    @MainActor @ViewBuilder func view(now: Date) -> some View {
        switch self {
        case .outage: UsageBarOutage()
        case .recovered: UsageBarRecovered()
        case .account: UsageBarAccount(now: now)
        case .session: UsageBarSession(now: now)
        case .week: UsageBarWeek(now: now)
        case .activity: UsageBarActivity()
        case .tokens: UsageBarTokens()
        case .top: UsageBarTop()
        case .system: UsageBarSystem()
        case .computers: UsageBarComputers()
        }
    }
}

private extension Color {
    static func usageTint(_ percent: Double) -> Color { UsageLevel(percent: percent).color }
}

// MARK: Claude stopped / works again

private struct UsageBarOutage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.usageBarVertical) private var vertical

    var body: some View {
        if let o = model.outage {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: "exclamationmark.octagon.fill").font(.system(size: 20)).foregroundStyle(.red)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Claude stopped").font(.caption).foregroundStyle(.white.opacity(0.75))
                    Text(o.headline).font(.system(size: 15, weight: .semibold))
                    Text("since \(o.since.formatted(date: .omitted, time: .shortened)) · " + Fmt.since(o.lastFailure))
                        .font(.caption2).foregroundStyle(.white.opacity(0.7))
                }
                .fixedSize(horizontal: !vertical, vertical: true)
            }
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 8).fill(.red.opacity(0.35)))
            .help((o.message.isEmpty ? o.headline : o.message)
                  + "\n\nClaude Code sessions get this error instead of an answer. It goes away by itself at the next "
                  + "reply that works, in any session.")
        }
    }
}

private struct UsageBarRecovered: View {
    @Environment(AppModel.self) private var model
    @Environment(\.usageBarVertical) private var vertical

    var body: some View {
        if let r = model.outageRecovered {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 20)).foregroundStyle(.green)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Claude works again").font(.system(size: 15, weight: .semibold))
                    Text("stopped \(Fmt.duration(r.at.timeIntervalSince(r.since))): \(r.headline.lowercased())")
                        .font(.caption2).foregroundStyle(.white.opacity(0.7))
                }
                .fixedSize(horizontal: !vertical, vertical: true)
            }
            .help("Claude stopped at \(r.since.formatted(date: .omitted, time: .shortened)) (\(r.headline.lowercased())) "
                  + "and answered again at \(r.at.formatted(date: .omitted, time: .shortened)).")
        }
    }
}

// MARK: Plan usage

/// The 5-hour session and its countdown. It doesn't depend on the week: it stays while the week waits
/// for a fresh reading.
private struct UsageBarSession: View {
    let now: Date
    @Environment(AppModel.self) private var model
    @Environment(\.usageBarVertical) private var vertical

    /// The current 5-hour session window, worked out from your activity (`UsageStats.windowStart`): it starts at
    /// the first message after a gap of 5 hours or more, or 5 hours after the previous window started when you
    /// work without such a gap. Used when the plan reports no 5-hour limit.
    struct SessionEstimate { var start: Date; var end: Date; var tokens: Int; var calls: Int }

    var body: some View {
        let plan = model.plan
        let _ = model.usage.version
        let est = estimatedSession()
        UsageBarStack(spacing: 16) {
            sessionGauge(plan.session, estimate: est)
            sessionCountdown(plan.session, estimate: est)
        }
        .help(plan.updatedAt.map { "Plan usage updated \(Fmt.since($0))" } ?? "")
    }

    private func estimatedSession() -> SessionEstimate? {
        let st = model.usage.stats(project: nil)
        guard let start = st.windowStart else { return nil }
        let end = start.addingTimeInterval(5 * 3600)
        guard end > now else { return nil }
        let t = model.usage.totals(since: start)
        return SessionEstimate(start: start, end: end, tokens: t.tokens, calls: t.messages)
    }

    /// The 5-hour session: the plan's limit when Claude Code reports one (% used), else the current window
    /// estimated from your activity (tokens used, time gone).
    private func sessionGauge(_ s: LimitWindow?, estimate e: SessionEstimate?) -> some View {
        let live = s.flatMap { $0.hasReset ? nil : $0 }
        let value: String
        let fill: Double, marker: Double
        let note: String
        let help: String
        if let live {
            let elapsed = live.elapsedFraction * 100, diff = live.usedPercent - elapsed
            let pace = abs(diff) < 5 ? "on pace" : diff > 0 ? "ahead of pace" : "under pace"
            value = "\(Int(live.usedPercent.rounded()))%"
            fill = live.usedPercent / 100; marker = live.elapsedFraction
            note = "\(pace) · \(Int(elapsed))% of 5 h gone"
            help = "5-hour session limit: \(Int(live.usedPercent))% used. Tick: how much of the 5 hours has passed."
        } else if let e {
            let gone = min(1, max(0, Date().timeIntervalSince(e.start) / (5 * 3600)))
            value = Fmt.tokens(e.tokens)
            fill = gone; marker = gone
            note = "≈ \(Int(gone * 100))% of 5 h gone · \(e.calls) calls"
            help = "Your plan reports no 5-hour limit, so there is no % to show. This is the current 5-hour window "
                + "worked out from your activity: it started at \(e.start.formatted(date: .omitted, time: .shortened)) "
                + "(first message after a 5-hour gap, or 5 hours after the previous window started). Bar: time gone. Value: tokens used in it."
        } else {
            value = "—"; fill = 0; marker = 0
            note = "starts with your next message"
            help = "No Claude Code activity in the last 5 hours: a new session window starts with your next message."
        }
        return VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text("This session").font(.caption).foregroundStyle(.white.opacity(0.75))
                Spacer(minLength: 8)
                Text(value).font(.system(size: 15, weight: .semibold).monospacedDigit())
            }
            UsageBarPace(used: fill, marker: marker, tint: live != nil ? Color.usageTint(live!.usedPercent) : Color.teal,
                         showMarker: live != nil, title: "This session")
                .frame(width: UsageBarColumn.gauge(vertical), height: 6)
            Text(note).font(.caption2).foregroundStyle(.white.opacity(0.7)).fixedSize()
        }
        .frame(width: UsageBarColumn.gauge(vertical), alignment: .leading)
        .help(help)
    }

    private func sessionCountdown(_ s: LimitWindow?, estimate e: SessionEstimate?) -> some View {
        let live = s.flatMap { $0.hasReset ? nil : $0 }
        let end = live?.resetsAt ?? e?.end
        return VStack(alignment: .leading, spacing: 1) {
            Text("Session reset in").font(.caption).foregroundStyle(.white.opacity(0.75))
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                Text(end.map { (live == nil ? "≈" : "") + Fmt.hoursCountdown($0.timeIntervalSince(ctx.date)) } ?? "—")
                    .font(.system(size: 20, weight: .semibold).monospacedDigit())
            }
            Text(live != nil ? live!.resetsAt.formatted(.dateTime.weekday(.abbreviated).hour().minute())
                 : e.map { "estimated · ends \($0.end.formatted(date: .omitted, time: .shortened))" }
                 ?? "starts with your next message")
                .font(.caption2).foregroundStyle(.white.opacity(0.7))
        }
        .help(live != nil ? "When your 5-hour session limit resets."
              : "Your plan reports no 5-hour limit; this is when the current 5-hour window (from your activity) ends.")
    }

}

/// This week: gauge, countdown and the week's days.
private struct UsageBarWeek: View {
    let now: Date
    @Environment(AppModel.self) private var model
    @AppStorage("usageBarShowDays") private var showDays = true
    @Environment(\.usageBarVertical) private var vertical

    var body: some View {
        let plan = model.plan
        let _ = model.usage.version
        UsageBarStack(spacing: 16) {
            if let week = plan.week, !week.hasReset {
                weekGauge(week)
                countdown(week)
                if showDays, let f = plan.weekForecast(usage: model.usage, now: now) {
                    days(f, week: week)
                }
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text("This week").font(.caption).foregroundStyle(.white.opacity(0.75))
                    Text("—").font(.system(size: 15, weight: .semibold))
                    Text("shows after a Claude Code reply").font(.caption2).foregroundStyle(.white.opacity(0.7))
                }
            }
        }
        .help(plan.updatedAt.map { "Plan usage updated \(Fmt.since($0))" } ?? "")
    }

    private func weekGauge(_ w: LimitWindow) -> some View {
        let elapsed = w.elapsedFraction * 100
        let diff = w.usedPercent - elapsed
        let pace = abs(diff) < 5 ? "on pace" : diff > 0 ? "ahead of pace" : "under pace"
        return VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text("This week").font(.caption).foregroundStyle(.white.opacity(0.75))
                Spacer(minLength: 8)
                Text("\(Int(w.usedPercent.rounded()))%").font(.system(size: 15, weight: .semibold).monospacedDigit())
            }
            UsageBarPace(used: w.usedPercent / 100, marker: w.elapsedFraction, tint: .usageTint(w.usedPercent), title: "This week")
                .frame(width: UsageBarColumn.gauge(vertical), height: 6)
            Text("\(pace) · \(Int(elapsed))% of week gone").font(.caption2).foregroundStyle(.white.opacity(0.7))
        }
        .frame(width: UsageBarColumn.gauge(vertical))
        .help("Blue: \(Int(w.usedPercent))% of your weekly limit used. Tick: \(Int(elapsed))% of the 7-day window has passed. "
              + "Fill left of the tick = under pace (you'd finish the week below 100%); past it = ahead of pace.")
    }

    private func countdown(_ w: LimitWindow) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("Weekly reset in").font(.caption).foregroundStyle(.white.opacity(0.75))
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                Text(Fmt.hoursCountdown(w.resetsAt.timeIntervalSince(ctx.date)))
                    .font(.system(size: 20, weight: .semibold).monospacedDigit())
            }
            Text(w.resetsAt.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()))
                .font(.caption2).foregroundStyle(.white.opacity(0.7))
        }
    }

    /// Every day of the window, from the day it started to the day it resets (8 days, e.g. Fri … Fri);
    /// days still to come are empty, today is highlighted.
    private func days(_ f: WeekForecast, week: LimitWindow) -> some View {
        let cal = Calendar.current
        let known = Dictionary(f.days.map { (cal.startOfDay(for: $0.day), $0) }, uniquingKeysWith: { a, _ in a })
        var all: [Date] = []
        var day = cal.startOfDay(for: week.start)
        while day <= week.resetsAt { all.append(day); day = cal.date(byAdding: .day, value: 1, to: day)! }
        let maxP = max(5, f.days.compactMap(\.percent).max() ?? 0)
        let today = cal.startOfDay(for: Date())
        return HStack(alignment: .bottom, spacing: 3) {
            ForEach(all, id: \.self) { d in
                let share = known[d]
                let p = share?.percent ?? 0
                let isToday = d == today
                VStack(spacing: 1) {
                    Text(share?.percent == nil ? " " : "\(share!.estimated ? "≈" : "")\(Int(p.rounded()))%")
                        .font(.system(size: 9).monospacedDigit()).foregroundStyle(.white.opacity(0.75))
                        .fixedSize()
                    ZStack(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: 2).fill(.white.opacity(0.08)).frame(width: 24, height: 20)
                        if share != nil {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(isToday ? Color.accentColor : Color.accentColor.opacity(0.55))
                                .frame(width: 24, height: max(2, 20 * p / maxP))
                        }
                    }
                    .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(isToday ? Color.white.opacity(0.9) : .clear, lineWidth: 1))
                    Text(d.formatted(.dateTime.weekday(.abbreviated)).prefix(2))
                        .font(.system(size: 9, weight: isToday ? .bold : .regular))
                        .foregroundStyle(.white.opacity(isToday ? 1 : 0.65))
                        .fixedSize()
                }
                .frame(minWidth: 26)
                .help(share == nil ? d.formatted(.dateTime.weekday(.wide).day().month())
                      : "\(d.formatted(.dateTime.weekday(.wide))): \(share!.estimated ? "≈" : "")\(Int(p.rounded()))% of the week")
            }
        }
        .frame(height: 40, alignment: .bottom)
    }
}

// MARK: Account

private struct UsageBarAccount: View {
    let now: Date
    @Environment(AppModel.self) private var model
    @Environment(\.usageBarVertical) private var vertical

    /// Plan badge and name; list price and login expiry on a small line. Email and details in the tooltip.
    var body: some View {
        if let i = model.account.info { account(i) }
    }

    private func account(_ i: ClaudeAccount.Info) -> some View {
        let acc = model.account
        let expiresSoon = i.loginExpiresAt.map { $0.timeIntervalSince(now) < 3 * 86400 } ?? false
        var detail: [String] = []
        if i.loggedIn {
            if let p = acc.shortPrice { detail.append(p) }
            if let d = i.loginExpiresAt { detail.append("login → " + d.formatted(.dateTime.day().month(.abbreviated))) }
        } else {
            detail.append("right-click › Account")
        }
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                Text(i.loggedIn ? acc.planLabel.uppercased() : "SIGNED OUT")
                    .font(.system(size: 9, weight: .heavy))
                    .padding(.horizontal, 5).padding(.vertical, 1.5)
                    .background(Capsule().fill(i.loggedIn ? Color.purple : Color.orange))
                if i.loggedIn {
                    Text(i.name.isEmpty ? i.email : i.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                }
            }
            Text(detail.joined(separator: " · ")).font(.caption2)
                .foregroundStyle(expiresSoon ? Color.orange : Color.white.opacity(0.7))
        }
        .fixedSize(horizontal: !vertical, vertical: true)
        .help(accountHelp(i))
    }

    private func accountHelp(_ i: ClaudeAccount.Info) -> String {
        guard i.loggedIn else { return "Claude Code is signed out on this Mac. Right-click › Account to sign in from Settings." }
        var lines = ["The Claude account Claude Code uses on this Mac: \(model.account.planLabel)"
                     + (i.planTier.isEmpty ? "" : " (\(i.planTier))") + ", \(i.email)."]
        if let p = model.account.listPrice { lines.append("List price: \(p) (claude.com/pricing, not your bill).") }
        if !i.organization.isEmpty { lines.append("Organization: \(i.organization)" + (i.role.isEmpty ? "" : ", \(i.role)") + ".") }
        if let d = i.loginExpiresAt {
            lines.append("Login valid until \(d.formatted(date: .long, time: .shortened)); after that Claude Code asks you to sign in again.")
        }
        lines.append("Right-click › Account for billing, usage limits, sign out and switching account.")
        return lines.joined(separator: "\n")
    }
}

// MARK: Claude worked / waited, CPU, RAM and disk

private struct UsageBarActivity: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let _ = model.usage.version
        let st = model.usage.stats(project: nil)
        HStack(alignment: .center, spacing: 14) {
            UsageBarMetric(title: "Claude worked", value: Fmt.duration(st.workedToday), detail: "today, all sessions")
            UsageBarMetric(title: "Waited for you", value: Fmt.duration(st.waitedToday), detail: "between turns")
        }
        .help("From every Claude Code session's transcript today: time spent on turns, and time between a reply and your next prompt in the same session.")
    }
}

/// Which computers the figures cover. Plan % comes from your account (every computer, claude.ai too);
/// everything else comes from the Claude Code transcripts on this Mac.
private struct UsageBarComputers: View {
    private static let computerName = DashboardExport.computerName

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("Computers").font(.caption).foregroundStyle(.white.opacity(0.75))
            Label { Text(Self.computerName).font(.system(size: 13, weight: .semibold)) } icon: {
                Image(systemName: "desktopcomputer").foregroundStyle(.green)
            }
            Text("tokens: this Mac · plan %: all").font(.caption2).foregroundStyle(.white.opacity(0.7))
        }
        .help("Tokens, sessions, projects and worked / waited come from the Claude Code transcripts on \(Self.computerName) only. "
              + "Plan usage (%) comes from your Claude account, so it includes every computer and claude.ai.")
    }
}

/// CPU, RAM and the startup disk as three small rings (% inside), with the cores, memory and disk size under them.
/// The only section that reads `model.system`, which changes every 3 s.
private struct UsageBarSystem: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let sys = model.system
        HStack(spacing: 8) {
            UsageBarRing(fraction: sys.cpuFraction, label: "CPU · \(sys.cores) cores")
                .help(String(format: "CPU: %.0f%% busy, load %.1f on %d cores.", sys.cpuFraction * 100, sys.load1, sys.cores))
            UsageBarRing(fraction: sys.memoryFraction, label: "RAM · \(Fmt.bytes(sys.physicalMemory))")
                .help("RAM: \(Fmt.bytes(sys.usedMemory)) used of \(Fmt.bytes(sys.physicalMemory)), "
                      + "\(Fmt.bytes(sys.physicalMemory - min(sys.usedMemory, sys.physicalMemory))) free.")
            if sys.diskTotal > 0 {
                UsageBarRing(fraction: sys.diskFraction, label: "Disk · \(Fmt.diskBytes(sys.diskTotal))")
                    .help("Startup disk: \(Fmt.diskBytes(sys.diskTotal - min(sys.diskFree, sys.diskTotal))) used of "
                          + "\(Fmt.diskBytes(sys.diskTotal)), \(Fmt.diskBytes(sys.diskFree)) available (purgeable space counts as available, as in Finder).")
            }
        }
    }
}

// MARK: Tokens

private struct UsageBarTokens: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let _ = model.usage.version
        let st = model.usage.stats(project: nil)
        let active = st.sessions.filter { $0.last > Date().addingTimeInterval(-86400) }.count
        UsageBarMetricGrid {
            UsageBarMetric(title: "Today", value: Fmt.tokens(st.today.tokens), detail: "\(st.today.messages) calls")
            UsageBarMetric(title: "5 h", value: Fmt.tokens(st.last5h.tokens), detail: "\(st.last5h.messages) calls")
            UsageBarMetric(title: "7 days", value: Fmt.tokens(st.last7d.tokens), detail: "\(st.last7d.messages) calls")
            UsageBarMetric(title: "30 days", value: Fmt.tokens(st.last30d.tokens), detail: "\(st.last30d.messages) calls")
            UsageBarMetric(title: "Output today", value: Fmt.tokens(st.today.output), detail: "cache \(Fmt.percent(st.today.cacheHitRate))")
            UsageBarMetric(title: "Sessions", value: "\(st.sessions.count)", detail: "\(active) active 24h")
            UsageBarMetric(title: "Compactions", value: "\(st.compactions7d)", detail: "7 days")
            UsageBarMetric(title: "API errors", value: "\(st.errors7d)", detail: "\(st.errorsToday.count) today",
                           alert: st.errors7d > 0)
        }
    }
}

// MARK: Top models and projects

/// The top model and project of the last 7 days (a rolling window, not the plan's week), with their share of
/// those tokens, and the next two on a small line.
private struct UsageBarTop: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let _ = model.usage.version
        let shares = model.usage.topShares(since: Date().addingTimeInterval(-7 * 86400))
        UsageBarStack(alignment: .top, spacing: 12) {
            UsageBarShareList(title: "Model, last 7 days", items: shares.models, total: shares.total)
            UsageBarShareList(title: "Project, last 7 days", items: shares.projects, total: shares.total)
        }
        .help(Self.help(shares))
    }

    /// Built in steps: one long `+` chain took the type checker too long on slower machines (CI).
    private static func help(_ shares: TopShares) -> String {
        func list(_ items: [NamedValue]) -> String {
            items.prefix(3).map { "\($0.name) \(Fmt.tokens(Int($0.value)))" }.joined(separator: ", ")
        }
        let total = Fmt.tokens(shares.total)
        return "Share of the tokens used in the last 7 days on this Mac: \(total) in all. "
            + "\(list(shares.models)); \(list(shares.projects))."
    }
}
