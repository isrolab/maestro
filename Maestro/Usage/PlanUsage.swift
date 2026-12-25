import Foundation

/// One subscription limit window, as Claude Code reports it to its status line.
struct LimitWindow: Codable, Equatable {
    var usedPercent: Double
    var resetsAt: Date
    /// Window length, used to place the "now" marker on the bar.
    var length: TimeInterval

    var hasReset: Bool { Date() >= resetsAt }
    var start: Date { resetsAt.addingTimeInterval(-length) }
    /// How far through the window we are, 0…1.
    var elapsedFraction: Double {
        min(1, max(0, Date().timeIntervalSince(start) / length))
    }
}

/// Your Claude plan usage (Pro / Max / Ultra): the same figures as claude.ai › Settings › Usage.
/// Comes from the `rate_limits` data Claude Code passes to the status line of each instance.
@MainActor @Observable
final class PlanUsage {
    private(set) var session: LimitWindow?   // 5-hour window
    private(set) var week: LimitWindow?      // 7-day window
    private(set) var updatedAt: Date?
    @ObservationIgnored let history: PlanHistory
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var forecastCache: (key: String, value: WeekForecast?)?

    private struct Stored: Codable { var session: LimitWindow?; var week: LimitWindow?; var updatedAt: Date? }

    /// `defaults` and `history` are replaced in tests, so they never touch the app's own data.
    init(defaults: UserDefaults = .standard, history: PlanHistory = PlanHistory()) {
        self.defaults = defaults
        self.history = history
        if let data = defaults.data(forKey: "planUsage"),
           let s = try? JSONDecoder().decode(Stored.self, from: data) {
            session = s.session; week = s.week; updatedAt = s.updatedAt
        }
    }

    var hasData: Bool { session != nil || week != nil }

    /// Reads one status line payload. Returns true if it carried rate-limit data.
    @discardableResult
    func ingest(statusJSON obj: [String: Any], at time: Date) -> Bool {
        guard let limits = obj["rate_limits"] as? [String: Any] else { return false }
        if let updatedAt, time < updatedAt { return true }   // an older payload from another instance
        func window(_ key: String, length: TimeInterval) -> LimitWindow? {
            guard let w = limits[key] as? [String: Any],
                  let pct = (w["used_percentage"] as? NSNumber)?.doubleValue,
                  let reset = (w["resets_at"] as? NSNumber)?.doubleValue else { return nil }
            return LimitWindow(usedPercent: pct, resetsAt: Date(timeIntervalSince1970: reset), length: length)
        }
        let s = window("five_hour", length: 5 * 3600)
        let w = window("seven_day", length: 7 * 86400)
        guard s != nil || w != nil else { return false }
        session = Self.newer(s, than: session)
        week = Self.newer(w, than: week)
        updatedAt = time
        if let week { history.add(week: week, at: time) }
        if let data = try? JSONEncoder().encode(Stored(session: session, week: week, updatedAt: updatedAt)) {
            defaults.set(data, forKey: "planUsage")
        }
        return true
    }

    /// Within one window (same reset time) usage only goes up. An idle session keeps sending the % it last got
    /// from the server, so a lower figure for the same window is stale: keep the higher one. A session idle since
    /// before the last reset sends the previous window (an earlier reset time): never go back to it.
    static func newer(_ new: LimitWindow?, than old: LimitWindow?) -> LimitWindow? {
        guard let new else { return old }
        guard let old else { return new }
        let shift = new.resetsAt.timeIntervalSince(old.resetsAt)
        if shift < -120 { return old }                                     // an older window
        if abs(shift) < 120, new.usedPercent < old.usedPercent { return old }  // a stale reading of this window
        return new
    }

    /// The week's forecast, computed once per minute and per transcript scan that read something new
    /// (the bar and the iPhone export both ask for it).
    func weekForecast(usage: UsageStore, now: Date = Date()) -> WeekForecast? {
        guard let week, !week.hasReset else { return nil }
        let key = "\(usage.version)|\(Int(now.timeIntervalSince1970 / 60))|\(week.resetsAt.timeIntervalSince1970)|\(week.usedPercent)|\(history.samples.count)"
        if let c = forecastCache, c.key == key { return c.value }
        let f = history.forecast(for: week, now: now, tokens: { usage.tokens(from: $0, to: $1) })
        forecastCache = (key, f)
        return f
    }
}
