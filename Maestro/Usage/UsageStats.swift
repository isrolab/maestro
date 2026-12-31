import Foundation

/// Model families, in the fixed order that sets their chart colors.
enum ModelFamily: String, CaseIterable, Identifiable {
    case opus = "Opus", sonnet = "Sonnet", haiku = "Haiku", fable = "Fable", mythos = "Mythos", other = "Other"
    var id: String { rawValue }
    init(model: String) {
        let m = model.lowercased()
        self = ModelFamily.allCases.first { $0 != .other && m.contains($0.rawValue.lowercased()) } ?? .other
    }
}

struct DailyPoint: Identifiable {
    var day: Date
    var family: ModelFamily
    var tokens: Int
    var id: String { "\(day.timeIntervalSince1970)-\(family.rawValue)" }
}

struct HourPoint: Identifiable {
    var hour: Date
    var tokens: Int
    var id: Date { hour }
}

struct NamedValue: Identifiable {
    var name: String
    var value: Double
    var count: Int = 0
    /// Unique key (full path, model id); two projects or models can share a display name.
    var key: String = ""
    var id: String { key.isEmpty ? name : key }
}

struct HeatCell: Identifiable {
    var weekday: Int      // 0 = Monday … 6 = Sunday
    var hour: Int
    var tokens: Int
    var limitHits: Int
    var id: Int { weekday * 24 + hour }
    static let weekdayNames = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
}

struct TurnStats: Identifiable {
    var project: String
    var count: Int
    var average: Double
    var median: Double
    var longest: Double
    var id: String { project }
}

struct UsageStats {
    var today = UsageTotals()
    var last5h = UsageTotals()
    var last7d = UsageTotals()
    var last30d = UsageTotals()
    var daily: [DailyPoint] = []
    var hourly: [HourPoint] = []
    var byProject: [NamedValue] = []
    var byModel: [NamedValue] = []
    var tools7d: [NamedValue] = []
    var editedFiles7d = 0
    var sessions: [SessionInfo] = []
    var familiesPresent: [ModelFamily] = []
    /// Tokens by weekday and hour, last 7 days, plus plan-limit errors in each slot.
    var heat: [HeatCell] = []
    var turnsToday = TurnStats(project: "", count: 0, average: 0, median: 0, longest: 0)
    var turns7d = TurnStats(project: "", count: 0, average: 0, median: 0, longest: 0)
    /// Per project, last 7 days, slowest first.
    var turnsByProject: [TurnStats] = []
    /// Today, every session (from the transcripts): time Claude spent on turns, and time between the end
    /// of a turn and your next prompt in the same session.
    var workedToday: Double = 0
    var waitedToday: Double = 0
    var errorsToday: [APIErrorRecord] = []
    var errors7d = 0
    var compactions7d = 0
    /// Start of the current 5-hour window, estimated: the first message after a gap of 5 h or more; with no such
    /// gap, a new window starts at the first message 5 h or more after the previous window's start.
    var windowStart: Date?
}

/// A folder counts for the highest folder above it where you started sessions: work in
/// acme-shop/web/services/api/src counts for acme-shop when acme-shop itself is a project.
struct ProjectRoots {
    private let roots: Set<String>
    private var cache: [String: String] = [:]

    init(_ snap: UsageSnapshot) { roots = Set(snap.sessions.values.map(\.project)) }

    mutating func root(_ path: String) -> String {
        if let r = cache[path] { return r }
        var best = path
        var dir = path
        while true {
            let parent = (dir as NSString).deletingLastPathComponent
            if parent == dir || parent.isEmpty || parent == "/" { break }
            if roots.contains(parent), parent != NSHomeDirectory() { best = parent }
            dir = parent
        }
        cache[path] = best
        return best
    }
}

/// Tokens by model and by project over a period, for the usage bar's "this week" shares.
struct TopShares {
    var models: [NamedValue] = []
    var projects: [NamedValue] = []
    var total = 0
}

/// A record belongs to a project when it was made in the project's folder or in one of its subfolders
/// (sessions started in acme-shop/web/services/api count for acme-shop). nil = every project.
func inProject(_ path: String, _ project: String?) -> Bool {
    guard let project else { return true }
    return ProjectPath.contains(project, path)
}

extension UsageStore {
    /// Tokens by model and by project since `since` (all projects), sorted, with the period's total.
    /// Cached like `stats`, by the start's minute: the usage bar asks at every size it tries (`ViewThatFits`), with a start
    /// that moves with the clock, and adding up a week of records each time took a quarter of the main thread.
    func topShares(since: Date) -> TopShares {
        let stamp = "\(version)|\(Int(Date().timeIntervalSince1970 / 60))"
        let key = "\(stamp)|\(Int(since.timeIntervalSince1970 / 60))"
        if let c = topSharesCache[key] { return c }
        var roots = ProjectRoots(snapshot)
        var ids: [String: Int] = [:], projects: [String: Int] = [:]
        var total = 0
        for r in snapshot.records[firstIndex(since: since)...] {
            total += r.tokens
            ids[r.model, default: 0] += r.tokens
            projects[roots.root(r.project), default: 0] += r.tokens
        }
        // The names once per model, not per record; several ids can have the same name (dated ones).
        var models: [String: Int] = [:]
        for (id, tokens) in ids { models[ModelNames.display(id), default: 0] += tokens }
        var t = TopShares(total: total)
        t.models = models.map { NamedValue(name: $0.key, value: Double($0.value), count: $0.value) }
            .sorted { $0.value > $1.value }
        t.projects = projects.map { NamedValue(name: ($0.key as NSString).lastPathComponent, value: Double($0.value),
                                               count: $0.value, key: $0.key) }
            .sorted { $0.value > $1.value }
        topSharesCache = topSharesCache.filter { $0.key.hasPrefix(stamp + "|") }
        topSharesCache[key] = t
        return t
    }

    func stats(project: String?) -> UsageStats {
        // One entry per project (the bar, each panel and the Activity panel ask for different ones),
        // recomputed when new transcript lines arrive or the minute changes.
        let stamp = "\(version)|\(Int(Date().timeIntervalSince1970 / 60))"
        let key = "\(stamp)|\(project ?? "*")"
        if let c = statsCache[key] { return c }
        let s = Self.compute(snapshot, project: project)
        statsCache = statsCache.filter { $0.key.hasPrefix(stamp + "|") }
        statsCache[key] = s
        return s
    }

    /// Start of the current 5-hour window from message times (any order): the first message after a gap of 5 h or
    /// more, or the first one 5 h or more after the previous window started. nil when that window has ended.
    nonisolated static func windowStart(messages: [Date], now: Date) -> Date? {
        let times = messages.sorted()
        var start: Date?
        for (i, t) in times.enumerated() {
            if let s = start, t.timeIntervalSince(s) < 5 * 3600, i > 0, t.timeIntervalSince(times[i - 1]) < 5 * 3600 { continue }
            start = t
        }
        guard let s = start, now.timeIntervalSince(s) < 5 * 3600 else { return nil }
        return s
    }

    nonisolated static func compute(_ snap: UsageSnapshot, project: String?, now: Date = Date()) -> UsageStats {
        var st = UsageStats()
        let cal = Calendar.current
        let startToday = cal.startOfDay(for: now)
        let t5h = now.addingTimeInterval(-5 * 3600)
        let t7d = now.addingTimeInterval(-7 * 86400)
        let start30 = cal.date(byAdding: .day, value: -29, to: startToday)!
        var daily: [Date: [ModelFamily: Int]] = [:]
        var hourly: [Date: Int] = [:]
        var byProject: [String: Int] = [:]
        var byModel: [String: Int] = [:]
        var displayNames: [String: String] = [:]
        var families = Set<ModelFamily>()
        var recentTimes: [Date] = []
        var roots = ProjectRoots(snap)
        func projectRoot(_ path: String) -> String { roots.root(path) }

        // Records are sorted by time: start at 30 days ago.
        var lo = 0, hi = snap.records.count
        while lo < hi { let mid = (lo + hi) / 2; if snap.records[mid].time < start30 { lo = mid + 1 } else { hi = mid } }
        for r in snap.records[lo...] {
            if !inProject(r.project, project) { continue }
            do {
                st.last30d.add(r)
                let day = cal.startOfDay(for: r.time)
                let fam = ModelFamily(model: r.model)
                families.insert(fam)
                daily[day, default: [:]][fam, default: 0] += r.tokens
                byProject[projectRoot(r.project), default: 0] += r.tokens
                // By display name: "claude-sonnet-4-5" and "claude-sonnet-4-5-20250929" are the same model.
                let model = displayNames[r.model] ?? { let d = ModelNames.display(r.model); displayNames[r.model] = d; return d }()
                byModel[model, default: 0] += r.tokens
            }
            if r.time >= t7d { st.last7d.add(r) }
            if r.time >= startToday {
                st.today.add(r)
                let h = cal.dateInterval(of: .hour, for: r.time)!.start
                hourly[h, default: 0] += r.tokens
            }
            // Two days back, so a long stretch without a 5-hour gap chains from its real start.
            if r.time >= now.addingTimeInterval(-48 * 3600) { recentTimes.append(r.time) }
            if r.time >= t5h { st.last5h.add(r) }
        }

        // Current 5h window: starts at the first message that follows a gap of 5h or more, or that comes 5h or
        // more after the previous window started.
        st.windowStart = windowStart(messages: recentTimes, now: now)

        st.familiesPresent = ModelFamily.allCases.filter { families.contains($0) }
        for dayOffset in 0..<30 {
            let day = cal.startOfDay(for: cal.date(byAdding: .day, value: dayOffset, to: start30)!)
            for fam in st.familiesPresent {
                st.daily.append(DailyPoint(day: day, family: fam, tokens: daily[day]?[fam] ?? 0))
            }
        }
        // Hour by hour from midnight: on a daylight saving day there are 23 or 25 of them.
        var hour = startToday
        while hour <= now {
            st.hourly.append(HourPoint(hour: hour, tokens: hourly[hour] ?? 0))
            guard let next = cal.date(byAdding: .hour, value: 1, to: hour), next > hour else { break }
            hour = next
        }
        st.byProject = byProject.map { NamedValue(name: ($0.key as NSString).lastPathComponent, value: Double($0.value), count: $0.value, key: $0.key) }
            .sorted { $0.value > $1.value }
        st.byModel = byModel.map { NamedValue(name: $0.key, value: Double($0.value), count: $0.value) }
            .sorted { $0.value > $1.value }

        var tools: [String: Int] = [:]
        var edited = Set<String>()
        for t in snap.tools where t.time >= t7d {
            if !inProject(t.project, project) { continue }
            tools[t.name, default: 0] += 1
            if let f = t.file, ClaudeTools.edit.contains(t.name) { edited.insert(f) }
        }
        st.tools7d = tools.map { NamedValue(name: $0.key, value: Double($0.value), count: $0.value) }.sorted { $0.value > $1.value }
        st.editedFiles7d = edited.count
        // Heatmap: today and the 6 days before, so each row is one day (whole days: 7 × 24 h would mix two of them in today's row).
        let start7 = cal.date(byAdding: .day, value: -6, to: startToday)!
        var heat = [[Int]](repeating: [Int](repeating: 0, count: 24), count: 7)
        var hits = [[Int]](repeating: [Int](repeating: 0, count: 24), count: 7)
        func slot(_ d: Date) -> (Int, Int) {
            ((cal.component(.weekday, from: d) + 5) % 7, cal.component(.hour, from: d))
        }
        for r in snap.records[lo...] where r.time >= start7 {
            if !inProject(r.project, project) { continue }
            let (w, h) = slot(r.time)
            heat[w][h] += r.tokens
        }
        for e in snap.errors where e.time >= start7 && e.isLimit {
            if !inProject(e.project, project) { continue }
            let (w, h) = slot(e.time)
            hits[w][h] += 1
        }
        for w in 0..<7 { for h in 0..<24 { st.heat.append(HeatCell(weekday: w, hour: h, tokens: heat[w][h], limitHits: hits[w][h])) } }

        // Turn lengths.
        func turnStats(_ name: String, _ xs: [Double]) -> TurnStats {
            let sorted = xs.sorted()
            return TurnStats(project: name, count: xs.count,
                             average: xs.isEmpty ? 0 : xs.reduce(0, +) / Double(xs.count),
                             median: sorted.isEmpty ? 0 : sorted[sorted.count / 2],
                             longest: sorted.last ?? 0)
        }
        let turns7d = snap.turns.filter { $0.time >= t7d && inProject($0.project, project) }
        st.turns7d = turnStats("", turns7d.map(\.seconds))
        st.turnsToday = turnStats("", turns7d.filter { $0.time >= startToday }.map(\.seconds))
        // A turn record is written when the turn ends: it covers [time - seconds, time].
        for (_, turns) in Dictionary(grouping: turns7d.filter { $0.time >= startToday }, by: \.session) {
            var prevEnd: Date?
            for t in turns.sorted(by: { $0.time < $1.time }) {
                let start = t.time.addingTimeInterval(-t.seconds)
                st.workedToday += t.time.timeIntervalSince(max(start, startToday))
                if let prevEnd, start > prevEnd { st.waitedToday += start.timeIntervalSince(max(prevEnd, startToday)) }
                prevEnd = t.time
            }
        }
        st.turnsByProject = Dictionary(grouping: turns7d, by: { ($0.project as NSString).lastPathComponent })
            .map { turnStats($0.key, $0.value.map(\.seconds)) }
            .sorted { $0.average > $1.average }

        let errors7d = snap.errors.filter { $0.time >= t7d && inProject($0.project, project) }
        st.errors7d = errors7d.count
        st.errorsToday = errors7d.filter { $0.time >= startToday }.reversed()
        let comp7d = snap.compactions.filter { $0.time >= t7d && inProject($0.project, project) }
        st.compactions7d = comp7d.count

        st.sessions = snap.sessions.values.filter { inProject($0.project, project) }
            .sorted { $0.last > $1.last }
        return st
    }
}
