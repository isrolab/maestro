import Foundation
import Testing
@testable import Maestro

/// What the iPhone file contains: figures and folder names only.
struct DashboardExportTests {
    let now = Date(timeIntervalSince1970: 2_000_000_000)
    let secret = "PLEASE REFACTOR THE BILLING MODULE"

    private func inputs() -> DashboardExport.Inputs {
        var snap = UsageSnapshot()
        let projects = ["/Users/someone/work/acme-shop", "/Users/someone/work/acme-shop/web", "/private/tmp/x"]
        for (n, p) in projects.enumerated() {
            let sid = "s\(n)"
            let t = now.addingTimeInterval(Double(-n - 1) * 600)
            snap.records.append(UsageRecord(time: t, session: sid, project: p, model: "claude-opus-5-5",
                                            input: 10, output: 20, cacheRead: 30, cacheWrite: 40))
            snap.sessions[sid] = SessionInfo(id: sid, project: p, title: secret, first: t, last: t)
        }
        snap.records.sort { $0.time < $1.time }
        let stats = UsageStore.compute(snap, project: nil, now: now)
        var shares = TopShares(total: 300)
        shares.models = [NamedValue(name: "Opus 5.5", value: 300)]
        shares.projects = [NamedValue(name: "/Users/someone/work/acme-shop", value: 200), NamedValue(name: "x", value: 100)]
        return DashboardExport.Inputs(
            now: now, computer: "Test Mac",
            account: .init(plan: "Max", name: "Sam Rivera", email: "sam@example.com", signedIn: true),
            planUpdatedAt: now, week: LimitWindow(usedPercent: 40, resetsAt: now.addingTimeInterval(86400), length: 7 * 86400),
            session: nil, stats: stats, sessionWindow: UsageTotals(), forecast: nil, topShares: shares,
            system: nil,
            instances: [.init(name: "acme-shop #1", status: .waiting, cwd: "/Users/someone/work/acme-shop", since: now, tokens: 5),
                        .init(name: "x #1", status: .working, cwd: "/private/tmp/x", since: now, tokens: 1)])
    }

    private func strings(_ v: Any) -> [String] {
        switch v {
        case let s as String: [s]
        case let a as [Any]: a.flatMap(strings)
        case let d as [String: Any]: d.keys.map { $0 } + d.values.flatMap(strings)
        default: []
        }
    }

    @Test func onlyFolderNamesAndNoPrompts() throws {
        let snapshot = DashboardExport.make(inputs())
        let data = try DashboardSnapshot.encoder.encode(snapshot)
        let all = strings(try JSONSerialization.jsonObject(with: data))
        #expect(!all.isEmpty)
        #expect(snapshot.timeZone == TimeZone.current.identifier)       // "Europe/Paris"
        #expect(all.allSatisfy { !$0.contains("/") || $0 == snapshot.timeZone }, "\(all.filter { $0.contains("/") })")
        #expect(!all.contains { $0.contains(secret) })
        #expect(snapshot.topProjects.map(\.name) == ["acme-shop", "x"])
        #expect(snapshot.instances.map(\.project) == ["acme-shop", "x"])
    }

    @Test func instancesCarryAStableStatusKey() throws {
        let snapshot = DashboardExport.make(inputs())
        #expect(snapshot.instances.map(\.statusKey) == ["waiting", "working"])
        #expect(snapshot.instances.map(\.status) == ["Waiting for you", "Working"])
        // Round trip, and an older Mac's file without the key.
        let back = try DashboardSnapshot.decoder.decode(DashboardSnapshot.self, from: DashboardSnapshot.encoder.encode(snapshot))
        #expect(back == snapshot)
        var old = snapshot.instances[0]
        old.statusKey = nil
        #expect(old.kind == "waiting")
    }

    @Test func coordinatedWriteWritesTheFile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("maestro-export-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("Test-Mac.json")
        #expect(DashboardExport.coordinatedWrite(Data("{}".utf8), folder: dir, file: file) == nil)
        #expect(try Data(contentsOf: file) == Data("{}".utf8))
        #expect(DashboardExport.coordinatedRemove(file) == nil && !FileManager.default.fileExists(atPath: file.path))
        #expect(DashboardExport.coordinatedRemove(file) == nil)     // already gone
    }

    @Test func aMacKeepsItsIdWhateverItsName() {
        let a = DashboardExport.id(hardware: "UUID-A", override: nil)
        #expect(a.count == 16 && a == DashboardExport.id(hardware: "UUID-A", override: nil) && a != DashboardExport.id(hardware: "UUID-B", override: nil))
        #expect(!a.contains("UUID"))
        // Two Macs with one name have two files.
        #expect(DashboardSnapshot.fileName(for: "Sam's MacBook", id: "0123456789abcdef") == "Sam-s-MacBook-01234567.json")
        #expect(DashboardSnapshot.fileName(for: "Sam's MacBook") == "Sam-s-MacBook.json")
        var i = inputs()
        i.computerID = a
        #expect(DashboardExport.make(i).computerID == a && DashboardExport.make(i).key == a)
    }

    @Test func filesThatCantBeReadSayWhy() throws {
        func problem(_ data: Data) -> DashboardSnapshot.Problem? { do { _ = try DashboardSnapshot.read(data); return nil } catch { return error } }
        let good = try DashboardSnapshot.encoder.encode(DashboardExport.make(inputs()))
        #expect(problem(good) == nil)
        #expect(try DashboardSnapshot.read(good) == DashboardExport.make(inputs()))
        // A later version, with fields this one doesn't know and others gone.
        #expect(problem(Data(#"{"version":2,"generatedAt":"2027-01-01T00:00:00Z"}"#.utf8)) == .newer)
        for bad in ["", "{", "[]", "{}", #"{"version":1}"#, #"{"name":"package"}"#] { #expect(problem(Data(bad.utf8)) == .notOurs, "\(bad)") }
        #expect(problem(Data(count: DashboardSnapshot.maxFileSize + 1)) == .notOurs)
        #expect(DashboardSnapshot.Problem.newer.message(file: "Mac.json").contains("update this app"))
    }

    @Test func atTheLimitNothingIsFine() {
        let soon = now.addingTimeInterval(3600)
        // Paused for a day at 100%: no pace, so no date either.
        #expect(PlanOutlook(usedPercent: 100, projectedAtReset: 100, runsOutAt: nil) == .reached)
        #expect(PlanOutlook(usedPercent: 60, projectedAtReset: 130, runsOutAt: soon) == .runsOut(soon))
        #expect(PlanOutlook(usedPercent: 60, projectedAtReset: 85, runsOutAt: nil) == .close(percent: 85))
        #expect(PlanOutlook(usedPercent: 60, projectedAtReset: 70, runsOutAt: nil) == .fine(percent: 70))
    }

    @Test func onlyTheLastAnswerCounts() {
        var l = Latest()
        let first = l.begin()
        #expect(l.isLast(first))
        let second = l.begin()
        #expect(!l.isLast(first) && l.isLast(second))
    }

    /// The file holds your name and email: off means gone, even when a write is under way.
    @MainActor @Test func turnedOffDuringAWriteLeavesNothing() async throws {
        var on = true, file = false, log: [String] = []
        let sharing = SharingSwitch(isOn: { on }, write: {
            log.append("write")
            try? await Task.sleep(for: .milliseconds(120))
            file = true
        }, remove: { file = false; log.append("remove") })
        sharing.settle()
        try await Task.sleep(for: .milliseconds(30))
        on = false
        sharing.settle()
        await sharing.running?.value
        #expect(!file && log == ["write", "remove"])
        on = true
        sharing.settle(); sharing.settle()
        await sharing.running?.value
        #expect(file && log == ["write", "remove", "write"] && sharing.running == nil)
    }
}
