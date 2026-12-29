import Foundation

/// The figures of several computers' files merged into one dashboard (iPhone / iPad app). Pure, so the Mac's tests
/// cover it.
extension Array where Element == DashboardSnapshot {
    /// Plan usage comes from the account: the freshest reading of any computer (else the first file).
    var planSource: DashboardSnapshot? {
        compactMap { s in s.planUpdatedAt.map { (s, $0) } }.max { $0.1 < $1.1 }?.0 ?? first
    }

    var account: DashboardSnapshot.Account? { compactMap(\.account).first }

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
