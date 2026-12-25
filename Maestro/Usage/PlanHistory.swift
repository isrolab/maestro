import Foundation

/// One reading of the weekly limit.
struct PlanSample: Codable, Equatable {
    var time: Date
    var weekPercent: Double
    var weekResetsAt: Date
}

/// Where the weekly limit is heading.
struct WeekForecast {
    /// % per hour used recently (or since the window started).
    var ratePerHour: Double
    /// True if the rate comes from the last 24 h of readings, false if from the whole window.
    var recentRate: Bool
    /// Projected % at the reset, if the pace holds.
    var projectedAtReset: Double
    /// When 100% would be reached at this pace, if before the reset.
    var runsOutAt: Date?
    /// How much of the window each day used, oldest first.
    var days: [DayShare]

    struct DayShare: Identifiable {
        var day: Date
        var percent: Double?
        /// True when no reading was close to the day's start or end: split by tokens used.
        var estimated: Bool
        var isToday: Bool
        var id: Date { day }
    }
}

/// Readings of the weekly limit over time, kept 35 days, to forecast and to split the week by day.
@MainActor
final class PlanHistory {
    private(set) var samples: [PlanSample] = []
    /// Where the readings are kept; nil keeps them in memory only (tests).
    private let url: URL?

    nonisolated init(url: URL? = AppPaths.planHistory) {
        self.url = url
        if let url, let data = try? Data(contentsOf: url),
           let s = try? JSONDecoder().decode([PlanSample].self, from: data) { samples = s }
    }

    func add(week: LimitWindow, at time: Date) {
        let s = PlanSample(time: time, weekPercent: week.usedPercent, weekResetsAt: week.resetsAt)
        if let last = samples.last {
            // Keep a reading when the value changes, and otherwise at most every 30 minutes.
            let same = last.weekPercent == s.weekPercent && last.weekResetsAt == s.weekResetsAt
            if same && time.timeIntervalSince(last.time) < 1800 { return }
            if time < last.time { return }
        }
        samples.append(s)
        let cutoff = time.addingTimeInterval(-35 * 86400)
        samples.removeAll { $0.time < cutoff }
        if let url, let data = try? JSONEncoder().encode(samples) { try? data.write(to: url, options: .atomic) }
    }

    /// Readings in the given window, starting with 0% at its start (each window starts empty). Usage never goes
    /// down within a window, so each reading is at least the one before it: lower ones were stale figures from idle
    /// sessions (kept in the file by versions before 2026-12-25).
    func readings(in week: LimitWindow) -> [PlanSample] {
        var high = 0.0
        let inWindow = samples
            .filter { abs($0.weekResetsAt.timeIntervalSince(week.resetsAt)) < 120 && $0.time >= week.start }
            .map { s -> PlanSample in var s = s; high = max(high, s.weekPercent); s.weekPercent = high; return s }
        return [PlanSample(time: week.start, weekPercent: 0, weekResetsAt: week.resetsAt)] + inWindow
    }

    /// `tokens(a, b)`: tokens used between two dates, to split increases between days.
    func forecast(for week: LimitWindow, now: Date = Date(), tokens: (Date, Date) -> Double) -> WeekForecast? {
        guard !week.hasReset else { return nil }
        let rs = readings(in: week)
        let used = week.usedPercent
        let elapsedH = max(now.timeIntervalSince(week.start) / 3600, 0.25)
        let remainingH = max(week.resetsAt.timeIntervalSince(now) / 3600, 0)

        // Recent pace: change over the last 24 h, when readings span at least 3 h of it.
        var rate = used / elapsedH
        var recent = false
        let dayAgo = now.addingTimeInterval(-86400)
        if let first = rs.last(where: { $0.time <= dayAgo }) ?? rs.first(where: { $0.time >= dayAgo }),
           now.timeIntervalSince(first.time) >= 3 * 3600, first.time > week.start {
            rate = max(0, (used - first.weekPercent) / (now.timeIntervalSince(first.time) / 3600))
            recent = true
        }
        let projected = used + rate * remainingH
        var runsOut: Date?
        if projected >= 100, rate > 0 { runsOut = now.addingTimeInterval((100 - used) / rate * 3600) }

        // Per-day share. The value at each midnight is interpolated between the readings around it,
        // in proportion to the tokens used in between (exact when a reading is close to midnight).
        var points = rs
        points.append(PlanSample(time: now, weekPercent: used, weekResetsAt: week.resetsAt))
        func value(at t: Date) -> (Double, estimated: Bool) {
            guard let after = points.firstIndex(where: { $0.time >= t }) else { return (used, false) }
            if after == 0 { return (points[0].weekPercent, false) }
            let p1 = points[after - 1], p2 = points[after]
            if p1.weekPercent == p2.weekPercent { return (p1.weekPercent, false) }
            let exact = t.timeIntervalSince(p1.time) < 3600 || p2.time.timeIntervalSince(t) < 3600
            let total = tokens(p1.time, p2.time)
            let frac = total > 0 ? tokens(p1.time, t) / total : t.timeIntervalSince(p1.time) / p2.time.timeIntervalSince(p1.time)
            return (p1.weekPercent + (p2.weekPercent - p1.weekPercent) * frac, !exact)
        }
        let cal = Calendar.current
        var days: [WeekForecast.DayShare] = []
        var day = cal.startOfDay(for: week.start)
        let today = cal.startOfDay(for: now)
        while day <= today {
            let next = cal.date(byAdding: .day, value: 1, to: day)!
            let a = value(at: max(day, week.start)), b = value(at: min(next, now))
            days.append(.init(day: day, percent: max(0, b.0 - a.0), estimated: a.estimated || b.estimated,
                              isToday: cal.isDate(day, inSameDayAs: now)))
            day = next
        }
        return WeekForecast(ratePerHour: rate, recentRate: recent, projectedAtReset: projected, runsOutAt: runsOut, days: days)
    }
}
