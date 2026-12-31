import Foundation

extension Calendar {
    /// The start of the day after. Midnight doesn't exist on the day the clocks change in some countries: a day added to its
    /// start (1:00) would give 1:00 for every day after it.
    func dayAfter(_ day: Date) -> Date { startOfDay(for: date(byAdding: .day, value: 1, to: startOfDay(for: day))!) }

    /// Every day from the one of `start` to the one of `end`, as their starts.
    func days(from start: Date, through end: Date) -> [Date] {
        var all: [Date] = []
        var day = startOfDay(for: start)
        while day <= end { all.append(day); day = dayAfter(day) }
        return all
    }

    /// The same date in this calendar: 31 December in Paris is 31 December here, not the 30th at 18:00.
    func sameDate(as day: Date, in other: Calendar) -> Date {
        let c = other.dateComponents([.year, .month, .day], from: day)
        return date(from: DateComponents(year: c.year, month: c.month, day: c.day, hour: 12)).map(startOfDay) ?? day
    }
}
