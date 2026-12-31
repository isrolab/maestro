import Foundation
import Testing
@testable import Maestro

/// What the bar's three forms share.
struct UsageBarSharedTests {
    @Test func theWeeksDays() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try #require(TimeZone(identifier: "Europe/Paris"))
        func day(_ d: Int, _ hour: Int = 0) throws -> Date { try #require(cal.date(from: DateComponents(year: 2026, month: 12, day: d, hour: hour))) }
        let shares: [WeekForecast.DayShare] = [
            .init(day: try day(4), percent: 10, estimated: false, isToday: false),
            .init(day: try day(5), percent: 20.4, estimated: true, isToday: true)]
        let days = WeekDay.all(shares, from: try day(4, 9), through: try day(11, 9), now: try day(5, 12), calendar: cal)
        #expect(days.count == 8 && days.map(\.isToday) == [false, true, false, false, false, false, false, false])
        #expect(days.prefix(3).map(\.label) == ["10%", "≈20%", " "] && days[1].height == 1 && days[2].percent == nil)
        #expect(days[1].help.hasSuffix(": ≈20% of the week") && !days[2].help.contains("%"))
        // A quiet week: against 5%, not against its own 1%.
        let quiet = WeekDay.all([.init(day: try day(4), percent: 1, estimated: false, isToday: true)], from: try day(4), through: try day(5), now: try day(4), calendar: cal)
        #expect(quiet[0].height == 0.2)
    }

    @Test func aLoginAboutToEnd() {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        var i = ClaudeAccount.Info()
        #expect(i.loginEndsSoon(at: now) == nil)
        i.loginExpiresAt = now.addingTimeInterval(4 * 86400)
        #expect(i.loginEndsSoon(at: now) == nil && i.loginEndsSoon(at: now.addingTimeInterval(2 * 86400)) == i.loginExpiresAt)
    }
}
