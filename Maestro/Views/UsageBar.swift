import SwiftUI
import AppKit

/// A slim, half-transparent bar that floats above every app, on every Space and over full-screen apps:
/// plan usage (week, pace, live reset countdown, forecast, share per day), token totals, and the top
/// models and projects. Same data as the Usage panel. Window ▸ Usage Bar (⌥⌘U) shows or hides it;
/// drag it anywhere, right-click for opacity and sections.
@MainActor
final class UsageBarController {
    static let shared = UsageBarController()
    private var panel: NSPanel?
    private static let frameName = "UsageBar"

    /// On by default; remembered across launches.
    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "usageBarVisible") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "usageBarVisible") }
    }

    var isVisible: Bool { panel?.isVisible == true }

    func restore() { if Self.enabled { show() } }
    func toggle() { isVisible ? hide() : show() }

    func show() {
        if panel == nil { panel = makePanel() }
        panel?.orderFrontRegardless()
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
        // The view reports its size and the panel follows (see `fit`). Letting the hosting view size the
        // window itself (sizingOptions) loops between SwiftUI and AppKit layout and overflows the stack.
        let host = NSHostingView(rootView: UsageBarView(onSize: { [weak self] in self?.fit($0) })
            .environment(AppModel.shared))
        host.sizingOptions = []
        p.contentView = host
        let size = host.fittingSize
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
    private func fit(_ size: CGSize) {
        guard let panel, size.width > 1, size.height > 1 else { return }
        let f = panel.frame
        guard abs(f.width - size.width) > 0.5 || abs(f.height - size.height) > 0.5 else { return }
        DispatchQueue.main.async {
            panel.setFrame(NSRect(x: f.minX, y: f.maxY - size.height, width: size.width, height: size.height), display: true)
        }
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
        ("Plan Usage", "usageBarShowPlan"), ("Share per Day", "usageBarShowDays"),
        ("Claude Worked / Waited", "usageBarShowActivity"), ("Tokens", "usageBarShowTokens"),
        ("Top Models and Projects", "usageBarShowTop"), ("RAM and CPU", "usageBarShowSystem"),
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
            if s.key == "usageBarShowDays" { item.isEnabled = d.object(forKey: "usageBarShowPlan") as? Bool ?? true }
            menu.addItem(item)
        }
        menu.addItem(.separator())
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
    }
    @objc private func setOpacity(_ item: NSMenuItem) {
        if let v = item.representedObject as? Double { UserDefaults.standard.set(v, forKey: "usageBarOpacity") }
    }
    @objc private func openApp() { NSApp.activate(ignoringOtherApps: true) }
    @objc private func hideBar() { UsageBarController.shared.hide() }
}

// MARK: - View

struct UsageBarView: View {
    var onSize: (CGSize) -> Void = { _ in }
    @Environment(AppModel.self) private var model
    @AppStorage("usageBarOpacity") private var opacity = 0.5
    @AppStorage("usageBarShowPlan") private var showPlan = true
    @AppStorage("usageBarShowDays") private var showDays = true
    @AppStorage("usageBarShowTokens") private var showTokens = true
    @AppStorage("usageBarShowTop") private var showTop = true
    @AppStorage("usageBarShowActivity") private var showActivity = true
    @AppStorage("usageBarShowSystem") private var showSystem = true

    var body: some View {
        // Totals and the forecast refresh every 30 s (and whenever new transcripts are read);
        // the countdown ticks every second on its own.
        TimelineView(.periodic(from: .now, by: 30)) { ctx in
            let usage = model.usage
            let _ = usage.version
            let st = usage.stats(project: nil)
            HStack(alignment: .center, spacing: 16) {
                let sections = [showPlan, showActivity, showTokens, showTop, showSystem]
                if showPlan { plan(now: ctx.date) }
                if showActivity { if showPlan { divider }; activity(st) }
                if showTokens { if sections[..<2].contains(true) { divider }; tokens(st) }
                if showTop { if sections[..<3].contains(true) { divider }; top(st) }
                if showSystem { if sections[..<4].contains(true) { divider }; system }
                if !sections.contains(true) {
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
        .background(GeometryReader { g in
            Color.clear.preference(key: UsageBarSizeKey.self, value: g.size)
        })
        .onPreferenceChange(UsageBarSizeKey.self) { onSize($0) }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var divider: some View {
        Rectangle().fill(.white.opacity(0.18)).frame(width: 1, height: 38)
    }

    // MARK: Plan usage

    @ViewBuilder private func plan(now: Date) -> some View {
        let plan = model.plan
        if let week = plan.week, !week.hasReset {
            HStack(alignment: .center, spacing: 16) {
                weekGauge(week)
                countdown(week)
                if let f = plan.history.forecast(for: week, now: now,
                                                 tokens: { model.usage.tokens(from: $0, to: $1) }) {
                    forecast(f, week: week)
                    if showDays { days(f, week: week) }
                }
                if let s = plan.session, !s.hasReset { sessionGauge(s) }
            }
            .help(plan.updatedAt.map { "Plan usage updated \(Fmt.since($0))" } ?? "")
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text("Plan usage").font(.caption.bold())
                Text("Shows after a Claude Code reply").font(.caption2).foregroundStyle(.white.opacity(0.7))
            }
        }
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

    private func sessionGauge(_ s: LimitWindow) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text("Session").font(.caption).foregroundStyle(.white.opacity(0.75))
                Spacer(minLength: 8)
                Text("\(Int(s.usedPercent.rounded()))%").font(.system(size: 15, weight: .semibold).monospacedDigit())
            }
            PaceBar(used: s.usedPercent / 100, marker: s.elapsedFraction, tint: tint(s.usedPercent))
                .frame(width: 100, height: 6)
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                Text("resets in \(Fmt.hoursCountdown(s.resetsAt.timeIntervalSince(ctx.date)))")
                    .font(.caption2.monospacedDigit()).foregroundStyle(.white.opacity(0.7))
            }
        }
        .frame(width: 100)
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

    private func forecast(_ f: WeekForecast, week: LimitWindow) -> some View {
        let projected = Int(min(f.projectedAtReset, 999).rounded())
        let (icon, color, text): (String, Color, String) = {
            if let out = f.runsOutAt {
                return ("exclamationmark.octagon.fill", .red,
                        "100% by " + out.formatted(.dateTime.weekday(.abbreviated).hour().minute()))
            }
            if f.projectedAtReset >= 80 { return ("exclamationmark.triangle.fill", .orange, "≈\(projected)% at reset") }
            return ("checkmark.circle.fill", .green, "≈\(projected)% at reset")
        }()
        return VStack(alignment: .leading, spacing: 2) {
            Label { Text(text).font(.callout.weight(.medium)) } icon: { Image(systemName: icon).foregroundStyle(color) }
            Text(String(format: "%.1f%%/h · %.0f%%/day", f.ratePerHour, f.ratePerHour * 24))
                .font(.caption2.monospacedDigit()).foregroundStyle(.white.opacity(0.7))
        }
        .help("At this pace (" + (f.recentRate ? "last 24 hours" : "since the window started") + ")")
    }

    /// Every day of the window, from the day it started to the day it resets (8 days: Fri … Fri);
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
                    Text(share?.percent == nil ? " " : "\(share!.estimated ? "≈" : "")\(Int(p.rounded()))")
                        .font(.system(size: 9).monospacedDigit()).foregroundStyle(.white.opacity(0.75))
                    ZStack(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: 2).fill(.white.opacity(0.08)).frame(width: 18, height: 20)
                        if share != nil {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(isToday ? Color.accentColor : Color.accentColor.opacity(0.55))
                                .frame(width: 18, height: max(2, 20 * p / maxP))
                        }
                    }
                    .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(isToday ? Color.white.opacity(0.9) : .clear, lineWidth: 1))
                    Text(d.formatted(.dateTime.weekday(.abbreviated)).prefix(2))
                        .font(.system(size: 9, weight: isToday ? .bold : .regular))
                        .foregroundStyle(.white.opacity(isToday ? 1 : 0.65))
                }
                .help(share == nil ? d.formatted(.dateTime.weekday(.wide).day().month())
                      : "\(d.formatted(.dateTime.weekday(.wide))): \(share!.estimated ? "≈" : "")\(Int(p.rounded()))% of the week")
            }
        }
        .frame(height: 40, alignment: .bottom)
    }

    // MARK: Claude worked / waited, RAM and CPU

    private func activity(_ st: UsageStats) -> some View {
        HStack(alignment: .center, spacing: 14) {
            Metric(title: "Claude worked", value: Fmt.duration(st.workedToday), detail: "today, all sessions")
            Metric(title: "Waited for you", value: Fmt.duration(st.waitedToday), detail: "between turns")
        }
        .help("From every Claude Code session's transcript today: time spent on turns, and time between a reply and your next prompt in the same session.")
    }

    private var system: some View {
        let sys = model.system
        return HStack(alignment: .center, spacing: 14) {
            Metric(title: "CPU", value: Fmt.percent(sys.cpuFraction), detail: String(format: "load %.1f / %d", sys.load1, sys.cores),
                   alert: sys.cpuFraction > 0.9)
            Metric(title: "RAM", value: Fmt.percent(sys.memoryFraction),
                   detail: "\(Fmt.bytes(sys.usedMemory)) of \(Fmt.bytes(sys.physicalMemory))", alert: sys.memoryFraction > 0.9)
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

    private func top(_ st: UsageStats) -> some View {
        HStack(alignment: .top, spacing: 14) {
            TopList(title: "Models, 30 d", items: Array(st.byModel.prefix(3)))
            TopList(title: "Projects, 30 d", items: Array(st.byProject.prefix(3)), current: st.currentProject)
        }
    }

    private func tint(_ percent: Double) -> Color {
        percent >= 90 ? .red : percent >= 75 ? .orange : .accentColor
    }

}

private struct UsageBarSizeKey: PreferenceKey {
    static let defaultValue: CGSize = .zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) { value = nextValue() }
}

/// Filled bar with a tick where the window's elapsed time is.
private struct PaceBar: View {
    var used: Double
    var marker: Double
    var tint: Color

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.18))
                Capsule().fill(tint).frame(width: max(4, g.size.width * min(1, used)))
                Rectangle().fill(.white.opacity(0.9))
                    .frame(width: 1.5, height: g.size.height + 4)
                    .offset(x: g.size.width * min(1, marker) - 0.75)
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

private struct TopList: View {
    var title: String
    var items: [NamedValue]
    /// Shown as an extra row (●) when it isn't among `items`; marked when it is.
    var current: NamedValue? = nil

    var body: some View {
        let rows = items + (current.map { c in items.contains { $0.name == c.name } ? [] : [c] } ?? [])
        let maxV = items.map(\.value).max() ?? 1
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.white.opacity(0.75))
            ForEach(rows) { item in
                let isCurrent = item.name == current?.name
                HStack(spacing: 5) {
                    Text((isCurrent ? "● " : "") + item.name).font(.caption2.weight(isCurrent ? .semibold : .regular))
                        .lineLimit(1).frame(width: 84, alignment: .leading)
                    Capsule().fill(Color.accentColor)
                        .frame(width: max(2, 46 * item.value / max(maxV, 1)), height: 4)
                        .frame(width: 46, alignment: .leading)
                    Text(Fmt.tokens(Int(item.value))).font(.caption2.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.8))
                }
            }
        }
    }
}

extension UsageTotals {
    /// Share of input tokens read from the cache.
    var cacheHitRate: Double {
        let inTotal = input + cacheRead + cacheWrite
        return inTotal == 0 ? 0 : Double(cacheRead) / Double(inTotal)
    }
}
