import SwiftUI

/// The usage bar in Maestro's windows: a row of its own under the toolbar, across the whole window. The toolbar can't be
/// taller than 52 pt, and these are the window's most important figures: they get bigger text and room around it.
struct UsageBarStrip: View {
    static let height: CGFloat = 78

    var body: some View {
        VStack(spacing: 0) {
            // In an overlay, the figures can't change the row's size: SwiftUI doesn't lay out the window again each second.
            Color.clear
                .frame(maxWidth: .infinity)
                .frame(height: Self.height - 1)
                .overlay { UsageBarCompact().padding(.horizontal, 24) }
                .background(UsageBarMouse())
                .background(Color(nsColor: .windowBackgroundColor))
            Divider()
        }
    }
}

/// What the row shows, by room: the floating bar's own sections, with everything they say, as big as fits (`scales`), then
/// a little tighter (`usageBarDense`). A narrower window gets two short lines per section, details in the tooltips: first
/// the `roomy` form (each day's %, the pace, the next models and projects), then the compact one. Sections that still
/// don't fit go behind a "+2" button, which shows the whole bar.
///
/// `ViewThatFits` updates every form it tries, so it only tries still copies (`usageBarMeasuring`: no countdown, no CPU
/// figures), hidden. The form it picks is drawn over them, the only one that follows the clock.
struct UsageBarCompact: View {
    @Environment(AppModel.self) private var model
    @AppStorage("usageBarShowAccount") private var showAccount = true
    @AppStorage("usageBarShowSession") private var showSession = true
    @AppStorage("usageBarShowWeek") private var showWeek = true
    @AppStorage("usageBarShowTokens") private var showTokens = true
    @AppStorage("usageBarShowTop") private var showTop = true
    @AppStorage("usageBarShowActivity") private var showActivity = true
    @AppStorage("usageBarShowSystem") private var showSystem = true
    @AppStorage("usageBarShowComputers") private var showComputers = true

    var body: some View {
        let all = sections
        TimelineView(.periodic(from: .now, by: 30)) { ctx in
            ViewThatFits(in: .horizontal) {
                ForEach(Self.forms(sections: all.count), id: \.self) { form in
                    view(form, of: all, now: ctx.date)
                        .hidden()
                        .preference(key: PickedForm.self, value: form)
                }
            }
            .environment(\.usageBarMeasuring, true)
            .overlayPreferenceValue(PickedForm.self) { form in
                if let form { view(form, of: all, now: ctx.date) }
            }
        }
    }

    /// One way to show the bar.
    enum Form: Hashable {
        /// The floating bar's sections, whole.
        case full(scale: CGFloat, dense: Bool)
        /// Two short lines per section, for the `count` that matter most.
        case short(count: Int, roomy: Bool, days: Bool)
    }

    /// What `ViewThatFits` tries, in order; the last one when none fits.
    nonisolated static func forms(sections n: Int) -> [Form] {
        var all: [Form] = []
        if n > 0 { all = scales.map { .full(scale: $0, dense: false) } + [.full(scale: 1, dense: true)] }
        all.append(.short(count: n, roomy: true, days: true))
        all += stride(from: n, through: 1, by: -1).map { .short(count: $0, roomy: false, days: true) }
        if n > 0 { all.append(.short(count: 1, roomy: false, days: false)) }
        all.append(.short(count: 0, roomy: false, days: true))
        return all
    }

    /// The form `ViewThatFits` picked: it passes on the preferences of that one only.
    private struct PickedForm: PreferenceKey {
        static var defaultValue: Form? { nil }
        static func reduce(value: inout Form?, nextValue: () -> Form?) { value = value ?? nextValue() }
    }

    @ViewBuilder private func view(_ form: Form, of all: [UsageBarSection], now: Date) -> some View {
        switch form {
        case .full(let scale, let dense): full(all, scale: scale, dense: dense, now: now)
        case .short(let n, let roomy, let days):
            row(Self.keep(n, of: all), hidden: all.count - n, now: now, roomy: roomy, days: days)
        }
    }

    /// Biggest first.
    nonisolated static let scales: [CGFloat] = [1.125, 1.1, 1.05, 1]

    /// The floating bar's sections, whole.
    private func full(_ shown: [UsageBarSection], scale: CGFloat, dense: Bool, now: Date) -> some View {
        HStack(spacing: dense ? 8 : 16 * scale) {
            ForEach(Array(shown.enumerated()), id: \.element) { i, section in
                if i > 0 { Rectangle().fill(.primary.opacity(0.15)).frame(width: 1, height: 36 * scale) }
                section.view(now: now)
            }
        }
        .environment(\.usageBarDense, dense)
        .environment(\.usageBarScale, scale)
        .foregroundStyle(.primary)
        .modifier(UsageBarMouseOverlay())
        .fixedSize()
    }

    private func row(_ shown: [UsageBarSection], hidden: Int, now: Date, roomy: Bool, days: Bool) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: roomy ? 14 : 10) {
                ForEach(Array(shown.enumerated()), id: \.element) { i, section in
                    if i > 0 { Rectangle().fill(.primary.opacity(0.15)).frame(width: 1, height: 28) }
                    UsageBarCompactSection(section: section, now: now, roomy: roomy, roomForDays: days)
                }
                if shown.isEmpty && hidden == 0 { Text("Right-click to choose what to show").font(.caption).foregroundStyle(.secondary) }
            }
            .modifier(UsageBarMouseOverlay())
            if hidden > 0 { UsageBarMore(count: hidden) }
        }
        .fixedSize()
    }

    private var sections: [UsageBarSection] {
        var v: [UsageBarSection] = []
        if model.outage != nil { v.append(.outage) }
        else if model.outageRecovered != nil { v.append(.recovered) }
        if showAccount, model.account.info != nil { v.append(.account) }
        if showSession { v.append(.session) }
        if showWeek { v.append(.week) }
        if showActivity { v.append(.activity) }
        if showTokens { v.append(.tokens) }
        if showTop { v.append(.top) }
        if showSystem { v.append(.system) }
        if showComputers { v.append(.computers) }
        return v
    }

    /// The first to go when the window is narrow come first.
    nonisolated static let leastImportantFirst: [UsageBarSection] =
        [.computers, .activity, .tokens, .top, .account, .system, .session, .week, .recovered, .outage]

    /// The `n` sections that matter most, in the bar's order.
    nonisolated static func keep(_ n: Int, of all: [UsageBarSection]) -> [UsageBarSection] {
        let dropped = Set(leastImportantFirst.filter(all.contains).prefix(max(0, all.count - n)))
        return all.filter { !dropped.contains($0) }
    }
}

/// The copies that are only measured need no mouse.
private struct UsageBarMouseOverlay: ViewModifier {
    @Environment(\.usageBarMeasuring) private var measuring
    func body(content: Content) -> some View { content.overlay { if !measuring { UsageBarMouse() } } }
}

/// "+2": the sections the window has no room for.
private struct UsageBarMore: View {
    let count: Int
    @Environment(AppModel.self) private var model
    @State private var open = false

    var body: some View {
        Button { open.toggle() } label: {
            Text("+\(count)").font(.system(size: 11, weight: .semibold))
                .padding(.horizontal, 6).padding(.vertical, 3)
                .background(.primary.opacity(0.1), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("\(count) more section\(count == 1 ? "" : "s"): no room in this window. Click to see the whole bar")
        .accessibilityLabel("Show the whole usage bar")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            UsageBarView(expanded: true).environment(model)
        }
    }
}

private struct UsageBarCompactSection: View {
    let section: UsageBarSection
    let now: Date
    let roomy: Bool
    let roomForDays: Bool
    @Environment(AppModel.self) private var model
    @AppStorage("usageBarShowDays") private var showDays = true

    var body: some View {
        let _ = model.usage.version
        switch section {
        case .outage:
            if let o = model.outage {
                state("exclamationmark.octagon.fill", .red, "Claude stopped", o.headline)
                    .help((o.message.isEmpty ? o.headline : o.message)
                          + "\nSince \(o.since.formatted(date: .omitted, time: .shortened)). Goes away at the next reply that works.")
            }
        case .recovered:
            if let r = model.outageRecovered {
                state("checkmark.circle.fill", .green, "Claude works again", "stopped \(Fmt.duration(r.at.timeIntervalSince(r.since)))")
            }
        case .account: if let i = model.account.info { account(i) }
        case .session: session
        case .week: week
        case .activity: activity
        case .tokens: tokens
        case .top: top
        case .system: UsageBarCompactSystem()
        case .computers: computers
        }
    }

    // MARK: Pieces

    private func small(_ s: String) -> some View {
        Text(s).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
    }

    private func figure(_ s: String) -> some View {
        Text(s).font(.system(size: 13, weight: .semibold).monospacedDigit()).lineLimit(1)
    }

    private func pair(_ name: String, _ value: String, alert: Bool = false) -> some View {
        GridRow {
            Text(name).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).gridColumnAlignment(.leading)
            Text(value).font(.system(size: 11, weight: .semibold).monospacedDigit())
                .foregroundStyle(alert ? Color.red : Color.primary).lineLimit(1).gridColumnAlignment(.trailing)
        }
    }

    private func pairs(@ViewBuilder _ rows: () -> some View) -> some View {
        Grid(horizontalSpacing: 6, verticalSpacing: 2, content: rows)
    }

    private func state(_ icon: String, _ tint: Color, _ title: String, _ detail: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 17)).foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 1) { Text(title).font(.system(size: 12, weight: .semibold)); small(detail) }
        }
        .padding(.horizontal, 7).padding(.vertical, 3)
        .background(tint.opacity(0.25), in: RoundedRectangle(cornerRadius: 7))
    }

    // MARK: Plan

    private func account(_ i: ClaudeAccount.Info) -> some View {
        let expires = i.loginExpiresAt.flatMap { $0.timeIntervalSince(now) < 3 * 86400 ? $0 : nil }
        return VStack(alignment: .leading, spacing: 2) {
            Text(i.loggedIn ? model.account.planLabel.uppercased() : "SIGNED OUT")
                .font(.system(size: 9, weight: .heavy)).foregroundStyle(.white)
                .padding(.horizontal, 5).padding(.vertical, 1.5)
                .background(Capsule().fill(i.loggedIn ? Color.purple : Color.orange))
            if i.loggedIn, let expires {
                Text("login → " + expires.formatted(.dateTime.day().month(.abbreviated))).font(.system(size: 10)).foregroundStyle(.orange)
            } else if i.loggedIn {
                Text(i.name.isEmpty ? i.email : i.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
            }
        }
        .help(UsageBarAccount.help(i, account: model.account))
    }

    /// "This week 9%" over its bar, and the countdown over the reset time.
    private func limit(_ title: String, value: String, used: Double, marker: Double, tint: Color, showMarker: Bool, note: String,
                       end: Date, estimated: Bool) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    small(title)
                    if roomy { small("· " + note) }
                    Spacer(minLength: 0)
                    figure(value)
                }
                UsageBarPace(used: used, marker: marker, tint: tint, showMarker: showMarker, title: title).frame(height: 5)
            }
            .frame(width: roomy ? 160 : 104)
            VStack(alignment: .leading, spacing: 1) {
                UsageBarClock { figure((estimated ? "≈" : "") + Fmt.hoursCountdown(end.timeIntervalSince($0))) }
                small((estimated ? "ends " : "resets ") + end.formatted(estimated ? .dateTime.hour().minute()
                                                                       : .dateTime.weekday(.abbreviated).hour().minute()))
            }
        }
    }

    @ViewBuilder private var session: some View {
        if let s = model.plan.session, !s.hasReset {
            limit("Session", value: "\(Int(s.usedPercent.rounded()))%", used: s.usedPercent / 100, marker: s.elapsedFraction,
                  tint: .usageTint(s.usedPercent), showMarker: true, note: s.pace, end: s.resetsAt, estimated: false)
                .help("5-hour session: \(Int(s.usedPercent.rounded()))% used, \(s.pace), \(Int(s.elapsedFraction * 100))% of the 5 hours gone (tick).")
        } else if let e = SessionEstimate(model.usage, now: now) {
            let gone = min(1, max(0, now.timeIntervalSince(e.start) / (5 * 3600)))
            limit("Session", value: Fmt.tokens(e.tokens), used: gone, marker: gone, tint: .teal, showMarker: false, note: "\(Int(gone * 100))% gone", end: e.end, estimated: true)
                .help("Your plan reports no 5-hour limit: this is the current 5-hour window, estimated from your activity. "
                      + "Value: tokens used in it (\(e.calls) calls). Bar: time gone.")
        } else {
            VStack(alignment: .leading, spacing: 1) { small("Session"); figure("—") }
                .help("No Claude Code activity in the last 5 hours: a new session starts with your next message.")
        }
    }

    @ViewBuilder private var week: some View {
        if let w = model.plan.week, !w.hasReset {
            HStack(spacing: 10) {
                limit("Week", value: "\(Int(w.usedPercent.rounded()))%", used: w.usedPercent / 100, marker: w.elapsedFraction,
                      tint: .usageTint(w.usedPercent), showMarker: true, note: w.pace, end: w.resetsAt, estimated: false)
                    .help("\(Int(w.usedPercent.rounded()))% of your weekly limit used, \(w.pace): \(Int(w.elapsedFraction * 100))% of the week gone (tick). "
                          + "Resets \(w.resetsAt.formatted(date: .complete, time: .shortened)).")
                if showDays && roomForDays, let f = model.plan.weekForecast(usage: model.usage, now: now) { days(f, week: w) }
            }
        } else {
            VStack(alignment: .leading, spacing: 1) { small("Week"); figure("—") }.help("Shows after a Claude Code reply")
        }
    }

    private func days(_ f: WeekForecast, week: LimitWindow) -> some View {
        let cal = Calendar.current
        let known = Dictionary(f.days.map { (cal.startOfDay(for: $0.day), $0) }, uniquingKeysWith: { a, _ in a })
        let maxP = max(5, f.days.compactMap(\.percent).max() ?? 0)
        let today = cal.startOfDay(for: now)
        let width: CGFloat = roomy ? 24 : 13, height: CGFloat = roomy ? 15 : 21
        return HStack(alignment: .bottom, spacing: roomy ? 3 : 2) {
            ForEach(week.calendarDays, id: \.self) { d in
                let share = known[d], p = share?.percent ?? 0, isToday = d == today
                VStack(spacing: 1) {
                    if roomy {
                        Text(share?.percent == nil ? " " : "\(share!.estimated ? "≈" : "")\(Int(p.rounded()))%")
                            .font(.system(size: 8.5).monospacedDigit()).foregroundStyle(.secondary).fixedSize()
                    }
                    ZStack(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: 2).fill(.primary.opacity(0.1)).frame(width: width, height: height)
                        if share != nil {
                            RoundedRectangle(cornerRadius: 2).fill(Color.accentColor.opacity(isToday ? 1 : 0.55))
                                .frame(width: width, height: max(2, height * p / maxP))
                        }
                    }
                    .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(isToday ? Color.primary.opacity(0.9) : .clear, lineWidth: 1))
                    Text(d.formatted(.dateTime.weekday(.abbreviated)).prefix(2))
                        .font(.system(size: 8.5, weight: isToday ? .bold : .regular))
                        .foregroundStyle(isToday ? .primary : .secondary).fixedSize()
                }
                .frame(width: width)
                .help(d.formatted(.dateTime.weekday(.wide).day().month())
                      + (share == nil ? "" : ": \(share!.estimated ? "≈" : "")\(Int(p.rounded()))% of the week"))
            }
        }
    }

    // MARK: Work, tokens, machine

    private var activity: some View {
        let st = model.usage.stats(project: nil)
        return pairs { pair("Worked", Fmt.duration(st.workedToday)); pair("Waited", Fmt.duration(st.waitedToday)) }
            .help("Every Claude Code session today: time spent on turns, and time waiting for your next prompt.")
    }

    private var tokens: some View {
        let st = model.usage.stats(project: nil)
        return HStack(spacing: 10) {
            pairs { pair("Today", Fmt.tokens(st.today.tokens)); pair("5 h", Fmt.tokens(st.last5h.tokens)) }
            pairs { pair("7 days", Fmt.tokens(st.last7d.tokens)); pair("30 days", Fmt.tokens(st.last30d.tokens)) }
            if st.errorsToday.count > 0 { pairs { pair("Errors", "\(st.errorsToday.count)", alert: true); pair("Sessions", "\(st.sessions.count)") } }
        }
        .help("Tokens on this Mac. Output today \(Fmt.tokens(st.today.output)), \(Fmt.percent(st.today.cacheHitRate)) of the input from the cache. "
              + "\(st.sessions.count) sessions; last 7 days: \(st.compactions7d) compactions, \(st.errors7d) API errors.")
    }

    private var top: some View {
        let shares = model.usage.topShares(since: now.addingTimeInterval(-7 * 86400))
        let next = roomy ? 3 : 1     // how many of each
        return Grid(horizontalSpacing: 10, verticalSpacing: 2) {
            ranking(shares.models, next, of: shares.total)
            ranking(shares.projects, next, of: shares.total)
            if shares.models.isEmpty && shares.projects.isEmpty { pair("No tokens yet", "") }
        }
        .help(UsageBarTop.help(shares))
    }

    /// "Opus 5.5 50%  Opus 5.6 49%": the first ones, in columns.
    @ViewBuilder private func ranking(_ items: [NamedValue], _ count: Int, of total: Int) -> some View {
        if !items.isEmpty {
            GridRow {
                ForEach(items.prefix(count)) { item in
                    HStack(spacing: 5) {
                        Text(item.name.count > 16 ? item.name.prefix(15) + "…" : item.name).foregroundStyle(.secondary)
                        Text(usageShare(item.value, of: total)).fontWeight(.semibold).monospacedDigit()
                    }
                    .font(.system(size: 11)).lineLimit(1).gridColumnAlignment(.leading)
                }
            }
        }
    }

    private var computers: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Image(systemName: "desktopcomputer").foregroundStyle(.green)
                Text(DashboardExport.computerName).font(.system(size: 11, weight: .semibold)).lineLimit(1)
            }
            small("plan %: all computers")
        }
        .help("Tokens, sessions and projects come from the Claude Code transcripts on this Mac only. "
              + "Plan usage (%) comes from your Claude account, so it includes every computer and claude.ai.")
    }
}

/// On its own: `model.system` changes every 3 s and shouldn't redraw the other sections.
private struct UsageBarCompactSystem: View {
    @Environment(AppModel.self) private var model
    @Environment(\.usageBarMeasuring) private var measuring

    var body: some View {
        let sys = model.system
        HStack(spacing: 7) {
            if measuring {      // the same width whatever the figures
                ring(0, "CPU", help: "")
                ring(0, "RAM", help: "")
                if sys.hasDisk { ring(0, "Disk", help: "") }
            } else {
                ring(sys.cpuFraction, "CPU", help: "\(sys.cores) cores, load \(String(format: "%.1f", sys.load1))")
                ring(sys.memoryFraction, "RAM", help: "\(Fmt.bytes(sys.usedMemory)) used of \(Fmt.bytes(sys.physicalMemory))")
                if sys.hasDisk {
                    ring(sys.diskFraction, "Disk", help: "\(Fmt.diskBytes(sys.diskFree)) available of \(Fmt.diskBytes(sys.diskTotal))")
                }
            }
        }
    }

    private func ring(_ fraction: Double, _ label: String, help: String) -> some View {
        UsageBarRing(fraction: fraction, label: label, size: 27).help("\(label): \(help)")
    }
}

/// The free room of a window's toolbar, shared out so that the view switch is in the middle of the window and the buttons
/// at its right edge.
struct ToolbarSpace: Equatable {
    /// Room before and after the switch.
    let before: CGFloat
    let after: CGFloat
    /// Room for the switch's icons beside its names.
    let switchIcons: Bool

    /// The toolbar never makes an item narrower, not even an empty one.
    static let narrowest: CGFloat = 36

    /// How much wider the names make the buttons.
    static let labelsWidth: CGFloat = 115

    /// The toolbar gives an item the width it asks for, and moves the buttons into its » menu when that is too much:
    /// so the fillers ask for what the rest leaves. `notices`: the buttons that come and go (waiting, hidden, Mac busy). `labels`: the toolbar shows names too.
    init(window: CGFloat, config: WindowConfig, notices: Int, labels: Bool = false) {
        let nameWidth = (config.folderName as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold)]).width
        let leading: CGFloat = 198 + nameWidth     // window and sidebar buttons, folder, its name
        let buttons: CGFloat = 282 + CGFloat(notices) * 120 + (labels ? Self.labelsWidth : 0)
        func free(icons: Bool) -> CGFloat { (window - leading - buttons - ViewSwitcher.width(icons: icons) - 16).rounded(.down) }
        switchIcons = free(icons: true) >= 2 * Self.narrowest
        let free = max(2 * Self.narrowest, free(icons: switchIcons))
        let centred = ((window - ViewSwitcher.width(icons: switchIcons)) / 2 - leading - 5).rounded(.down)
        before = min(max(Self.narrowest, centred), free - Self.narrowest)
        after = free - before
    }
}

/// An empty toolbar item: `ToolbarSpacer` didn't keep the buttons at the window's right edge. Dragging it moves the window.
struct ToolbarFiller: ToolbarContent {
    let width: CGFloat

    var body: some ToolbarContent {
        if #available(macOS 26, *) {
            item.sharedBackgroundVisibility(.hidden)      // no glass capsule around it
        } else {
            item
        }
    }

    private var item: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Color.clear
                .frame(width: width, height: 44)
                .background(UsageBarMouse(hasMenu: false))
        }
    }
}

/// The project's name is in the folder button: the title next to it would say it twice.
/// The window keeps its title for the Window menu and Mission Control.
struct NoToolbarTitle: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15, *) { content.toolbar(removing: .title) } else { content }
    }
}

/// Whether a window's toolbar shows names under its icons (right-click it › Icon and Text): the buttons are wider then.
@MainActor @Observable
final class ToolbarLabels {
    private(set) var shown = false
    @ObservationIgnored private weak var toolbar: NSToolbar?
    @ObservationIgnored private var observation: NSKeyValueObservation?

    func watch(_ toolbar: NSToolbar?) {
        guard let toolbar, toolbar !== self.toolbar else { return }
        self.toolbar = toolbar
        observation = toolbar.observe(\.displayMode, options: [.initial, .new]) { [weak self] bar, _ in
            MainActor.assumeIsolated {
                let labels = bar.displayMode == .iconAndLabel
                if self?.shown != labels { self?.shown = labels }
            }
        }
    }
}
