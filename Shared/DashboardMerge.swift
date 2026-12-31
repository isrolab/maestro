import Foundation

extension DashboardSnapshot {
    /// The file as it counts at `now`: a Mac asleep since Friday has nothing for "Today" on Monday. Figures whose whole
    /// period is over become zero; the rest stay as they were written.
    func current(at now: Date, calendar: Calendar = .current) -> DashboardSnapshot {
        var s = self
        // The Mac's day, not the phone's.
        let calendar = macCalendar(calendar)
        let age = now.timeIntervalSince(generatedAt)
        if !calendar.isDate(generatedAt, inSameDayAs: now) {
            s.today = .zero
            s.workedToday = 0; s.waitedToday = 0
            s.outputToday = 0; s.cacheHitToday = 0
            s.errorsToday = 0
        }
        if age >= 5 * 3600 { s.last5h = .zero }
        if age >= 86400 { s.activeSessions24h = 0 }
        if age >= 7 * 86400 {
            s.last7d = .zero
            s.compactions7d = 0; s.errors7d = 0
            if topPeriod != nil { s.topModels = []; s.topProjects = [] }      // nil: 30 days
        }
        if age >= 30 * 86400 {
            s.last30d = .zero
            s.sessions = 0
            s.topModels = []; s.topProjects = []
        }
        return s
    }

    private func macCalendar(_ calendar: Calendar) -> Calendar {
        var c = calendar
        if let zone = timeZone.flatMap(TimeZone.init(identifier:)) { c.timeZone = zone }
        return c
    }

    /// Its days as dates of `calendar`: the phone may be in another time zone than the Mac, and the Macs than each other.
    func withDays(in calendar: Calendar = .current) -> DashboardSnapshot {
        guard timeZone != nil else { return self }
        let mac = macCalendar(calendar)
        var s = self
        s.weekDays = weekDays.map { .init(day: calendar.sameDate(as: $0.day, in: mac), percent: $0.percent, estimated: $0.estimated) }
        s.tokensPerDay = tokensPerDay.map { .init(day: calendar.sameDate(as: $0.day, in: mac), tokens: $0.tokens) }
        return s
    }

    /// Written within the last 3 minutes (a Mac writes every minute): the Mac is awake and Maestro runs.
    func isLive(at now: Date) -> Bool { now.timeIntervalSince(generatedAt) < 180 }
}

/// The figures of several computers' files merged into one dashboard (iPhone / iPad app). Pure, so the Mac's tests
/// cover it.
extension Array where Element == DashboardSnapshot {
    /// One file per Mac, the last written: a renamed Mac's earlier file may still be there.
    var onePerMac: [DashboardSnapshot] {
        var seen = Set<String>()
        return sorted { $0.generatedAt > $1.generatedAt }.filter { seen.insert($0.key).inserted }
    }

    /// The account of the file written last, one that is signed in first.
    var account: DashboardSnapshot.Account? {
        let known = sorted { $0.generatedAt > $1.generatedAt }.compactMap(\.account)
        return known.first(where: \.signedIn) ?? known.first
    }

    /// Plan usage comes from the account, not from a Mac: the best reading of the week among the Macs signed in to it.
    var planSource: DashboardSnapshot? { best(\.week) ?? sameAccount.filter { $0.planUpdatedAt != nil }.max { $0.planUpdatedAt! < $1.planUpdatedAt! } ?? first }

    /// The plan's 5-hour limit, which another Mac may know better than `planSource`.
    var session: DashboardSnapshot.Limit? { best(\.session)?.session }

    private var sameAccount: [DashboardSnapshot] {
        guard let email = account?.email.lowercased(), !email.isEmpty else { return self }
        return filter { $0.account == nil || $0.account?.email.lowercased() == email }
    }

    /// The time of a reading says little: idle sessions send the figures they last got again and again. The later window
    /// wins; within one, usage only goes up, so the higher figure is the newer (as `PlanUsage.newer` on the Mac).
    private func best(_ limit: KeyPath<DashboardSnapshot, DashboardSnapshot.Limit?>) -> DashboardSnapshot? {
        sameAccount.filter { $0[keyPath: limit] != nil }.reduce(nil) { best, s in
            guard let best, let a = best[keyPath: limit], let b = s[keyPath: limit] else { return s }
            let later = b.resetsAt.timeIntervalSince(a.resetsAt)
            if abs(later) > 120 { return later > 0 ? s : best }
            if a.usedPercent != b.usedPercent { return b.usedPercent > a.usedPercent ? s : best }
            return (s.planUpdatedAt ?? .distantPast) > (best.planUpdatedAt ?? .distantPast) ? s : best
        }
    }

    func sum(_ key: KeyPath<DashboardSnapshot, DashboardSnapshot.Tokens>) -> DashboardSnapshot.Tokens {
        reduce(.zero) { .init(tokens: $0.tokens + $1[keyPath: key].tokens, calls: $0.calls + $1[keyPath: key].calls) }
    }

    func sum<T: AdditiveArithmetic>(_ key: KeyPath<DashboardSnapshot, T>) -> T {
        reduce(.zero) { $0 + $1[keyPath: key] }
    }

    /// Tokens of the same model or project added up over the computers, largest first, the top `n`
    /// (ties by name, so the order doesn't change between reads).
    func merged(_ key: KeyPath<DashboardSnapshot, [DashboardSnapshot.Named]>, top n: Int = 5) -> [DashboardSnapshot.Named] {
        var d: [String: Double] = [:]
        for s in self { for x in s[keyPath: key] { d[x.name, default: 0] += x.tokens } }
        return d.map { DashboardSnapshot.Named(name: $0.key, tokens: $0.value) }
            .sorted { $0.tokens != $1.tokens ? $0.tokens > $1.tokens : $0.name < $1.name }
            .prefix(n).map { $0 }
    }

    /// Period of the top models and projects (files of older Mac versions: 30 days).
    var topPeriod: String { first?.topPeriod ?? "30 days" }

    var tokensPerDay: [DashboardSnapshot.DayTokens] {
        var d: [Date: Int] = [:]
        for s in self { for x in s.tokensPerDay { d[x.day, default: 0] += x.tokens } }
        return d.map { DashboardSnapshot.DayTokens(day: $0.key, tokens: $0.value) }.sorted { $0.day < $1.day }
    }

    /// The current 5-hour window, estimated: the earliest window still open on any computer, with the
    /// tokens of every computer's open window.
    func sessionEstimate(now: Date = Date()) -> DashboardSnapshot.SessionEstimate? {
        let open = compactMap(\.sessionEstimate).filter { $0.end > now }
        guard let first = open.min(by: { $0.start < $1.start }) else { return nil }
        return .init(start: first.start, end: first.end, tokens: open.reduce(0) { $0 + $1.tokens },
                     calls: open.reduce(0) { $0 + $1.calls })
    }
}
