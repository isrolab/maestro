import SwiftUI
import AppKit

/// A slim, half-transparent bar that floats above every app, on every Space and over full-screen apps:
/// plan usage (5-hour session and week, pace, live reset countdowns, share per day), Claude worked / waited,
/// token totals, the top models and projects, CPU / RAM, and which computers the figures cover; one or two rows.
/// Same data as the Usage panel. Window ▸ Show or Hide Usage Bar (⌥⌘U); drag it anywhere, right-click for
/// sections, rows and opacity.
@MainActor
final class UsageBarController {
    static let shared = UsageBarController()
    private var panel: NSPanel?
    private var fitTimer: Timer?
    private static let frameName = "UsageBar"

    /// On by default; remembered across launches.
    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "usageBarVisible") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "usageBarVisible") }
    }

    var isVisible: Bool { panel?.isVisible == true }

    func restore() {
        // "Plan Usage" used to be one switch for both the session and the week.
        let d = UserDefaults.standard
        if let plan = d.object(forKey: "usageBarShowPlan") as? Bool {
            if d.object(forKey: "usageBarShowSession") == nil { d.set(plan, forKey: "usageBarShowSession") }
            if d.object(forKey: "usageBarShowWeek") == nil { d.set(plan, forKey: "usageBarShowWeek") }
            d.removeObject(forKey: "usageBarShowPlan")
        }
        if Self.enabled { show() }
    }
    func toggle() { isVisible ? hide() : show() }

    func show() {
        if panel == nil {
            panel = makePanel()
            // Keep the panel the size of its content: measured every second (counters change width) and right
            // after any setting changes (sections, rows). Measuring from outside SwiftUI's layout avoids the
            // feedback loops of sizingOptions and the missed updates of size preferences.
            fitTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
                MainActor.assumeIsolated { UsageBarController.shared.refit() }
            }
            NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { _ in
                DispatchQueue.main.async { MainActor.assumeIsolated { UsageBarController.shared.refit() } }
            }
        }
        panel?.orderFrontRegardless()
        refit()
        Self.enabled = true
    }

    func hide() {
        panel?.orderOut(nil)
        Self.enabled = false
    }

    private func makePanel() -> NSPanel {
        let p = UsageBarPanel(contentRect: NSRect(x: 0, y: 0, width: 900, height: 64),
                              styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isFloatingPanel = true
        p.level = .statusBar                  // above normal windows of every app
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        p.hidesOnDeactivate = false
        p.canHide = false                     // stays when Maestro is hidden (⌘H)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.isReleasedWhenClosed = false
        // The panel follows the content's size (see `refit`). Letting the hosting view size the window
        // itself (sizingOptions) loops between SwiftUI and AppKit layout and overflows the stack.
        let host = NSHostingView(rootView: UsageBarView().environment(AppModel.shared))
        // Only report the ideal size (intrinsicContentSize); never let the hosting view resize the window.
        host.sizingOptions = [.intrinsicContentSize]
        p.contentView = host
        let size = host.intrinsicContentSize
        if !p.setFrameUsingName(Self.frameName), let screen = NSScreen.main {
            // First time: centred at the top of the main screen, under the menu bar.
            let v = screen.visibleFrame
            p.setFrame(NSRect(x: v.midX - size.width / 2, y: v.maxY - size.height - 8,
                              width: size.width, height: size.height), display: false)
        }
        p.setFrameAutosaveName(Self.frameName)
        return p
    }

    /// Resizes the panel to the content, keeping its top-left corner in place.
    func refit() {
        guard let content = panel?.contentView else { return }
        content.invalidateIntrinsicContentSize()
        content.layoutSubtreeIfNeeded()
        fit(content.intrinsicContentSize)
    }

    private func fit(_ size: CGSize) {
        guard let panel, panel.isVisible, size.width > 1, size.height > 1 else { return }
        let screen = (panel.screen ?? NSScreen.main)?.visibleFrame
        let d = UserDefaults.standard
        if let screen, size.width > screen.width - 16, !d.bool(forKey: "usageBarTwoRows"),
           !d.bool(forKey: "usageBarRowsChosen") {
            d.set(true, forKey: "usageBarTwoRows")   // too wide for this screen: the view re-lays out in two rows
            return
        }
        let f = panel.frame
        guard abs(f.width - size.width) > 0.5 || abs(f.height - size.height) > 0.5 else { return }
        var x = f.minX
        if let screen { x = min(max(x, screen.minX), max(screen.minX, screen.maxX - size.width)) }
        panel.setFrame(NSRect(x: x, y: f.maxY - size.height, width: size.width, height: size.height), display: true)
    }
}

/// Never takes focus from the app you're working in; a left drag anywhere moves it.
final class UsageBarPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown where event.modifierFlags.contains(.control), .rightMouseDown:
            if let view = contentView { NSMenu.popUpContextMenu(UsageBarMenu.shared.make(), with: event, for: view) }
        case .leftMouseDown:
            performDrag(with: event)
        default:
            super.sendEvent(event)
        }
    }
}

/// The right-click menu. Reads and writes the same defaults as the view's @AppStorage, so it updates live.
@MainActor
final class UsageBarMenu: NSObject {
    static let shared = UsageBarMenu()
    static let sections: [(title: String, key: String)] = [
        ("Account", "usageBarShowAccount"), ("This Session", "usageBarShowSession"),
        ("This Week", "usageBarShowWeek"), ("Share per Day", "usageBarShowDays"),
        ("Claude Worked / Waited", "usageBarShowActivity"), ("Tokens", "usageBarShowTokens"),
        ("Top Models and Projects", "usageBarShowTop"), ("RAM and CPU", "usageBarShowSystem"),
        ("Computers", "usageBarShowComputers"),
    ]

    func make() -> NSMenu {
        let d = UserDefaults.standard
        let menu = NSMenu()
        menu.autoenablesItems = false
        for s in Self.sections {
            let item = NSMenuItem(title: s.title, action: #selector(toggle(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = s.key
            item.state = (d.object(forKey: s.key) as? Bool ?? true) ? .on : .off
            if s.key == "usageBarShowDays" { item.isEnabled = d.object(forKey: "usageBarShowWeek") as? Bool ?? true }
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let rows = NSMenuItem(title: "Two Rows", action: #selector(toggle(_:)), keyEquivalent: "")
        rows.target = self
        rows.representedObject = "usageBarTwoRows"
        rows.state = d.bool(forKey: "usageBarTwoRows") ? .on : .off
        menu.addItem(rows)
        let current = d.object(forKey: "usageBarOpacity") as? Double ?? 0.5
        let opacity = NSMenuItem(title: "Background Opacity", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for (title, value) in [("30%", 0.3), ("50%", 0.5), ("70%", 0.7), ("90%", 0.9)] {
            let item = NSMenuItem(title: title, action: #selector(setOpacity(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = value
            item.state = abs(current - value) < 0.01 ? .on : .off
            sub.addItem(item)
        }
        opacity.submenu = sub
        menu.addItem(opacity)
        menu.addItem(.separator())
        let account = NSMenuItem(title: "Account", action: nil, keyEquivalent: "")
        let accountMenu = NSMenu()
        if let i = AppModel.shared.account.info, i.loggedIn {
            let who = NSMenuItem(title: [i.email, AppModel.shared.account.planLabel].filter { !$0.isEmpty }.joined(separator: " · "),
                                 action: nil, keyEquivalent: "")
            who.isEnabled = false
            accountMenu.addItem(who)
            accountMenu.addItem(.separator())
        }
        for (title, url) in [("Billing and Subscription…", AccountLinks.billing), ("Usage Limits on claude.ai…", AccountLinks.usage)] {
            let item = NSMenuItem(title: title, action: #selector(openLink(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = url
            accountMenu.addItem(item)
        }
        let details = NSMenuItem(title: "Account Details, Sign Out, Switch Account…", action: #selector(openAccount), keyEquivalent: "")
        details.target = self
        accountMenu.addItem(details)
        account.submenu = accountMenu
        menu.addItem(account)
        let open = NSMenuItem(title: "Open Maestro", action: #selector(openApp), keyEquivalent: "")
        open.target = self
        menu.addItem(open)
        let hide = NSMenuItem(title: "Hide Usage Bar (⌥⌘U)", action: #selector(hideBar), keyEquivalent: "")
        hide.target = self
        menu.addItem(hide)
        return menu
    }

    @objc private func toggle(_ item: NSMenuItem) {
        guard let key = item.representedObject as? String else { return }
        UserDefaults.standard.set(item.state != .on, forKey: key)
        // Your choice of rows wins over the automatic switch.
        if key == "usageBarTwoRows" { UserDefaults.standard.set(true, forKey: "usageBarRowsChosen") }
    }
    @objc private func setOpacity(_ item: NSMenuItem) {
        if let v = item.representedObject as? Double { UserDefaults.standard.set(v, forKey: "usageBarOpacity") }
    }
    @objc private func openLink(_ item: NSMenuItem) {
        if let url = item.representedObject as? URL { NSWorkspace.shared.open(url) }
    }
    @objc private func openAccount() {
        UserDefaults.standard.set(SettingsTab.account.rawValue, forKey: "settingsTab")
        NSApp.activate(ignoringOtherApps: true)
        NotificationCenter.default.post(name: .maestroOpenSettings, object: nil)
    }
    @objc private func openApp() { NSApp.activate(ignoringOtherApps: true) }
    @objc private func hideBar() { UsageBarController.shared.hide() }
}

// MARK: - View

struct UsageBarView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("usageBarOpacity") private var opacity = 0.5
    @AppStorage("usageBarShowAccount") private var showAccount = true
    @AppStorage("usageBarShowSession") private var showSession = true
    @AppStorage("usageBarShowWeek") private var showWeek = true
    @AppStorage("usageBarShowDays") private var showDays = true
    @AppStorage("usageBarShowTokens") private var showTokens = true
    @AppStorage("usageBarShowTop") private var showTop = true
    @AppStorage("usageBarShowActivity") private var showActivity = true
    @AppStorage("usageBarShowSystem") private var showSystem = true
    @AppStorage("usageBarShowComputers") private var showComputers = true
    @AppStorage("usageBarTwoRows") private var twoRows = false

    var body: some View {
        // Totals refresh every 30 s (and whenever new transcript lines are read);
        // the countdowns tick every second on their own.
        TimelineView(.periodic(from: .now, by: 30)) { ctx in
            let usage = model.usage
            let _ = usage.version
            let st = usage.stats(project: nil)
            let first = row1(st, now: ctx.date), second = row2(st)
            VStack(alignment: .leading, spacing: 0) {
                if twoRows {
                    VStack(alignment: .leading, spacing: 8) {
                        // fixedSize on each row: a row must never be squeezed to the other row's width.
                        if !first.isEmpty { HStack(alignment: .center, spacing: 16) { sections(first) }.fixedSize() }
                        if !first.isEmpty && !second.isEmpty { Rectangle().fill(.white.opacity(0.12)).frame(height: 1) }
                        if !second.isEmpty { HStack(alignment: .center, spacing: 16) { sections(second) }.fixedSize() }
                    }
                } else {
                    HStack(alignment: .center, spacing: 16) { sections(first + second) }.fixedSize()
                }
                if first.isEmpty && second.isEmpty {
                    Text("Usage bar: right-click to choose what to show").font(.caption)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .fixedSize()
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.6), radius: 1, y: 0.5)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.black.opacity(opacity)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.12)))
        .environment(\.colorScheme, .dark)
    }

    /// Plan usage and Claude's time on the first row; tokens, top lists, machine and computers on the second.
    private func row1(_ st: UsageStats, now: Date) -> [AnyView] {
        var v: [AnyView] = []
        if showAccount, let i = model.account.info { v.append(AnyView(account(i, now: now))) }
        if showSession { v.append(AnyView(session(now: now))) }
        if showWeek { v.append(AnyView(week(now: now))) }
        if showActivity { v.append(AnyView(activity(st))) }
        return v
    }

    private func row2(_ st: UsageStats) -> [AnyView] {
        var v: [AnyView] = []
        if showTokens { v.append(AnyView(tokens(st))) }
        if showTop { v.append(AnyView(top(st))) }
        if showSystem { v.append(AnyView(system)) }
        if showComputers { v.append(AnyView(computers)) }
        return v
    }

    /// Sections separated by thin dividers.
    @ViewBuilder private func sections(_ views: [AnyView]) -> some View {
        ForEach(views.indices, id: \.self) { i in
            if i > 0 { divider }
            views[i]
        }
    }

    private var divider: some View {
        Rectangle().fill(.white.opacity(0.18)).frame(width: 1, height: 38)
    }

    // MARK: Plan usage

    /// The 5-hour session and its countdown. It doesn't depend on the week: it stays while the week waits
    /// for a fresh reading.
    private func session(now: Date) -> some View {
        let plan = model.plan
        let est = estimatedSession(now: now)
        return HStack(alignment: .center, spacing: 16) {
            sessionGauge(plan.session, estimate: est)
            sessionCountdown(plan.session, estimate: est)
        }
        .help(plan.updatedAt.map { "Plan usage updated \(Fmt.since($0))" } ?? "")
    }

    /// This week: gauge, countdown and the week's days.
    @ViewBuilder private func week(now: Date) -> some View {
        let plan = model.plan
        HStack(alignment: .center, spacing: 16) {
            if let week = plan.week, !week.hasReset {
                weekGauge(week)
                countdown(week)
                if showDays, let f = plan.history.forecast(for: week, now: now,
                                                           tokens: { model.usage.tokens(from: $0, to: $1) }) {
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
            PaceBar(used: w.usedPercent / 100, marker: w.elapsedFraction, tint: tint(w.usedPercent))
                .frame(width: 170, height: 6)
            Text("\(pace) · \(Int(elapsed))% of week gone").font(.caption2).foregroundStyle(.white.opacity(0.7))
        }
        .frame(width: 170)
        .help("Blue: \(Int(w.usedPercent))% of your weekly limit used. Tick: \(Int(elapsed))% of the 7-day window has passed. "
              + "Fill left of the tick = under pace (you'd finish the week below 100%); past it = ahead of pace.")
    }

    /// The current 5-hour session window, worked out from your activity (`UsageStats.windowStart`): it starts at
    /// the first message after a gap of 5 hours or more, or 5 hours after the previous window started when you
    /// work without such a gap. Used when the plan reports no 5-hour limit.
    struct SessionEstimate { var start: Date; var end: Date; var tokens: Int; var calls: Int }

    private func estimatedSession(now: Date) -> SessionEstimate? {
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
            PaceBar(used: fill, marker: marker, tint: live != nil ? tint(live!.usedPercent) : Color.teal,
                    showMarker: live != nil)
                .frame(width: 170, height: 6)
            Text(note).font(.caption2).foregroundStyle(.white.opacity(0.7)).fixedSize()
        }
        .frame(width: 170, alignment: .leading)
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
    /// days still to come are empty, today is highlighted. The week is 7 × 24 h from the plan's start time, so
    /// the first and last days are partial: their labels carry the hour ("Fr 11→", "→11 Fr").
    private func days(_ f: WeekForecast, week: LimitWindow) -> some View {
        let cal = Calendar.current
        let known = Dictionary(f.days.map { (cal.startOfDay(for: $0.day), $0) }, uniquingKeysWith: { a, _ in a })
        var all: [Date] = []
        var day = cal.startOfDay(for: week.start)
        while day < week.resetsAt { all.append(day); day = cal.date(byAdding: .day, value: 1, to: day)! }
        let first = all.first, last = all.last
        let startPartial = week.start > cal.startOfDay(for: week.start)
        let endPartial = week.resetsAt > cal.startOfDay(for: week.resetsAt)
        let maxP = max(5, f.days.compactMap(\.percent).max() ?? 0)
        let today = cal.startOfDay(for: Date())
        return HStack(alignment: .bottom, spacing: 3) {
            ForEach(all, id: \.self) { d in
                let share = known[d]
                let p = share?.percent ?? 0
                let isToday = d == today
                let name = String(d.formatted(.dateTime.weekday(.abbreviated)).prefix(2))
                let isFirst = d == first && startPartial && all.count > 1
                let isLast = d == last && endPartial && all.count > 1
                let label = isFirst ? "\(name) \(Self.clock(week.start))→" : isLast ? "→\(Self.clock(week.resetsAt)) \(name)" : name
                let when = isFirst ? ", from \(Self.clock(week.start)) (week started)"
                    : isLast ? ", until \(Self.clock(week.resetsAt)) (week resets)" : ""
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
                    Text(label)
                        .font(.system(size: 9, weight: isToday ? .bold : .regular).monospacedDigit())
                        .foregroundStyle(.white.opacity(isToday ? 1 : 0.65))
                        .fixedSize()
                }
                .frame(minWidth: 26)
                .help(share == nil ? d.formatted(.dateTime.weekday(.wide).day().month()) + when
                      : "\(d.formatted(.dateTime.weekday(.wide).day().month()))\(when): \(share!.estimated ? "≈" : "")\(Int(p.rounded()))% of the week")
            }
        }
        .frame(height: 40, alignment: .bottom)
    }

    /// A short time for the partial days' labels: "11", "11:30" (24-hour clock), or "11a", "11:30p" (12-hour).
    static func clock(_ d: Date) -> String {
        let c = Calendar.current.dateComponents([.hour, .minute], from: d)
        let h = c.hour ?? 0, m = c.minute ?? 0
        let mm = m == 0 ? "" : String(format: ":%02d", m)
        let fmt = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current) ?? "H"
        if fmt.contains("a") { return "\(h % 12 == 0 ? 12 : h % 12)\(mm)\(h < 12 ? "a" : "p")" }
        return "\(h)\(mm)"
    }

    // MARK: Account

    /// Plan badge and name; list price and login expiry on a small line. Email and details in the tooltip.
    private func account(_ i: ClaudeAccount.Info, now: Date) -> some View {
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
        .fixedSize()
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

    // MARK: Claude worked / waited, RAM and CPU

    private func activity(_ st: UsageStats) -> some View {
        HStack(alignment: .center, spacing: 14) {
            Metric(title: "Claude worked", value: Fmt.duration(st.workedToday), detail: "today, all sessions")
            Metric(title: "Waited for you", value: Fmt.duration(st.waitedToday), detail: "between turns")
        }
        .help("From every Claude Code session's transcript today: time spent on turns, and time between a reply and your next prompt in the same session.")
    }

    /// Which computers the figures cover. Plan % comes from your account (every computer, claude.ai too);
    /// everything else comes from the Claude Code transcripts on this Mac.
    private var computers: some View {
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

    private static let computerName = DashboardExport.computerName

    /// CPU and RAM as two small rings (% inside), with the cores and the memory size under them.
    private var system: some View {
        let sys = model.system
        return HStack(spacing: 8) {
            SystemRing(fraction: sys.cpuFraction, label: "CPU · \(sys.cores) cores")
                .help(String(format: "CPU: %.0f%% busy, load %.1f on %d cores.", sys.cpuFraction * 100, sys.load1, sys.cores))
            SystemRing(fraction: sys.memoryFraction, label: "RAM · \(Fmt.bytes(sys.physicalMemory))")
                .help("RAM: \(Fmt.bytes(sys.usedMemory)) used of \(Fmt.bytes(sys.physicalMemory)), "
                      + "\(Fmt.bytes(sys.physicalMemory - min(sys.usedMemory, sys.physicalMemory))) free.")
        }
    }

    // MARK: Tokens

    private func tokens(_ st: UsageStats) -> some View {
        let active = st.sessions.filter { $0.last > Date().addingTimeInterval(-86400) }.count
        return HStack(alignment: .center, spacing: 14) {
            Metric(title: "Today", value: Fmt.tokens(st.today.tokens), detail: "\(st.today.messages) calls")
            Metric(title: "5 h", value: Fmt.tokens(st.last5h.tokens), detail: "\(st.last5h.messages) calls")
            Metric(title: "7 days", value: Fmt.tokens(st.last7d.tokens), detail: "\(st.last7d.messages) calls")
            Metric(title: "30 days", value: Fmt.tokens(st.last30d.tokens), detail: "\(st.last30d.messages) calls")
            Metric(title: "Output today", value: Fmt.tokens(st.today.output), detail: "cache \(Fmt.percent(st.today.cacheHitRate))")
            Metric(title: "Sessions", value: "\(st.sessions.count)", detail: "\(active) active 24h")
            Metric(title: "Compactions", value: "\(st.compactions7d)", detail: "7 days")
            Metric(title: "API errors", value: "\(st.errors7d)", detail: "\(st.errorsToday.count) today",
                   alert: st.errors7d > 0)
        }
    }

    // MARK: Top models and projects

    /// The top model and project of the current week (since the plan's weekly window started; the last 7 days
    /// when there is no reading), with their share of the week's tokens, and the next two on a small line.
    private func top(_ st: UsageStats) -> some View {
        let week = model.plan.week.flatMap { $0.hasReset ? nil : $0 }
        let since = week?.start ?? Date().addingTimeInterval(-7 * 86400)
        let shares = model.usage.topShares(since: since)
        let period = week != nil ? "this week" : "7 days"
        return HStack(alignment: .top, spacing: 12) {
            ShareList(title: "Model, \(period)", items: shares.models, total: shares.total)
            ShareList(title: "Project, \(period)", items: shares.projects, total: shares.total)
        }
        .help("Share of the tokens used \(week != nil ? "since your week started (" + since.formatted(.dateTime.weekday(.abbreviated).hour().minute()) + ")" : "in the last 7 days") "
              + "on this Mac: \(Fmt.tokens(shares.total)) in all. "
              + shares.models.prefix(3).map { "\($0.name) \(Fmt.tokens(Int($0.value)))" }.joined(separator: ", ") + "; "
              + shares.projects.prefix(3).map { "\($0.name) \(Fmt.tokens(Int($0.value)))" }.joined(separator: ", ") + ".")
    }

    private func tint(_ percent: Double) -> Color {
        percent >= 90 ? .red : percent >= 75 ? .orange : .accentColor
    }

}

/// Filled bar with a tick where the window's elapsed time is.
private struct PaceBar: View {
    var used: Double
    var marker: Double
    var tint: Color
    var showMarker = true

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.18))
                if used > 0 { Capsule().fill(tint).frame(width: max(4, g.size.width * min(1, used))) }
                if showMarker {
                    Rectangle().fill(.white.opacity(0.9))
                        .frame(width: 1.5, height: g.size.height + 4)
                        .offset(x: g.size.width * min(1, marker) - 0.75)
                }
            }
        }
    }
}

private struct Metric: View {
    var title: String
    var value: String
    var detail: String
    var alert = false

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.caption).foregroundStyle(.white.opacity(0.75))
            Text(value).font(.system(size: 15, weight: .semibold).monospacedDigit())
                .foregroundStyle(alert ? Color.red : Color.white)
            Text(detail).font(.caption2.monospacedDigit()).foregroundStyle(.white.opacity(0.7))
        }
        .fixedSize()
    }
}

/// The top item with its share, the next two on a small line.
private struct ShareList: View {
    var title: String
    var items: [NamedValue]
    var total: Int

    private func share(_ v: Double) -> String {
        guard total > 0 else { return "—" }
        let p = v / Double(total) * 100
        return p > 0 && p < 1 ? "<1%" : "\(Int(p.rounded()))%"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.caption).foregroundStyle(.white.opacity(0.75))
            if let first = items.first {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(first.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text(share(first.value)).font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.7))
                }
                Text(items.dropFirst().prefix(2).map { "\($0.name) \(share($0.value))" }.joined(separator: " · "))
                    .font(.caption2).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
            } else {
                Text("—").font(.system(size: 13, weight: .semibold))
                Text("no tokens yet").font(.caption2).foregroundStyle(.white.opacity(0.7))
            }
        }
        .fixedSize()
    }
}

/// A small ring gauge with the % inside and a label under it.
private struct SystemRing: View {
    var fraction: Double
    var label: String

    var body: some View {
        let tint: Color = fraction > 0.9 ? .red : fraction > 0.7 ? .orange : .green
        VStack(spacing: 1) {
            ZStack {
                Circle().stroke(.white.opacity(0.18), lineWidth: 3.5)
                Circle().trim(from: 0, to: min(1, max(0.01, fraction)))
                    .stroke(tint, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(Int((fraction * 100).rounded()))%")
                    .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
            }
            .frame(width: 32, height: 32)
            Text(label).font(.system(size: 9)).foregroundStyle(.white.opacity(0.75))
        }
        .fixedSize()
    }
}

extension UsageTotals {
    /// Share of input tokens read from the cache.
    var cacheHitRate: Double {
        let inTotal = input + cacheRead + cacheWrite
        return inTotal == 0 ? 0 : Double(cacheRead) / Double(inTotal)
    }
}
