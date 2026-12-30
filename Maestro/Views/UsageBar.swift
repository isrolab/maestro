import SwiftUI
import AppKit

/// The usage bar floating above every app, on every Space and over full-screen apps, while no Maestro window is visible
/// (horizontal, or vertical: UsageBarSlim.swift). Maestro's windows have it in a row under the toolbar (UsageBarCompact.swift):
/// plan usage (5-hour session and week, pace, live reset countdowns, share per day), Claude worked / waited,
/// token totals, the top models and projects of the last 7 days, CPU / RAM / disk, and which computers the figures cover; one or two rows.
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
    /// The floating bar as a narrow column (Settings › General).
    @AppStorage("usageBarVertical") private var vertical = false
    @AppStorage("usageBarTwoColumns") private var twoColumns = false

    /// The whole bar in a popover of the window's compact one, instead of floating.
    var expanded = false

    var body: some View {
        // Totals refresh every 30 s (and whenever new transcript lines are read);
        // the countdowns tick every second on their own.
        TimelineView(.periodic(from: .now, by: 30)) { ctx in
            if expanded { rows(two: true, now: ctx.date) }
            else if vertical { columns(two: twoColumns, now: ctx.date) }
            else { rows(two: twoRows, now: ctx.date) }
        }
        .modifier(UsageBarFrame(expanded: expanded, opacity: opacity))
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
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

    /// The same sections in their slim form (UsageBarSlim.swift), in one column or two.
    private func columns(two: Bool, now: Date) -> some View {
        // The computer's name has no room here.
        let first = row1, second = row2.filter { $0 != .computers }
        return HStack(alignment: .top, spacing: 10) {
            if first.isEmpty && second.isEmpty {
                Text("Right-click to choose what to show").font(.caption).multilineTextAlignment(.center)
                    .frame(width: UsageBarSlim.width)
            } else if two && !first.isEmpty && !second.isEmpty {
                column(first, now: now)
                Rectangle().fill(.white.opacity(0.18)).frame(width: 1)
                column(second, now: now)
            } else {
                column(first + second, now: now)
            }
        }
        .padding(10)
        .fixedSize()
    }

    private func column(_ list: [UsageBarSection], now: Date) -> some View {
        VStack(spacing: 8) {
            ForEach(Array(list.enumerated()), id: \.element) { i, section in
                if i > 0 { Rectangle().fill(.white.opacity(0.18)).frame(height: 1) }
                UsageBarSlim(section: section, now: now)
            }
        }
        .frame(width: UsageBarSlim.width)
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

/// Floating: a half-transparent rounded strip the size of its content. In the popover: the popover's own shape.
private struct UsageBarFrame: ViewModifier {
    let expanded: Bool
    let opacity: Double

    func body(content: Content) -> some View {
        if expanded {
            content.fixedSize().background(Color(white: 0.09))
        } else {
            content
                .fixedSize()
                .shadow(color: .black.opacity(0.6), radius: 1, y: 0.5)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.black.opacity(opacity)))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.12)))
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

extension Color {
    static func usageTint(_ percent: Double) -> Color { UsageLevel(percent: percent).color }
}

extension EnvironmentValues {
    /// The full sections with less room around and inside them (a narrower window).
    @Entry var usageBarDense = false
    /// How much bigger than the floating bar the full sections are drawn (the row in Maestro's windows).
    @Entry var usageBarScale: CGFloat = 1
    /// A hidden copy, there only for its size (UsageBarCompact): nothing in it follows the clock or the CPU.
    @Entry var usageBarMeasuring = false
}

// The sections use `.foreground`: white in the floating bar, the window's text colour in its row.

// MARK: Claude stopped / works again

private struct UsageBarOutage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let o = model.outage {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: "exclamationmark.octagon.fill").barFont(20).foregroundStyle(.red)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Claude stopped").barFont(10).foregroundStyle(.foreground.opacity(0.75))
                    Text(o.headline).barFont(15, .semibold)
                    Text("since \(o.since.formatted(date: .omitted, time: .shortened)) · " + Fmt.since(o.lastFailure))
                        .modifier(UsageBarDetailFont()).foregroundStyle(.foreground.opacity(0.7))
                }
                .fixedSize()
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

    var body: some View {
        if let r = model.outageRecovered {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: "checkmark.circle.fill").barFont(20).foregroundStyle(.green)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Claude works again").barFont(15, .semibold)
                    Text("stopped \(Fmt.duration(r.at.timeIntervalSince(r.since))): \(r.headline.lowercased())")
                        .modifier(UsageBarDetailFont()).foregroundStyle(.foreground.opacity(0.7))
                }
                .fixedSize()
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
    @Environment(\.usageBarDense) private var dense
    @Environment(\.usageBarScale) private var scale
    @Environment(AppModel.self) private var model

    var body: some View {
        let plan = model.plan
        let _ = model.usage.version
        let est = SessionEstimate(model.usage, now: now)
        HStack(alignment: .center, spacing: dense ? 8 : 16 * scale) {
            sessionGauge(plan.session, estimate: est)
            sessionCountdown(plan.session, estimate: est)
        }
        .help(plan.updatedAt.map { "Plan usage updated \(Fmt.since($0))" } ?? "")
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
            let elapsed = live.elapsedFraction * 100
            value = "\(Int(live.usedPercent.rounded()))%"
            fill = live.usedPercent / 100; marker = live.elapsedFraction
            note = "\(live.pace) · \(Int(elapsed))% of 5 h gone"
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
        return VStack(alignment: .leading, spacing: scale > 1 ? 5 : 3) {
            HStack(alignment: .firstTextBaseline) {
                Text("This session").barFont(10).foregroundStyle(.foreground.opacity(0.75))
                Spacer(minLength: 8)
                Text(value).barFont(15, .semibold, mono: true)
            }
            UsageBarPace(used: fill, marker: marker, tint: live != nil ? Color.usageTint(live!.usedPercent) : Color.teal,
                         showMarker: live != nil, title: "This session")
                .frame(height: 6 * scale)
            Text(note).modifier(UsageBarDetailFont()).foregroundStyle(.foreground.opacity(0.7)).fixedSize()
        }
        .frame(width: UsageBarPace.gaugeWidth(note, dense: dense, scale: scale), alignment: .leading)
        .help(help)
    }

    private func sessionCountdown(_ s: LimitWindow?, estimate e: SessionEstimate?) -> some View {
        let live = s.flatMap { $0.hasReset ? nil : $0 }
        let end = live?.resetsAt ?? e?.end
        return VStack(alignment: .leading, spacing: 1) {
            Text("Session reset in").barFont(10).foregroundStyle(.foreground.opacity(0.75))
            UsageBarClock { now in
                Text(end.map { (live == nil ? "≈" : "") + Fmt.hoursCountdown($0.timeIntervalSince(now)) } ?? "—")
                    .barFont(dense ? 17 : 20, .semibold, mono: true)
            }
            Text(live != nil ? live!.resetsAt.formatted(.dateTime.weekday(.abbreviated).hour().minute())
                 : e.map { "estimated · ends \($0.end.formatted(date: .omitted, time: .shortened))" }
                 ?? "starts with your next message")
                .modifier(UsageBarDetailFont()).foregroundStyle(.foreground.opacity(0.7))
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
    @Environment(\.usageBarDense) private var dense
    @Environment(\.usageBarScale) private var scale

    var body: some View {
        let plan = model.plan
        let _ = model.usage.version
        HStack(alignment: .center, spacing: dense ? 8 : 16 * scale) {
            if let week = plan.week, !week.hasReset {
                weekGauge(week)
                countdown(week)
                if showDays, let f = plan.weekForecast(usage: model.usage, now: now) {
                    days(f, week: week)
                }
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text("This week").barFont(10).foregroundStyle(.foreground.opacity(0.75))
                    Text("—").barFont(15, .semibold)
                    Text("shows after a Claude Code reply").modifier(UsageBarDetailFont()).foregroundStyle(.foreground.opacity(0.7))
                }
            }
        }
        .help(plan.updatedAt.map { "Plan usage updated \(Fmt.since($0))" } ?? "")
    }

    private func weekGauge(_ w: LimitWindow) -> some View {
        let elapsed = w.elapsedFraction * 100
        let note = "\(w.pace) · \(Int(elapsed))% of week gone"
        return VStack(alignment: .leading, spacing: scale > 1 ? 5 : 3) {
            HStack(alignment: .firstTextBaseline) {
                Text("This week").barFont(10).foregroundStyle(.foreground.opacity(0.75))
                Spacer(minLength: 8)
                Text("\(Int(w.usedPercent.rounded()))%").barFont(15, .semibold, mono: true)
            }
            UsageBarPace(used: w.usedPercent / 100, marker: w.elapsedFraction, tint: .usageTint(w.usedPercent), title: "This week")
                .frame(height: 6 * scale)
            Text(note).modifier(UsageBarDetailFont()).foregroundStyle(.foreground.opacity(0.7)).fixedSize()
        }
        .frame(width: UsageBarPace.gaugeWidth(note, dense: dense, scale: scale), alignment: .leading)
        .help("Blue: \(Int(w.usedPercent))% of your weekly limit used. Tick: \(Int(elapsed))% of the 7-day window has passed. "
              + "Fill left of the tick = under pace (you'd finish the week below 100%); past it = ahead of pace.")
    }

    private func countdown(_ w: LimitWindow) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("Weekly reset in").barFont(10).foregroundStyle(.foreground.opacity(0.75))
            UsageBarClock { now in
                Text(Fmt.hoursCountdown(w.resetsAt.timeIntervalSince(now)))
                    .barFont(dense ? 17 : 20, .semibold, mono: true)
            }
            Text(w.resetsAt.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()))
                .modifier(UsageBarDetailFont()).foregroundStyle(.foreground.opacity(0.7))
        }
    }

    /// Every day of the window, from the day it started to the day it resets (8 days, e.g. Fri … Fri);
    /// days still to come are empty, today is highlighted.
    private func days(_ f: WeekForecast, week: LimitWindow) -> some View {
        let cal = Calendar.current
        let known = Dictionary(f.days.map { (cal.startOfDay(for: $0.day), $0) }, uniquingKeysWith: { a, _ in a })
        let all = week.calendarDays
        let maxP = max(5, f.days.compactMap(\.percent).max() ?? 0)
        let today = cal.startOfDay(for: Date())
        return HStack(alignment: .bottom, spacing: dense ? 1 : 3 * scale) {
            ForEach(all, id: \.self) { d in
                let share = known[d]
                let p = share?.percent ?? 0
                let isToday = d == today
                VStack(spacing: 1) {
                    Text(share?.percent == nil ? " " : "\(share!.estimated ? "≈" : "")\(Int(p.rounded()))%")
                        .barFont(9, mono: true).foregroundStyle(.foreground.opacity(0.75))
                        .fixedSize()
                    ZStack(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: 2).fill(.foreground.opacity(0.08)).frame(width: dense ? 20 : 24 * scale, height: 20 * scale)
                        if share != nil {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(isToday ? Color.accentColor : Color.accentColor.opacity(0.55))
                                .frame(width: dense ? 20 : 24 * scale, height: max(2, 20 * scale * p / maxP))
                        }
                    }
                    .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(isToday ? Color.primary.opacity(0.9) : .clear, lineWidth: 1))
                    Text(d.formatted(.dateTime.weekday(.abbreviated)).prefix(2))
                        .barFont(9, isToday ? .bold : .regular)
                        .foregroundStyle(.foreground.opacity(isToday ? 1 : 0.65))
                        .fixedSize()
                }
                .frame(minWidth: dense ? 21 : 26 * scale)
                .help(share == nil ? d.formatted(.dateTime.weekday(.wide).day().month())
                      : "\(d.formatted(.dateTime.weekday(.wide))): \(share!.estimated ? "≈" : "")\(Int(p.rounded()))% of the week")
            }
        }
        .frame(height: 40 * scale, alignment: .bottom)
    }
}

// MARK: Account

struct UsageBarAccount: View {
    let now: Date
    @Environment(AppModel.self) private var model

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
                    .barFont(9, .heavy).foregroundStyle(.white)
                    .padding(.horizontal, 5).padding(.vertical, 1.5)
                    .background(Capsule().fill(i.loggedIn ? Color.purple : Color.orange))
                if i.loggedIn {
                    Text(i.name.isEmpty ? i.email : i.name).barFont(13, .semibold).lineLimit(1)
                }
            }
            Text(detail.joined(separator: " · ")).modifier(UsageBarDetailFont())
                .foregroundStyle(expiresSoon ? AnyShapeStyle(.orange) : AnyShapeStyle(.foreground.opacity(0.7)))
        }
        .fixedSize()
        .help(Self.help(i, account: model.account))
    }

    static func help(_ i: ClaudeAccount.Info, account: ClaudeAccount) -> String {
        guard i.loggedIn else { return "Claude Code is signed out on this Mac. Right-click › Account to sign in from Settings." }
        var lines = ["The Claude account Claude Code uses on this Mac: \(account.planLabel)"
                     + (i.planTier.isEmpty ? "" : " (\(i.planTier))") + ", \(i.email)."]
        if let p = account.listPrice { lines.append("List price: \(p) (claude.com/pricing, not your bill).") }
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
            Text("Computers").barFont(10).foregroundStyle(.foreground.opacity(0.75))
            HStack(spacing: 5) {
                Image(systemName: "desktopcomputer").foregroundStyle(.green)
                Text(Self.computerName).barFont(13, .semibold).lineLimit(1)
            }
            Text("tokens: this Mac · plan %: all").modifier(UsageBarDetailFont()).foregroundStyle(.foreground.opacity(0.7))
        }
        .help("Tokens, sessions, projects and worked / waited come from the Claude Code transcripts on \(Self.computerName) only. "
              + "Plan usage (%) comes from your Claude account, so it includes every computer and claude.ai.")
    }
}

/// CPU, RAM and the startup disk as three small rings (% inside), with the cores, memory and disk size under them.
/// The only section that reads `model.system`, which changes every 3 s.
private struct UsageBarSystem: View {
    @Environment(AppModel.self) private var model
    @Environment(\.usageBarDense) private var dense
    @Environment(\.usageBarScale) private var scale
    @Environment(\.usageBarMeasuring) private var measuring

    var body: some View {
        let sys = model.system
        HStack(spacing: dense ? 6 : 8 * scale) {
            if measuring { still(sys) } else { live(sys) }
        }
    }

    /// Only what gives the section its width: the labels, whatever the figures.
    @ViewBuilder private func still(_ sys: SystemMonitor) -> some View {
        UsageBarRing(fraction: 0, label: cpuLabel(sys))
        UsageBarRing(fraction: 0, label: ramLabel(sys))
        if sys.hasDisk { UsageBarRing(fraction: 0, label: diskLabel(sys)) }
    }

    private func cpuLabel(_ sys: SystemMonitor) -> String { "CPU · \(sys.cores) cores" }
    private func ramLabel(_ sys: SystemMonitor) -> String { "RAM · \(Fmt.bytes(sys.physicalMemory))" }
    private func diskLabel(_ sys: SystemMonitor) -> String { "Disk · \(Fmt.diskBytes(sys.diskTotal, whole: dense))" }

    @ViewBuilder private func live(_ sys: SystemMonitor) -> some View {
        UsageBarRing(fraction: sys.cpuFraction, label: cpuLabel(sys))
            .help(String(format: "CPU: %.0f%% busy, load %.1f on %d cores.", sys.cpuFraction * 100, sys.load1, sys.cores))
        UsageBarRing(fraction: sys.memoryFraction, label: ramLabel(sys))
            .help("RAM: \(Fmt.bytes(sys.usedMemory)) used of \(Fmt.bytes(sys.physicalMemory)), "
                  + "\(Fmt.bytes(sys.physicalMemory - min(sys.usedMemory, sys.physicalMemory))) free.")
        if sys.hasDisk {
            UsageBarRing(fraction: sys.diskFraction, label: diskLabel(sys))
                .help("Startup disk: \(Fmt.diskBytes(sys.diskTotal - min(sys.diskFree, sys.diskTotal))) used of "
                      + "\(Fmt.diskBytes(sys.diskTotal)), \(Fmt.diskBytes(sys.diskFree)) available (purgeable space counts as available, as in Finder).")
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
        HStack(alignment: .center, spacing: 14) {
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
struct UsageBarTop: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let _ = model.usage.version
        let shares = model.usage.topShares(since: Date().addingTimeInterval(-7 * 86400))
        HStack(alignment: .top, spacing: 12) {
            UsageBarShareList(title: "Model, last 7 days", items: shares.models, total: shares.total)
            UsageBarShareList(title: "Project, last 7 days", items: shares.projects, total: shares.total)
        }
        .help(Self.help(shares))
    }

    /// Built in steps: one long `+` chain took the type checker too long on slower machines (CI).
    static func help(_ shares: TopShares) -> String {
        func list(_ items: [NamedValue]) -> String {
            items.prefix(3).map { "\($0.name) \(Fmt.tokens(Int($0.value)))" }.joined(separator: ", ")
        }
        let total = Fmt.tokens(shares.total)
        return "Share of the tokens used in the last 7 days on this Mac: \(total) in all. "
            + "\(list(shares.models)); \(list(shares.projects))."
    }
}
