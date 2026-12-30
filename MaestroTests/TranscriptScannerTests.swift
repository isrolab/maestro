import Foundation
import Testing
@testable import Maestro

/// The transcript scanner on a temporary folder, read in small chunks.
struct TranscriptScannerTests {
    let now = Date(timeIntervalSince1970: 2_000_000_000)
    let dir: URL

    init() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("maestro-transcripts-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("p"), withIntermediateDirectories: true)
    }

    static func stamp(_ d: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: d)
    }

    /// Compact JSON, as Claude Code writes it (the scanner matches `"type":"assistant"` byte for byte).
    static func line(_ obj: [String: Any]) -> String {
        String(decoding: try! JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys, .withoutEscapingSlashes]), as: UTF8.self)
    }

    static func assistant(id: String, at t: Date, session: String = "s1", project: String = "/w/acme", model: String = "claude-opus-5-5",
                          output: Int = 5, uuid: String = UUID().uuidString, error: String? = nil, text: String? = nil) -> String {
        var msg: [String: Any] = ["id": id, "model": model,
                                  "usage": ["input_tokens": 10, "output_tokens": output, "cache_read_input_tokens": 100,
                                            "cache_creation_input_tokens": 1]]
        if let text { msg["content"] = [["type": "text", "text": text]] }
        var obj: [String: Any] = ["type": "assistant", "sessionId": session, "cwd": project, "timestamp": stamp(t),
                                  "uuid": uuid, "message": msg]
        if let error { obj["isApiErrorMessage"] = true; obj["error"] = error }
        return line(obj)
    }

    static func system(_ subtype: String, uuid: String, at t: Date) -> String {
        var obj: [String: Any] = ["type": "system", "subtype": subtype, "uuid": uuid, "sessionId": "s1", "cwd": "/w/acme",
                                  "timestamp": stamp(t)]
        if subtype == "turn_duration" { obj["durationMs"] = 12_000 }
        else { obj["compactMetadata"] = ["trigger": "manual", "preTokens": 150_000] }
        return line(obj)
    }

    private func write(_ lines: [String], to name: String = "p/a.jsonl") throws {
        try (lines.joined(separator: "\n") + "\n").write(to: dir.appendingPathComponent(name), atomically: false, encoding: .utf8)
    }

    private func append(_ text: String, to name: String = "p/a.jsonl") throws {
        let h = try FileHandle(forWritingTo: dir.appendingPathComponent(name))
        try h.seekToEnd()
        try h.write(contentsOf: Data(text.utf8))
        try h.close()
    }

    private func t(_ hoursAgo: Double) -> Date { now.addingTimeInterval(-hoursAgo * 3600) }

    @Test func linesSplitAcrossChunksParse() async throws {
        let times: [Date] = (0..<6).map { (i: Int) -> Date in t(Double(6 - i)) }
        let lines: [String] = (0..<6).map { (i: Int) -> String in Self.assistant(id: "m\(i)", at: times[i]) }
        try write(lines)
        let snap = await TranscriptScanner(root: dir, chunkSize: 37).scan(now: now)
        #expect(snap.records.count == 6)
        let readTimes: [Date] = snap.records.map(\.time)
        #expect(readTimes == times)
        #expect(snap.sessionTotals["s1"]?.messages == 6)
        #expect(snap.files == 1)
    }

    @Test func partialLastLineWaitsForItsNewline() async throws {
        let scanner = TranscriptScanner(root: dir, chunkSize: 50)
        let full = Self.assistant(id: "m2", at: t(1))
        try write([Self.assistant(id: "m1", at: t(2))])
        try append(String(full.prefix(40)))
        var snap = await scanner.scan(now: now)
        #expect(snap.records.count == 1)
        try append(String(full.dropFirst(40)) + "\n")
        snap = await scanner.scan(now: now)
        #expect(snap.records.count == 2)
        #expect(snap.changed)
        snap = await scanner.scan(now: now)
        #expect(!snap.changed)
    }

    @Test func shrunkFileIsReadAgainFromTheStart() async throws {
        let scanner = TranscriptScanner(root: dir, chunkSize: 64)
        try write([Self.assistant(id: "m1", at: t(3)), Self.assistant(id: "m2", at: t(2))])
        _ = await scanner.scan(now: now)
        try write([Self.assistant(id: "m3", at: t(1), output: 7)])
        let snap = await scanner.scan(now: now)
        #expect(snap.records.contains { $0.output == 7 && $0.time == t(1) })
    }

    @Test func oneRecordPerMessageKeepingTheHighestOutput() async throws {
        try write([Self.assistant(id: "m1", at: t(1), output: 5),
                   Self.assistant(id: "m1", at: t(1), output: 50),
                   Self.assistant(id: "m1", at: t(1), output: 20)])
        let snap = await TranscriptScanner(root: dir, chunkSize: 100).scan(now: now)
        #expect(snap.records.count == 1)
        #expect(snap.records.first?.output == 50)
    }

    @Test func apiErrorsAndSyntheticMessages() async throws {
        try write([
            Self.assistant(id: "m1", at: t(3)),
            Self.assistant(id: "e1", at: t(2), model: "<synthetic>", uuid: "err-1", error: "rate_limit",
                           text: "You've hit your limit"),
            Self.assistant(id: "e1", at: t(2), model: "<synthetic>", uuid: "err-1", error: "rate_limit",
                           text: "You've hit your limit"),
        ])
        let scanner = TranscriptScanner(root: dir, chunkSize: 200)
        var snap = await scanner.scan(now: now)
        // The error is not usage and not a reply.
        #expect(snap.records.count == 1)
        #expect(snap.errors.count == 1)
        #expect(snap.errors.first?.kind == "rate_limit")
        #expect(snap.errors.first?.isLimit == true)
        #expect(snap.lastReply == t(3))
        try append(Self.assistant(id: "m2", at: t(1)) + "\n")
        snap = await scanner.scan(now: now)
        #expect(snap.lastReply == t(1))
    }

    @Test func turnsAndCompactionsCountOncePerUUID() async throws {
        try write([Self.system("turn_duration", uuid: "a", at: t(2)), Self.system("turn_duration", uuid: "a", at: t(2)),
                   Self.system("compact_boundary", uuid: "b", at: t(1)), Self.system("compact_boundary", uuid: "b", at: t(1))])
        let snap = await TranscriptScanner(root: dir, chunkSize: 90).scan(now: now)
        #expect(snap.turns.count == 1)
        #expect(snap.turns.first?.seconds == 12)
        #expect(snap.compactions.count == 1)
        #expect(snap.compactions.first?.automatic == false)
        #expect(snap.compactions.first?.tokensBefore == 150_000)
    }

    @Test func recordsOlderThan35DaysArePruned() async throws {
        try write([Self.assistant(id: "old", at: now.addingTimeInterval(-40 * 86400)),
                   Self.assistant(id: "new", at: t(1)),
                   Self.system("turn_duration", uuid: "old-turn", at: now.addingTimeInterval(-36 * 86400))])
        let snap = await TranscriptScanner(root: dir).scan(now: now)
        #expect(snap.records.map(\.time) == [t(1)])
        #expect(snap.turns.isEmpty)
    }

    @Test func limitErrorsFromTheirType() {
        func e(_ kind: String, _ text: String) -> APIErrorRecord {
            APIErrorRecord(id: "x", time: now, session: "s", project: "/p", kind: kind, text: text)
        }
        #expect(e("rate_limit", "").isLimit)
        #expect(!e("server_error", "rate limit exceeded upstream").isLimit)
        #expect(!e("max_output_tokens", "output token limit").isLimit)
        #expect(e("unknown", "usage limit reached").isLimit)
        #expect(!e("error", "request time limit").isLimit)
    }

    @Test @MainActor func topSharesCountOnlyRecordsSinceTheCut() async throws {
        try write([Self.assistant(id: "a", at: t(48), session: "s0", project: "/w/old", output: 1000),
                   Self.assistant(id: "b", at: t(2), session: "s1", project: "/w/acme", output: 5),
                   Self.assistant(id: "c", at: t(1), session: "s2", project: "/w/acme/sub", model: "claude-haiku-4", output: 5)])
        let store = UsageStore(scanner: TranscriptScanner(root: dir))
        await store.scanNow(now: now)
        let shares = store.topShares(since: t(24))
        let perRecord = 10 + 5 + 100 + 1
        #expect(shares.total == 2 * perRecord)
        #expect(Set(shares.models.map(\.name)) == ["Opus 5.5", "Haiku 4"])
        #expect(shares.projects.map(\.name) == ["acme"])
        #expect(shares.projects.first?.count == 2 * perRecord)
    }

    @Test @MainActor func topSharesAreAddedUpOnceAMinute() async throws {
        try write([Self.assistant(id: "a", at: t(2), model: "claude-haiku-4-5"),
                   Self.assistant(id: "b", at: t(1), model: "claude-haiku-4-5-20251001")])
        let store = UsageStore(scanner: TranscriptScanner(root: dir))
        await store.scanNow(now: now)
        let minute = Date(timeIntervalSince1970: (t(24).timeIntervalSince1970 / 60).rounded(.down) * 60)
        let shares = store.topShares(since: minute)
        #expect(shares.models.map(\.name) == ["Haiku 4.5"])        // a dated id is the same model
        // The start moves with the clock: the same sums serve the whole minute.
        for second in 1..<60 { _ = store.topShares(since: minute.addingTimeInterval(Double(second))) }
        #expect(store.topSharesCache.count == 1)
        _ = store.topShares(since: minute.addingTimeInterval(60))
        #expect(store.topSharesCache.count <= 2)
    }
}
