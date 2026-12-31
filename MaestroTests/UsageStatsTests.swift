import Foundation
import Testing
@testable import Maestro

struct UsageStatsTests {
    let now = Date(timeIntervalSince1970: 2_000_000_000)
    func h(_ hours: Double) -> Date { now.addingTimeInterval(-hours * 3600) }

    @Test func windowStartsAfterAFiveHourGap() {
        let start = UsageStore.windowStart(messages: [h(20), h(19), h(3), h(2), h(1)], now: now)
        #expect(start == h(3))
    }

    @Test func windowChainsWithoutAGap() {
        // A message every hour for 12 hours: windows start at -12 h, -7 h, -2 h.
        let times = (0...12).map { h(Double($0)) }
        #expect(UsageStore.windowStart(messages: times, now: now) == h(2))
    }

    @Test func noWindowWhenTheLastOneEnded() {
        #expect(UsageStore.windowStart(messages: [h(8), h(7)], now: now) == nil)
        #expect(UsageStore.windowStart(messages: [], now: now) == nil)
    }

    @Test func windowIgnoresOrder() {
        #expect(UsageStore.windowStart(messages: [h(1), h(3), h(20)], now: now) == h(3))
    }

    @Test func inProjectIncludesSubfoldersOnly() {
        #expect(inProject("/a/b", "/a/b"))
        #expect(inProject("/a/b/c", "/a/b"))
        #expect(inProject("/a/b/c", "/a/b/"))
        #expect(!inProject("/a/bc", "/a/b"))
        #expect(!inProject("/a", "/a/b"))
        #expect(inProject("/anything", nil))
    }

    @Test func projectRootsRollUpToTheHighestStartingFolder() {
        var snap = UsageSnapshot()
        for (i, p) in ["/w/acme-shop", "/w/acme-shop/web/services/api", "/w/other/sub"].enumerated() {
            snap.sessions["s\(i)"] = SessionInfo(id: "s\(i)", project: p, first: now, last: now)
        }
        var roots = ProjectRoots(snap)
        #expect(roots.root("/w/acme-shop/web/services/api/src") == "/w/acme-shop")
        #expect(roots.root("/w/acme-shop") == "/w/acme-shop")
        #expect(roots.root("/w/other/sub") == "/w/other/sub")
        #expect(roots.root("/elsewhere/x") == "/elsewhere/x")
    }

    @Test func hourlyBucketsCoverToday() {
        let snap = UsageSnapshot()
        let st = UsageStore.compute(snap, project: nil, now: now)
        let cal = Calendar.current
        #expect(st.hourly.first?.hour == cal.startOfDay(for: now))
        #expect(st.hourly.last.map { $0.hour <= now && now.timeIntervalSince($0.hour) < 3600 } == true)
        // Consecutive buckets are one hour apart (also on daylight saving days).
        for (a, b) in zip(st.hourly, st.hourly.dropFirst()) { #expect(b.hour.timeIntervalSince(a.hour) == 3600) }
    }

    /// "When you work": today and the 6 days before, so today's row never holds last week's same day.
    @Test func whenYouWorkCoversSevenDays() {
        let cal = Calendar.current, today = cal.startOfDay(for: now)
        func noon(_ daysAgo: Int) -> Date { cal.date(bySettingHour: 12, minute: 0, second: 0, of: cal.date(byAdding: .day, value: -daysAgo, to: today)!)! }
        var snap = UsageSnapshot()
        for d in (1...8).reversed() {
            snap.records.append(UsageRecord(time: noon(d), session: "s", project: "/p", model: "claude-opus-4-1", input: d, output: 0, cacheRead: 0, cacheWrite: 0))
            snap.errors.append(APIErrorRecord(id: "\(d)", time: noon(d), session: "s", project: "/p", kind: "rate_limit", text: ""))
        }
        let heat = UsageStore.compute(snap, project: nil, now: now).heat
        #expect(heat.count == 7 * 24)
        #expect(heat.filter { $0.tokens > 0 }.map(\.tokens).sorted() == [1, 2, 3, 4, 5, 6])
        #expect(heat.map(\.limitHits).reduce(0, +) == 6)
        let row = (cal.component(.weekday, from: now) + 5) % 7
        #expect(heat.filter { $0.weekday == row }.allSatisfy { $0.tokens == 0 })
    }

    @Test func computeTotalsAndShares() {
        var snap = UsageSnapshot()
        func rec(_ hoursAgo: Double, _ project: String, _ model: String, _ out: Int) -> UsageRecord {
            UsageRecord(time: h(hoursAgo), session: "s", project: project, model: model, input: 10, output: out,
                        cacheRead: 0, cacheWrite: 0)
        }
        snap.records = [rec(30, "/p/a", "claude-opus-5-5", 90), rec(2, "/p/a/sub", "claude-opus-5-5-20260101", 40),
                        rec(1, "/p/b", "claude-haiku-4-5", 0)].sorted { $0.time < $1.time }
        snap.sessions["s"] = SessionInfo(id: "s", project: "/p/a", first: h(30), last: h(1))
        let st = UsageStore.compute(snap, project: nil, now: now)
        #expect(st.last30d.tokens == 100 + 50 + 10)
        #expect(st.last5h.tokens == 60)
        #expect(st.byModel.first?.name == "Opus 5.5")
        #expect(st.byModel.first?.count == 150)
        #expect(st.byProject.first?.key == "/p/a")
        #expect(st.windowStart == h(2))
        let only = UsageStore.compute(snap, project: "/p/b", now: now)
        #expect(only.last30d.tokens == 10)
    }
}
