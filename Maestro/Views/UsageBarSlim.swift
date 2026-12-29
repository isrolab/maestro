import SwiftUI

/// One section of the vertical floating bar: a slim centred strip, half the width of a normal column, with the main
/// figure of each section. What doesn't fit (dates, daily percentages, third model and project) is in the tooltips.
struct UsageBarSlim: View {
    static let width: CGFloat = 92
    let section: UsageBarSection
    let now: Date
    @Environment(AppModel.self) private var model
    @AppStorage("usageBarShowDays") private var showDays = true

    var body: some View {
        let _ = model.usage.version
        VStack(spacing: 3) {
            switch section {
            case .outage: outage
            case .recovered: recovered
            case .account: account
            case .session: session
            case .week: week
            case .activity: activity
            case .tokens: tokens
            case .top: top
            case .system: UsageBarSlimSystem()
            case .computers: EmptyView()
            }
        }
        .frame(width: Self.width)
        .multilineTextAlignment(.center)
    }

    private func small(_ s: String) -> some View {
        Text(s).font(.caption2).foregroundStyle(.white.opacity(0.7)).lineLimit(1).minimumScaleFactor(0.8)
    }

    private func big(_ s: String) -> some View {
        Text(s).font(.system(size: 22, weight: .bold).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.6)
    }

    private func countdown(to end: Date, prefix: String = "") -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            Text(prefix + Fmt.hoursCountdown(end.timeIntervalSince(ctx.date)))
                .font(.system(size: 17, weight: .semibold).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(.top, 3)
    }

    private func row(_ name: String, _ value: String, alert: Bool = false) -> some View {
        HStack(spacing: 4) {
            Text(name).font(.system(size: 11)).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 0)
            Text(value).font(.system(size: 10.5, weight: .medium).monospacedDigit())
                .foregroundStyle(alert ? Color.red : Color.white.opacity(0.75)).fixedSize()
        }
    }

    // MARK: Claude stopped, account

    @ViewBuilder private var outage: some View {
        if let o = model.outage {
            VStack(spacing: 3) {
                Image(systemName: "exclamationmark.octagon.fill").font(.system(size: 18)).foregroundStyle(.red)
                Text("Claude stopped").font(.system(size: 11, weight: .semibold))
                Text(o.headline).font(.caption2).fixedSize(horizontal: false, vertical: true)
                small("since \(o.since.formatted(date: .omitted, time: .shortened))")
            }
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 8).fill(.red.opacity(0.35)))
            .help(o.message.isEmpty ? o.headline : o.message)
        }
    }

    @ViewBuilder private var recovered: some View {
        if let r = model.outageRecovered {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 18)).foregroundStyle(.green)
            Text("Claude works again").font(.system(size: 11, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
            small("stopped \(Fmt.duration(r.at.timeIntervalSince(r.since)))")
        }
    }

    @ViewBuilder private var account: some View {
        if let i = model.account.info {
            let expiresSoon = i.loginExpiresAt.map { $0.timeIntervalSince(now) < 3 * 86400 } ?? false
            VStack(spacing: 3) {
                Text(i.loggedIn ? model.account.planLabel.uppercased() : "SIGNED OUT")
                    .font(.system(size: 9, weight: .heavy)).lineLimit(1)
                    .padding(.horizontal, 6).padding(.vertical, 1.5)
                    .background(Capsule().fill(i.loggedIn ? Color.purple : Color.orange))
                if i.loggedIn {
                    Text(i.name.isEmpty ? i.email : i.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                }
                if i.loggedIn, expiresSoon, let d = i.loginExpiresAt {
                    Text("login → " + d.formatted(.dateTime.day().month(.abbreviated))).font(.caption2).foregroundStyle(.orange)
                }
            }
            .help([i.email, model.account.listPrice ?? "",
                   i.loginExpiresAt.map { "Login valid until \($0.formatted(date: .long, time: .shortened))" } ?? "",
                   "Right-click › Account for billing, sign out and switching account."].filter { !$0.isEmpty }.joined(separator: "\n"))
        }
    }

    // MARK: Plan usage

    @ViewBuilder private var session: some View {
        let live = model.plan.session.flatMap { $0.hasReset ? nil : $0 }
        small("This session")
        if let live {
            limit(live, title: "This session")
            countdown(to: live.resetsAt)
            small(live.resetsAt.formatted(.dateTime.weekday(.abbreviated).hour().minute()))
        } else if let e = SessionEstimate(model.usage, now: now) {
            let gone = min(1, max(0, now.timeIntervalSince(e.start) / (5 * 3600)))
            VStack(spacing: 3) {
                big(Fmt.tokens(e.tokens))
                UsageBarPace(used: gone, marker: gone, tint: .teal, showMarker: false, title: "This session").frame(height: 6)
                countdown(to: e.end, prefix: "≈")
                small("ends \(e.end.formatted(date: .omitted, time: .shortened))")
            }
            .help("Your plan reports no 5-hour limit: this is the current 5-hour window, estimated from your activity. "
                  + "Value: tokens used in it (\(e.calls) calls). Bar: time gone.")
        } else {
            big("—")
            small("no activity")
        }
    }

    @ViewBuilder private var week: some View {
        small("This week")
        if let w = model.plan.week, !w.hasReset {
            limit(w, title: "This week")
            countdown(to: w.resetsAt)
            small(w.resetsAt.formatted(.dateTime.weekday(.abbreviated).hour().minute()))
                .help("Resets \(w.resetsAt.formatted(date: .complete, time: .shortened))")
            if showDays, let f = model.plan.weekForecast(usage: model.usage, now: now) { days(f, week: w) }
        } else {
            big("—")
            small("after a reply")
        }
    }

    private func limit(_ w: LimitWindow, title: String) -> some View {
        VStack(spacing: 3) {
            big("\(Int(w.usedPercent.rounded()))%")
            UsageBarPace(used: w.usedPercent / 100, marker: w.elapsedFraction, tint: .usageTint(w.usedPercent), title: title)
                .frame(height: 6)
            small(w.pace).padding(.top, 2)
        }
        .help("\(Int(w.usedPercent.rounded()))% used, \(Int(w.elapsedFraction * 100))% of the time gone (tick).")
    }

    private func days(_ f: WeekForecast, week: LimitWindow) -> some View {
        let cal = Calendar.current
        let known = Dictionary(f.days.map { (cal.startOfDay(for: $0.day), $0) }, uniquingKeysWith: { a, _ in a })
        let maxP = max(5, f.days.compactMap(\.percent).max() ?? 0)
        let today = cal.startOfDay(for: now)
        return HStack(alignment: .bottom, spacing: 2) {
            ForEach(week.calendarDays, id: \.self) { d in
                let share = known[d], p = share?.percent ?? 0, isToday = d == today
                VStack(spacing: 1) {
                    ZStack(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: 1.5).fill(.white.opacity(0.08)).frame(height: 18)
                        if share != nil {
                            RoundedRectangle(cornerRadius: 1.5).fill(Color.accentColor.opacity(isToday ? 1 : 0.55))
                                .frame(height: max(2, 18 * p / maxP))
                        }
                    }
                    .overlay(RoundedRectangle(cornerRadius: 1.5).strokeBorder(isToday ? Color.white.opacity(0.9) : .clear, lineWidth: 1))
                    Text(d.formatted(.dateTime.weekday(.abbreviated)).prefix(2))
                        .font(.system(size: 7.5, weight: isToday ? .bold : .regular))
                        .foregroundStyle(.white.opacity(isToday ? 1 : 0.65)).fixedSize()
                }
                .frame(maxWidth: .infinity)
                .help(d.formatted(.dateTime.weekday(.wide).day().month())
                      + (share == nil ? "" : ": \(share!.estimated ? "≈" : "")\(Int(p.rounded()))% of the week"))
            }
        }
        .padding(.top, 4)
    }

    // MARK: Work and tokens

    @ViewBuilder private var activity: some View {
        let st = model.usage.stats(project: nil)
        VStack(spacing: 3) {
            small("Claude today")
            row("Worked", Fmt.duration(st.workedToday))
            row("Waited", Fmt.duration(st.waitedToday))
        }
        .help("Every Claude Code session today: time spent on turns, and time waiting for your next prompt.")
    }

    @ViewBuilder private var tokens: some View {
        let st = model.usage.stats(project: nil)
        small("Tokens")
        row("Today", Fmt.tokens(st.today.tokens))
        row("5 h", Fmt.tokens(st.last5h.tokens))
        row("7 days", Fmt.tokens(st.last7d.tokens))
        row("30 days", Fmt.tokens(st.last30d.tokens))
        row("Output", Fmt.tokens(st.today.output)).help("Output tokens today; \(Fmt.percent(st.today.cacheHitRate)) of the input came from the cache")
        row("Sessions", "\(st.sessions.count)")
        row("Compacted", "\(st.compactions7d)").help("Compactions in the last 7 days")
        row("Errors", "\(st.errors7d)", alert: st.errors7d > 0).help("API errors in the last 7 days, \(st.errorsToday.count) today")
    }

    private var top: some View {
        let shares = model.usage.topShares(since: now.addingTimeInterval(-7 * 86400))
        return VStack(spacing: 3) {
            small("Top, 7 days")
            if shares.models.isEmpty && shares.projects.isEmpty { small("no tokens yet") }
            ForEach(shares.models.prefix(2)) { row($0.name, usageShare($0.value, of: shares.total)) }
            Spacer().frame(height: 2)
            ForEach(shares.projects.prefix(2)) { row($0.name, usageShare($0.value, of: shares.total)) }
        }
        .help(UsageBarTop.help(shares))
    }
}

/// On its own: `model.system` changes every 3 s and shouldn't redraw the other sections.
private struct UsageBarSlimSystem: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let sys = model.system
        HStack(spacing: 0) {
            ring(sys.cpuFraction, "CPU", help: "\(sys.cores) cores, load \(String(format: "%.1f", sys.load1))")
            Spacer(minLength: 0)
            ring(sys.memoryFraction, "RAM", help: "\(Fmt.bytes(sys.usedMemory)) used of \(Fmt.bytes(sys.physicalMemory))")
            if sys.diskTotal > 0 {
                Spacer(minLength: 0)
                ring(sys.diskFraction, "Disk", help: "\(Fmt.diskBytes(sys.diskFree)) available of \(Fmt.diskBytes(sys.diskTotal))")
            }
        }
        .padding(.horizontal, sys.diskTotal > 0 ? 0 : 12)
    }

    private func ring(_ fraction: Double, _ label: String, help: String) -> some View {
        UsageBarRing(fraction: fraction, label: label, size: 26).help("\(label): \(help)")
    }
}
