import Foundation
import Testing
@testable import Maestro

/// Merging several computers' files (Shared/DashboardMerge.swift, used by the iPhone / iPad app).
struct DashboardMergeTests {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func snap(_ computer: String, at: Date, plan: Date? = nil, today: Int = 0, calls: Int = 0) -> DashboardSnapshot {
        var s = DashboardSnapshot(generatedAt: at, computer: computer, today: .init(tokens: today, calls: calls),
                                  last5h: .zero, last7d: .zero, last30d: .zero)
        s.planUpdatedAt = plan
        return s
    }

    private func plan(_ name: String, week: Double, resetsIn: TimeInterval = 86400, read: TimeInterval, email: String? = nil) -> DashboardSnapshot {
        var s = snap(name, at: t0, plan: t0.addingTimeInterval(read))
        s.week = .init(usedPercent: week, resetsAt: t0.addingTimeInterval(resetsIn), length: 7 * 86400)
        s.account = email.map { .init(plan: "Max", name: "", email: $0, signedIn: true) }
        return s
    }

    @Test func anIdleMacsOldReadingNeverWins() {
        // B's idle session sent its old 40% again a minute ago; A read 55% an hour ago.
        #expect([plan("A", week: 55, read: -3600), plan("B", week: 40, read: -60)].planSource?.computer == "A")
        // The week after wins, though it starts from zero.
        #expect([plan("A", week: 90, read: -10), plan("B", week: 2, resetsIn: 8 * 86400, read: -3600)].planSource?.computer == "B")
        #expect([plan("A", week: 40, resetsIn: 86460, read: -60), plan("B", week: 41, read: -60)].planSource?.computer == "B")
        #expect([plan("A", week: 40, read: -600), plan("B", week: 40, read: -60)].planSource?.computer == "B")
        let c = snap("C", at: t0.addingTimeInterval(60)), d = snap("D", at: t0, plan: t0)
        #expect([c].planSource?.computer == "C" && [c, d].planSource?.computer == "D")
        #expect([DashboardSnapshot]().planSource == nil)
        // The 5-hour limit on its own.
        var a = plan("A", week: 55, read: -3600), b = plan("B", week: 40, read: -60)
        a.session = .init(usedPercent: 10, resetsAt: t0, length: 5 * 3600)
        b.session = .init(usedPercent: 3, resetsAt: t0.addingTimeInterval(4 * 3600), length: 5 * 3600)
        #expect([a, b].session?.usedPercent == 3)
    }

    @Test func twoAccountsAreNotMixed() {
        var a = plan("A", week: 90, read: -10, email: "a@example.com"), b = plan("B", week: 10, read: -60, email: "b@example.com")
        b.generatedAt = t0.addingTimeInterval(60)       // written last: the account shown
        #expect([a, b].account?.email == "b@example.com" && [a, b].planSource?.computer == "B")
        b.account?.signedIn = false
        #expect([a, b].account?.email == "a@example.com" && [a, b].planSource?.computer == "A")
        a.account = nil
        #expect([a, b].account?.signedIn == false)
    }

    /// 31 December stays 31 December, for a Mac in Paris, one in New York and a phone in Tokyo.
    @Test func daysAreDatesWhateverTheTimeZone() throws {
        func calendar(_ zone: String) throws -> Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = try #require(TimeZone(identifier: zone)); return c }
        let paris = try calendar("Europe/Paris"), york = try calendar("America/New_York"), tokyo = try calendar("Asia/Tokyo")
        func day(_ c: Calendar, _ d: Int, hour: Int = 0) throws -> Date { try #require(c.date(from: DateComponents(year: 2026, month: 12, day: d, hour: hour))) }
        var a = snap("A", at: try day(paris, 31, hour: 10), today: 7), b = snap("B", at: t0)
        a.timeZone = "Europe/Paris"; a.tokensPerDay = [.init(day: try day(paris, 31), tokens: 1)]
        a.weekDays = [.init(day: try day(paris, 30), percent: 4, estimated: true)]
        b.timeZone = "America/New_York"; b.tokensPerDay = [.init(day: try day(york, 31), tokens: 2)]
        let phone = [a, b].map { $0.withDays(in: tokyo) }
        #expect(phone.tokensPerDay == [.init(day: try day(tokyo, 31), tokens: 3)])
        #expect(phone[0].weekDays == [.init(day: try day(tokyo, 30), percent: 4, estimated: true)])
        // The Mac's "today" ends at its own midnight: 8:00 the next day in Tokyo.
        #expect(a.current(at: try day(paris, 31, hour: 23), calendar: tokyo).today.tokens == 7)
        #expect(a.current(at: try day(paris, 31, hour: 24), calendar: tokyo).today == .zero)
        a.timeZone = nil
        #expect(a.withDays(in: tokyo) == a)
    }

    /// In Cairo the clocks go forward at midnight: that day starts at 1:00.
    @Test func daysWithoutAMidnight() throws {
        var cairo = Calendar(identifier: .gregorian)
        cairo.timeZone = try #require(TimeZone(identifier: "Africa/Cairo"))
        let start = try #require(cairo.date(from: DateComponents(year: 2026, month: 4, day: 21, hour: 9)))
        let days = cairo.days(from: start, through: start.addingTimeInterval(7 * 86400))
        #expect(days.map { cairo.component(.day, from: $0) } == [21, 22, 23, 24, 25, 26, 27, 28])
        #expect(days.allSatisfy { cairo.startOfDay(for: $0) == $0 } && cairo.component(.hour, from: days[3]) == 1)
    }

    @Test func sumsAddEveryComputer() {
        var a = snap("A", at: t0, today: 100, calls: 2)
        a.workedToday = 60; a.sessions = 3
        var b = snap("B", at: t0, today: 50, calls: 1)
        b.workedToday = 30; b.sessions = 1
        let list = [a, b]
        #expect(list.sum(\.today) == .init(tokens: 150, calls: 3))
        #expect(list.sum(\.workedToday) == 90)
        #expect(list.sum(\.sessions) == 4)
        #expect([DashboardSnapshot]().sum(\.today) == .zero)
    }

    /// A Mac asleep since Friday must not count in Monday's "Today".
    @Test func figuresOfAPeriodThatIsOverDoNotCount() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try #require(TimeZone(identifier: "Europe/Paris"))
        let written = try #require(cal.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: 23)))
        var s = snap("A", at: written, today: 100, calls: 2)
        s.last5h = .init(tokens: 50, calls: 1); s.last7d = .init(tokens: 700, calls: 7); s.last30d = .init(tokens: 3000, calls: 30)
        s.workedToday = 60; s.waitedToday = 30; s.outputToday = 5; s.cacheHitToday = 0.9; s.errorsToday = 1
        s.activeSessions24h = 2; s.sessions = 9; s.errors7d = 4; s.compactions7d = 3
        s.topPeriod = "last 7 days"; s.topModels = [.init(name: "Opus", tokens: 1)]; s.topProjects = [.init(name: "shop", tokens: 1)]
        func at(hours: Double) -> DashboardSnapshot { s.current(at: written.addingTimeInterval(hours * 3600), calendar: cal) }

        #expect(at(hours: 0.5) == s)
        let afterMidnight = at(hours: 1.5)
        #expect(afterMidnight.today == .zero && afterMidnight.workedToday == 0 && afterMidnight.waitedToday == 0)
        #expect(afterMidnight.outputToday == 0 && afterMidnight.cacheHitToday == 0 && afterMidnight.errorsToday == 0)
        #expect(afterMidnight.last5h.tokens == 50 && afterMidnight.activeSessions24h == 2)
        #expect(at(hours: 5).last5h == .zero && at(hours: 5).activeSessions24h == 2)
        let monday = at(hours: 60)
        #expect(monday.activeSessions24h == 0 && monday.last7d.tokens == 700 && monday.topModels.count == 1 && monday.errors7d == 4)
        let nextWeek = at(hours: 7 * 24)
        #expect(nextWeek.last7d == .zero && nextWeek.errors7d == 0 && nextWeek.compactions7d == 0)
        #expect(nextWeek.topModels.isEmpty && nextWeek.topProjects.isEmpty && nextWeek.last30d.tokens == 3000)
        #expect(at(hours: 30 * 24).last30d == .zero && at(hours: 30 * 24).sessions == 0)
        // An old version's lists cover 30 days.
        s.topPeriod = nil
        #expect(at(hours: 8 * 24).topModels.count == 1 && at(hours: 30 * 24).topModels.isEmpty)
    }

    @Test func aFileIsLiveForThreeMinutes() {
        let s = snap("A", at: t0)
        #expect(s.isLive(at: t0.addingTimeInterval(170)) && !s.isLive(at: t0.addingTimeInterval(180)))
    }

    @Test func topListsAreMergedByName() {
        var a = snap("A", at: t0)
        a.topModels = [.init(name: "Opus", tokens: 10), .init(name: "Haiku", tokens: 1)]
        var b = snap("B", at: t0)
        b.topModels = [.init(name: "Sonnet", tokens: 8), .init(name: "Opus", tokens: 5), .init(name: "Haiku", tokens: 8)]
        let m = [a, b].merged(\.topModels)
        #expect(m.map(\.name) == ["Opus", "Haiku", "Sonnet"])
        #expect(m.first?.tokens == 15)
        #expect([a, b].merged(\.topModels, top: 1).count == 1)
    }

    @Test func tokensPerDayAndPeriod() {
        let d1 = t0, d2 = t0.addingTimeInterval(86400)
        var a = snap("A", at: t0)
        a.tokensPerDay = [.init(day: d2, tokens: 5), .init(day: d1, tokens: 1)]
        a.topPeriod = "7 days"
        var b = snap("B", at: t0)
        b.tokensPerDay = [.init(day: d1, tokens: 2)]
        #expect([a, b].tokensPerDay == [.init(day: d1, tokens: 3), .init(day: d2, tokens: 5)])
        #expect([a, b].topPeriod == "7 days")
        #expect([b].topPeriod == "30 days")
    }

    @Test func sessionEstimateTakesTheEarliestOpenWindow() {
        var a = snap("A", at: t0)
        a.sessionEstimate = .init(start: t0.addingTimeInterval(-3600), end: t0.addingTimeInterval(4 * 3600), tokens: 100, calls: 3)
        var b = snap("B", at: t0)
        b.sessionEstimate = .init(start: t0.addingTimeInterval(-600), end: t0.addingTimeInterval(4.8 * 3600), tokens: 50, calls: 1)
        var closed = snap("C", at: t0)
        closed.sessionEstimate = .init(start: t0.addingTimeInterval(-6 * 3600), end: t0.addingTimeInterval(-3600), tokens: 999, calls: 9)
        let e = [a, b, closed].sessionEstimate(now: t0)
        #expect(e?.start == a.sessionEstimate?.start)
        #expect(e?.end == a.sessionEstimate?.end)
        #expect(e?.tokens == 150 && e?.calls == 4)
        #expect([closed].sessionEstimate(now: t0) == nil)
    }

    @Test func aRenamedMacCountsOnceAndNamesakesTwice() {
        var before = snap("Old name", at: t0), after = snap("New name", at: t0.addingTimeInterval(60)), other = snap("New name", at: t0.addingTimeInterval(-60))
        before.computerID = "1"; after.computerID = "1"; other.computerID = "2"
        let macs = [before, other, after].onePerMac
        #expect(macs.map(\.computer) == ["New name", "New name"] && macs.map(\.key) == ["1", "2"])
        #expect([snap("A", at: t0), snap("B", at: t0)].onePerMac.count == 2)
    }

    @Test func accountIsTheFirstOneKnown() {
        var b = snap("B", at: t0)
        b.account = .init(plan: "Max", name: "", email: "x@example.com", signedIn: true)
        #expect([snap("A", at: t0), b].account?.plan == "Max")
    }
}
