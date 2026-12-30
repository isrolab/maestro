import Foundation
import Testing
@testable import Maestro

/// Plan usage and weekly history, on a throwaway UserDefaults suite and an in-memory history.
@MainActor
struct PlanUsageTests {
    let now = Date(timeIntervalSince1970: 2_000_000_000)
    let suite = "maestro-tests-\(UUID().uuidString)"

    private func makePlan() -> (PlanUsage, UserDefaults) {
        let d = UserDefaults(suiteName: suite)!
        return (PlanUsage(defaults: d, history: PlanHistory(url: nil)), d)
    }

    private func payload(week: Double, resets: Date, session: Double? = nil) -> [String: Any] {
        var limits: [String: Any] = ["seven_day": ["used_percentage": week, "resets_at": resets.timeIntervalSince1970]]
        if let session {
            limits["five_hour"] = ["used_percentage": session, "resets_at": resets.timeIntervalSince1970 - 3600]
        }
        return ["rate_limits": limits]
    }

    private func window(_ pct: Double, _ reset: Date) -> LimitWindow {
        LimitWindow(usedPercent: pct, resetsAt: reset, length: 7 * 86400)
    }

    @Test func newerKeepsHigherReadingOfTheSameWindow() {
        let r = Date(timeIntervalSince1970: 2_000_000_000)
        #expect(PlanUsage.newer(window(2, r), than: window(8, r))?.usedPercent == 8)
        #expect(PlanUsage.newer(window(9, r.addingTimeInterval(60)), than: window(8, r))?.usedPercent == 9)
    }

    @Test func newerTakesTheNextWindowEvenWhenLower() {
        let r = Date(timeIntervalSince1970: 2_000_000_000)
        let next = window(1, r.addingTimeInterval(7 * 86400))
        #expect(PlanUsage.newer(next, than: window(80, r)) == next)
    }

    @Test func newerRefusesAnEarlierWindow() {
        let r = Date(timeIntervalSince1970: 2_000_000_000)
        let current = window(3, r)
        #expect(PlanUsage.newer(window(95, r.addingTimeInterval(-7 * 86400)), than: current) == current)
    }

    @Test func newerWithMissingValues() {
        let w = window(5, now)
        #expect(PlanUsage.newer(nil, than: w) == w)
        #expect(PlanUsage.newer(w, than: nil) == w)
        #expect(PlanUsage.newer(nil, than: nil) == nil)
    }

    @Test func ingestReadsRateLimitsAndSaves() {
        let (plan, d) = makePlan()
        defer { d.removePersistentDomain(forName: suite) }
        let reset = now.addingTimeInterval(3 * 86400)
        let t = now
        #expect(plan.ingest(statusJSON: payload(week: 40, resets: reset, session: 12), at: t))
        #expect(plan.week?.usedPercent == 40)
        #expect(plan.session?.usedPercent == 12)
        #expect(plan.updatedAt == t)
        #expect(d.data(forKey: "planUsage") != nil)
        // Saved figures come back in a new instance.
        let again = PlanUsage(defaults: d, history: PlanHistory(url: nil))
        #expect(again.week?.usedPercent == 40)
    }

    @Test func ingestIgnoresStaleAndOlderPayloads() {
        let (plan, d) = makePlan()
        defer { d.removePersistentDomain(forName: suite) }
        let reset = now.addingTimeInterval(3 * 86400)
        let t = now
        plan.ingest(statusJSON: payload(week: 40, resets: reset), at: t)
        // An idle session's lower figure for the same window.
        plan.ingest(statusJSON: payload(week: 30, resets: reset), at: t.addingTimeInterval(10))
        #expect(plan.week?.usedPercent == 40)
        // A payload older than the latest one.
        plan.ingest(statusJSON: payload(week: 60, resets: reset), at: t.addingTimeInterval(-100))
        #expect(plan.week?.usedPercent == 40)
        // No rate limits at all.
        #expect(!plan.ingest(statusJSON: ["model": "x"], at: t.addingTimeInterval(20)))
    }

    /// Account A: 90%, resets in 5 days. Account B: 3%, resets in 2 days, which looks like an older window.
    @Test func switchingAccountDropsTheOldFigures() {
        let (plan, d) = makePlan()
        defer { d.removePersistentDomain(forName: suite) }
        let a = now.addingTimeInterval(5 * 86400), b = now.addingTimeInterval(2 * 86400)
        plan.signedIn(as: "a")
        plan.ingest(statusJSON: payload(week: 88, resets: a, session: 50), at: now)
        plan.signedIn(as: "a")                                  // the same account: nothing changes
        plan.signedIn(as: "")                                   // signed out, or not known
        #expect(plan.week?.usedPercent == 88 && plan.session?.usedPercent == 50)
        plan.ingest(statusJSON: payload(week: 90, resets: a), at: now.addingTimeInterval(5))
        plan.signedIn(as: "b")
        #expect(plan.week == nil && plan.session == nil && plan.updatedAt == nil)
        // A's idle sessions keep sending what they last got.
        plan.ingest(statusJSON: payload(week: 90, resets: a), at: now.addingTimeInterval(10))
        #expect(plan.week == nil)
        plan.ingest(statusJSON: payload(week: 3, resets: b), at: now.addingTimeInterval(20))
        plan.ingest(statusJSON: payload(week: 85, resets: a), at: now.addingTimeInterval(30))
        #expect(plan.week?.usedPercent == 3)
        // After a relaunch too.
        let again = PlanUsage(defaults: d, history: PlanHistory(url: nil))
        again.ingest(statusJSON: payload(week: 90, resets: a), at: now.addingTimeInterval(40))
        #expect(again.week?.usedPercent == 3)
        // Back to A: its figures count again.
        again.signedIn(as: "a")
        again.ingest(statusJSON: payload(week: 90, resets: a), at: now.addingTimeInterval(50))
        #expect(again.week?.usedPercent == 90)
    }

    /// The account is checked every 10 minutes: the new one's figures may come first.
    @Test func newAccountsFiguresReadBeforeTheCheckAreNotRefused() {
        let (plan, d) = makePlan()
        defer { d.removePersistentDomain(forName: suite) }
        let a = now.addingTimeInterval(2 * 86400), b = now.addingTimeInterval(5 * 86400)
        plan.signedIn(as: "a")
        plan.ingest(statusJSON: payload(week: 90, resets: a), at: now)
        plan.signedIn(as: "a")
        plan.ingest(statusJSON: payload(week: 3, resets: b), at: now.addingTimeInterval(10))
        plan.signedIn(as: "b")
        plan.ingest(statusJSON: payload(week: 90, resets: a), at: now.addingTimeInterval(20))
        #expect(plan.week == nil)
        plan.ingest(statusJSON: payload(week: 3, resets: b), at: now.addingTimeInterval(30))
        #expect(plan.week?.usedPercent == 3)
    }

    /// Figures saved before the account was kept with them belong to the account found first.
    @Test func theFirstAccountKeepsTheSavedFigures() {
        let (plan, d) = makePlan()
        defer { d.removePersistentDomain(forName: suite) }
        plan.ingest(statusJSON: payload(week: 40, resets: now.addingTimeInterval(86400)), at: now)
        plan.signedIn(as: "a")
        #expect(plan.week?.usedPercent == 40)
    }

    @Test func accountIdentity() {
        var i = ClaudeAccount.Info()
        i.email = "Me@example.com"; i.organization = "Shop"
        #expect(i.identity.isEmpty)
        i.loggedIn = true
        #expect(i.identity == "me@example.com|Shop")
    }

    @Test func historyReadingsStartAtZeroAndNeverGoDown() {
        let h = PlanHistory(url: nil)
        let reset = now.addingTimeInterval(2 * 86400)
        let w = window(20, reset)
        let start = w.start
        h.add(week: window(10, reset), at: start.addingTimeInterval(3600))
        h.add(week: window(5, reset), at: start.addingTimeInterval(7200))     // stale
        h.add(week: window(20, reset), at: start.addingTimeInterval(10800))
        let rs = h.readings(in: w)
        #expect(rs.map(\.weekPercent) == [0, 10, 10, 20])
        #expect(rs.first?.time == start)
    }

    @Test func historyKeepsAnUnchangedReadingAtMostEvery30Minutes() {
        let h = PlanHistory(url: nil)
        let reset = now.addingTimeInterval(2 * 86400)
        let t = now.addingTimeInterval(-7200)
        h.add(week: window(10, reset), at: t)
        h.add(week: window(10, reset), at: t.addingTimeInterval(600))
        #expect(h.samples.count == 1)
        h.add(week: window(10, reset), at: t.addingTimeInterval(1900))
        #expect(h.samples.count == 2)
        h.add(week: window(11, reset), at: t)                                  // older than the last: dropped
        #expect(h.samples.count == 2)
    }

    @Test func forecastPaceAndDays() throws {
        let h = PlanHistory(url: nil)
        // Window started 2 days ago; 1% per hour since then.
        let reset = now.addingTimeInterval(5 * 86400)
        let start = reset.addingTimeInterval(-7 * 86400)
        for hours in stride(from: 4, through: 48, by: 4) {
            h.add(week: window(Double(hours), reset), at: start.addingTimeInterval(Double(hours) * 3600))
        }
        let f = try #require(h.forecast(for: window(48, reset), now: now, tokens: { a, b in b.timeIntervalSince(a) }))
        #expect(abs(f.ratePerHour - 1) < 0.01)
        #expect(f.recentRate)
        #expect(abs(f.projectedAtReset - (48 + 120)) < 1)
        #expect(f.runsOutAt != nil)
        let total = f.days.compactMap(\.percent).reduce(0, +)
        #expect(abs(total - 48) < 0.5)
        #expect(f.days.last?.isToday == true)
    }

    @Test func noForecastAfterTheReset() {
        let h = PlanHistory(url: nil)
        #expect(h.forecast(for: window(50, now.addingTimeInterval(-60)), now: now, tokens: { _, _ in 0 }) == nil)
    }
}
