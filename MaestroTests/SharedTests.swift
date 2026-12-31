import Foundation
import Testing
@testable import Maestro

struct FmtTests {
    @Test func tokens() {
        #expect(Fmt.tokens(0) == "0")
        #expect(Fmt.tokens(999) == "999")
        #expect(Fmt.tokens(1000) == "1.0k")
        #expect(Fmt.tokens(999_949) == "999.9k")
        #expect(Fmt.tokens(999_950) == "1.0M" && Fmt.tokens(1_000_000) == "1.0M")
        #expect(Fmt.tokens(999_949_999) == "999.9M" && Fmt.tokens(999_950_000) == "1.00B")
        #expect(Fmt.tokens(1_000_000_000) == "1.00B")
    }

    @Test func durations() {
        #expect(Fmt.duration(-5) == "0 s")
        #expect(Fmt.duration(59) == "59 s")
        #expect(Fmt.duration(60) == "1 min")
        #expect(Fmt.duration(3599) == "59 min")
        #expect(Fmt.duration(3600) == "1 h 00")
        #expect(Fmt.duration(3660 + 5) == "1 h 01")
        #expect(Fmt.duration(86400 + 3 * 3600) == "1 d 3 h")
    }

    @Test func countdowns() {
        #expect(Fmt.hoursCountdown(90061) == "25:01:01")
        #expect(Fmt.hoursCountdown(-1) == "00:00:00")
        #expect(Fmt.countdown(90061) == "1d 01:01:01")
        #expect(Fmt.countdown(59) == "00:00:59")
    }

    @Test func since() {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        #expect(Fmt.since(now.addingTimeInterval(-4), now: now) == "now")
        #expect(Fmt.since(now.addingTimeInterval(-5), now: now) == "5s ago")
        #expect(Fmt.since(now.addingTimeInterval(-60), now: now) == "1m ago")
        #expect(Fmt.since(now.addingTimeInterval(-3600), now: now) == "1h ago")
        #expect(Fmt.since(now.addingTimeInterval(-86400 * 2), now: now) == "2d ago")
    }

    @Test func percentAndBytes() {
        #expect(Fmt.percent(0.426) == "43%")
        #expect(Fmt.bytes(0) == "—")
    }

    @Test func usageLevels() {
        #expect(UsageLevel(percent: 74.9) == .normal)
        #expect(UsageLevel(percent: 75) == .high)
        #expect(UsageLevel(percent: 90) == .critical)
    }
}

struct ModelNamesTests {
    @Test func display() {
        #expect(ModelNames.display("claude-opus-5-5") == "Opus 5.5")
        #expect(ModelNames.display("claude-sonnet-4-5-20250929") == "Sonnet 4.5")
        #expect(ModelNames.display("claude-haiku-4") == "Haiku 4")
        #expect(ModelNames.display("fable") == "Fable")
        #expect(ModelNames.display("") == "")
    }
}

struct DashboardSnapshotTests {
    @Test func roundTrip() throws {
        let t = Date(timeIntervalSince1970: 2_000_000_000)
        var s = DashboardSnapshot(generatedAt: t, computer: "Mac", today: .init(tokens: 1, calls: 2),
                                  last5h: .zero, last7d: .init(tokens: 3, calls: 4), last30d: .zero)
        s.account = .init(plan: "Max", name: "A", email: "a@example.com", signedIn: true)
        s.week = .init(usedPercent: 12.5, resetsAt: t.addingTimeInterval(86400), length: 7 * 86400)
        s.weekDays = [.init(day: t, percent: nil, estimated: true)]
        s.topPeriod = "this week"
        s.topModels = [.init(name: "Opus 5.5", tokens: 10)]
        s.instances = [.init(name: "app #1", status: "Working", project: "app", since: t, tokens: 5)]
        let data = try DashboardSnapshot.encoder.encode(s)
        let back = try DashboardSnapshot.decoder.decode(DashboardSnapshot.self, from: data)
        #expect(back == s)
    }

    @Test func oldFilesWithoutTopPeriodStillDecode() throws {
        let t = Date(timeIntervalSince1970: 2_000_000_000)
        let s = DashboardSnapshot(generatedAt: t, computer: "Mac", today: .zero, last5h: .zero, last7d: .zero, last30d: .zero)
        var obj = try #require(readJSONObject(try DashboardSnapshot.encoder.encode(s)))
        obj.removeValue(forKey: "topPeriod")
        let data = try JSONSerialization.data(withJSONObject: obj)
        #expect(try DashboardSnapshot.decoder.decode(DashboardSnapshot.self, from: data).topPeriod == nil)
    }

    @Test func fileNames() {
        #expect(DashboardSnapshot.fileName(for: "Sam's MacBook Pro") == "Sam-s-MacBook-Pro.json")
        #expect(DashboardSnapshot.fileName(for: "../x") == "x.json")
    }

    @Test func limitMaths() {
        let t = Date(timeIntervalSince1970: 2_000_000_000)
        let l = DashboardSnapshot.Limit(usedPercent: 10, resetsAt: t, length: 100)
        #expect(l.elapsedFraction(at: t.addingTimeInterval(-50)) == 0.5)
        #expect(l.hasReset(at: t))
    }
}

struct LaunchOptionsTests {
    @Test func values() {
        let args = ["Maestro", "--project", "~/x", "--instances", "3", "--claude-args", "--model haiku", "--last"]
        #expect(LaunchOptions.value("--project", in: args) == "~/x")
        #expect(LaunchOptions.value("--instances", in: args) == "3")
        #expect(LaunchOptions.value("--claude-args", in: args) == "--model haiku")
        #expect(LaunchOptions.value("--last", in: args) == nil)
        #expect(LaunchOptions.value("--missing", in: args) == nil)
    }

    @Test func testHostDetection() {
        #expect(LaunchOptions.isRunningTests(environment: ["XCTestConfigurationFilePath": "/x"]))
        #expect(LaunchOptions.isRunningTests(environment: ["XCTestBundlePath": "/x"]))
        #expect(!LaunchOptions.isRunningTests(environment: ["HOME": "/x"]))
        // This process hosts the tests: the app must have started nothing.
        #expect(LaunchOptions.isRunningTests)
    }
}

struct SessionIDTests {
    @Test func validation() {
        #expect(ClaudeInstance.isValidSessionID("0b6d6a4e-1f2a-4c3b-9d8e-123456789abc"))
        #expect(!ClaudeInstance.isValidSessionID(""))
        #expect(!ClaudeInstance.isValidSessionID("x; rm -rf ~"))
        #expect(!ClaudeInstance.isValidSessionID("$(id)"))
        #expect(!ClaudeInstance.isValidSessionID("../etc"))
        #expect(!ClaudeInstance.isValidSessionID("é"))
    }
}
