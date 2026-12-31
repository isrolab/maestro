import Foundation

// What the usage bar's three forms (UsageBar, UsageBarSlim, UsageBarCompact) say in the same words and work out in the same
// way. Only the drawing is their own: written three times, these had drifted apart.

/// One of the days of the plan's week, drawn as a small bar.
struct WeekDay: Identifiable, Equatable {
    var day: Date
    /// Share of the week's limit used that day; nil for a day still to come.
    var percent: Double?
    var estimated = false
    var isToday = false
    /// 0…1, against the busiest day (5% at least, so that a quiet week doesn't look full).
    var height = 0.0

    var id: Date { day }
    var label: String { percent.map { "\(estimated ? "≈" : "")\(Int($0.rounded()))%" } ?? " " }
    var name: Substring { day.formatted(.dateTime.weekday(.abbreviated)).prefix(2) }
    var help: String { day.formatted(.dateTime.weekday(.wide).day().month()) + (percent == nil ? "" : ": \(label) of the week") }

    /// Every day of the window, from the one it started to the one it resets (8 days, e.g. Fri … Fri).
    static func all(_ shares: [WeekForecast.DayShare], from start: Date, through end: Date, now: Date, calendar: Calendar = .current) -> [WeekDay] {
        let known = Dictionary(shares.map { (calendar.startOfDay(for: $0.day), $0) }, uniquingKeysWith: { a, _ in a })
        let most = max(5, shares.compactMap(\.percent).max() ?? 0)
        return calendar.days(from: start, through: end).map { d in
            let share = known[d], percent = share?.percent
            return WeekDay(day: d, percent: percent, estimated: share?.estimated ?? false,
                           isToday: calendar.isDate(d, inSameDayAs: now), height: (percent ?? 0) / most)
        }
    }

    static func all(_ f: WeekForecast, week: LimitWindow, now: Date) -> [WeekDay] { all(f.days, from: week.start, through: week.resetsAt, now: now) }
}

extension LimitWindow {
    /// `name`: "5-hour session", "Week".
    func help(_ name: String) -> String {
        "\(name): \(Int(usedPercent.rounded()))% of the limit used, \(Int(elapsedFraction * 100))% of the time gone (the tick): \(pace). "
            + "Resets \(resetsAt.formatted(date: .complete, time: .shortened))."
    }
}

extension SessionEstimate {
    func gone(at now: Date) -> Double { min(1, max(0, now.timeIntervalSince(start) / end.timeIntervalSince(start))) }

    var help: String {
        "Your plan reports no 5-hour limit: this is the current 5-hour window, estimated from your activity. It started at "
            + "\(start.formatted(date: .omitted, time: .shortened)) (first message after a 5-hour gap, or 5 hours after the previous window "
            + "started). Value: tokens used in it (\(calls) calls). Bar: time gone."
    }

    static let noneHelp = "No Claude Code activity in the last 5 hours: a new session starts with your next message."
}

extension ClaudeAccount.Info {
    /// The login ends within 3 days: worth saying in the bar.
    func loginEndsSoon(at now: Date) -> Date? { loginExpiresAt.flatMap { $0.timeIntervalSince(now) < 3 * 86400 ? $0 : nil } }
}

extension UsageStats {
    static let activityHelp = "From every Claude Code session's transcript today: time spent on turns, and time between a reply and your next prompt in the same session."

    var errorsHelp: String { "API errors in the last 7 days, \(errorsToday.count) today" }
}

extension SystemMonitor {
    var cpuHelp: String { String(format: "CPU: %.0f%% busy, load %.1f on %d cores.", cpuFraction * 100, load1, cores) }
    var ramHelp: String {
        "RAM: \(Fmt.bytes(usedMemory)) used of \(Fmt.bytes(physicalMemory)), \(Fmt.bytes(physicalMemory - min(usedMemory, physicalMemory))) free."
    }
    var diskHelp: String {
        "Startup disk: \(Fmt.diskBytes(diskTotal - min(diskFree, diskTotal))) used of \(Fmt.diskBytes(diskTotal)), "
            + "\(Fmt.diskBytes(diskFree)) available (purgeable space counts as available, as in Finder)."
    }
}
