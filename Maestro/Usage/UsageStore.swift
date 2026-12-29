import Foundation

/// One API response from a transcript.
struct UsageRecord: Sendable {
    var time: Date
    var session: String
    var project: String
    var model: String
    var input: Int
    var output: Int
    var cacheRead: Int
    var cacheWrite: Int
    var tokens: Int { input + output + cacheRead + cacheWrite }
}

struct ToolRecord: Sendable {
    var time: Date
    var session: String
    var project: String
    var name: String
    var file: String?
}

/// One finished turn: from your message to Claude's last reply (transcript `turn_duration`).
struct TurnRecord: Sendable {
    var time: Date
    var session: String
    var project: String
    var seconds: Double
}

/// A conversation compaction (transcript `compact_boundary`).
struct CompactionRecord: Sendable {
    var time: Date
    var session: String
    var project: String
    var automatic: Bool
    var tokensBefore: Int
}

/// An API error Claude Code showed in a session (overloaded, usage limit, auth…).
struct APIErrorRecord: Sendable, Identifiable {
    var id: String
    var time: Date
    var session: String
    var project: String
    var kind: String
    var text: String
    /// You hit a plan limit (as opposed to a server or network error). Claude Code's error type says so; only
    /// an untyped error ("error", "unknown") falls back to the message text.
    var isLimit: Bool {
        if kind == "rate_limit" { return true }
        guard kind == "error" || kind == "unknown" else { return false }
        let t = text.lowercased()
        return t.contains("limit") && !t.contains("time limit")
    }
}

struct SessionInfo: Sendable, Identifiable {
    var id: String
    var project: String
    var title: String?
    var first: Date
    var last: Date
    var tokens: Int = 0
    var output: Int = 0
    var messages: Int = 0
    var toolCalls: Int = 0
    var model: String = ""
}

struct UsageSnapshot: Sendable {
    /// Sorted by time.
    var records: [UsageRecord] = []
    var sessionTotals: [String: UsageTotals] = [:]
    var tools: [ToolRecord] = []
    var sessions: [String: SessionInfo] = [:]
    var turns: [TurnRecord] = []
    var compactions: [CompactionRecord] = []
    var errors: [APIErrorRecord] = []
    /// The latest real reply from Claude in any session (an API error is not one).
    var lastReply: Date?
    /// Transcript files found by the scan that produced this snapshot.
    var files = 0
    /// When this data was read: the last scan that found new lines (`UsageStore.lastScan` is the latest scan).
    var lastScan: Date?
    /// New lines were read in this scan.
    var changed = true
}

/// Totals over a set of records.
struct UsageTotals: Sendable {
    var input = 0, output = 0, cacheRead = 0, cacheWrite = 0
    var messages = 0
    var tokens: Int { input + output + cacheRead + cacheWrite }

    mutating func add(_ r: UsageRecord) {
        input += r.input; output += r.output; cacheRead += r.cacheRead; cacheWrite += r.cacheWrite
        messages += 1
    }
}

/// Reads every Claude Code transcript under ~/.claude/projects (incrementally) and
/// publishes token data.
@MainActor @Observable
final class UsageStore {
    /// Replaced only when a scan read new lines, so views that read it don't redraw every 5 s for nothing.
    private(set) var snapshot = UsageSnapshot()
    private(set) var isIndexing = false
    private(set) var version = 0
    /// The latest scan, even one that found nothing new.
    @ObservationIgnored private(set) var lastScan: Date?
    @ObservationIgnored private let scanner: TranscriptScanner
    @ObservationIgnored var statsCache: [String: UsageStats] = [:]
    @ObservationIgnored var topSharesCache: (key: String, value: TopShares)?
    @ObservationIgnored private var timer: Timer?

    /// `scanner`: a scanner of another folder in tests.
    init(scanner: TranscriptScanner = TranscriptScanner()) {
        self.scanner = scanner
    }

    func start() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    @ObservationIgnored private var scanning = false

    func refresh() {
        // One scan at a time: a slow scan must not queue more behind it every 5 s.
        guard !scanning else { return }
        Task { await scanNow() }
    }

    /// One scan, awaited (tests; `refresh` runs it in the background).
    func scanNow(now: Date = Date()) async {
        guard !scanning else { return }
        scanning = true
        isIndexing = lastScan == nil
        let snap = await scanner.scan(now: now)
        scanning = false
        lastScan = snap.lastScan
        if isIndexing { isIndexing = false }
        // Only when something was read: `version` keys the stats cache and re-renders every usage view.
        if snap.changed || snap.files != snapshot.files {
            snapshot = snap
            version += 1
        }
    }

    // MARK: Queries

    /// Index of the first record at or after `date` (records are sorted by time).
    func firstIndex(since date: Date) -> Int {
        let recs = snapshot.records
        var lo = 0, hi = recs.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if recs[mid].time < date { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    func totals(since: Date, project: String? = nil, sessions: Set<String>? = nil) -> UsageTotals {
        var t = UsageTotals()
        let recs = snapshot.records
        for r in recs[firstIndex(since: since)...] {
            if !inProject(r.project, project) { continue }
            if let sessions, !sessions.contains(r.session) { continue }
            t.add(r)
        }
        return t
    }

    /// Tokens used between two dates, all projects.
    func tokens(from a: Date, to b: Date) -> Double {
        let recs = snapshot.records
        var n = 0
        var i = firstIndex(since: a)
        while i < recs.count, recs[i].time < b { n += recs[i].tokens; i += 1 }
        return Double(n)
    }

    func totals(sessions: [String]) -> UsageTotals {
        var t = UsageTotals()
        for s in Set(sessions) {
            guard let x = snapshot.sessionTotals[s] else { continue }
            t.input += x.input; t.output += x.output; t.cacheRead += x.cacheRead; t.cacheWrite += x.cacheWrite
            t.messages += x.messages
        }
        return t
    }

    func title(session: String) -> String? { snapshot.sessions[session]?.title }

    /// How many times these sessions were compacted.
    func compactions(sessions: [String]) -> Int {
        let set = Set(sessions)
        return snapshot.compactions.reduce(0) { $0 + (set.contains($1.session) ? 1 : 0) }
    }

    struct Editor { var name: String; var session: String; var time: Date }
    @ObservationIgnored private var editorCache: (key: String, value: [String: Editor])?

    /// For each file of a project (relative path), who edited it last: a live instance's name,
    /// or the title of an older session.
    func editors(projectRoot: String, instances: [ClaudeInstance]) -> [String: Editor] {
        let key = "\(version)|\(projectRoot)|\(instances.map { $0.name + $0.sessionIDs.joined() }.joined())"
        if let c = editorCache, c.key == key { return c.value }
        var bySession: [String: String] = [:]
        for i in instances { for s in i.sessionIDs { bySession[s] = i.name } }
        let prefix = projectRoot.hasSuffix("/") ? projectRoot : projectRoot + "/"
        var result: [String: Editor] = [:]
        for t in snapshot.tools {
            guard let f = t.file, f.hasPrefix(prefix),
                  ["Edit", "Write", "MultiEdit", "NotebookEdit"].contains(t.name) else { continue }
            let rel = String(f.dropFirst(prefix.count))
            if let existing = result[rel], existing.time > t.time { continue }
            let name = bySession[t.session] ?? snapshot.sessions[t.session]?.title.map { "“\($0)”" } ?? "session \(t.session.prefix(6))"
            result[rel] = Editor(name: name, session: t.session, time: t.time)
        }
        editorCache = (key, result)
        return result
    }

    static func transcriptExists(sessionID: String) -> Bool {
        let fm = FileManager.default
        guard let dirs = try? fm.contentsOfDirectory(at: AppPaths.claudeProjects, includingPropertiesForKeys: nil) else { return false }
        return dirs.contains { fm.fileExists(atPath: $0.appendingPathComponent("\(sessionID).jsonl").path) }
    }
}

/// Background parser on its own serial queue. Keeps file offsets so later scans only read new lines.
final class TranscriptScanner: @unchecked Sendable {
    private let queue = DispatchQueue(label: "maestro.transcripts", qos: .utility)
    /// The folder scanned; nil = Claude Code's projects folder (`AppPaths.claudeProjects`, read at each scan).
    private let root: URL?
    /// Size of the pieces a transcript is read in: a long first scan never holds a whole big file in memory.
    let chunkSize: Int
    static let defaultChunkSize = 8 * 1024 * 1024

    init(root: URL? = nil, chunkSize: Int = TranscriptScanner.defaultChunkSize) {
        self.root = root
        self.chunkSize = max(1, chunkSize)
    }

    /// `now`: the time the 35-day pruning counts from.
    func scan(now: Date = Date()) async -> UsageSnapshot {
        await withCheckedContinuation { cont in
            queue.async { cont.resume(returning: self.scanSync(now: now)) }
        }
    }

    private var offsets: [String: UInt64] = [:]
    private var records: [UsageRecord] = []
    private var sorted: [UsageRecord] = []
    private var sessionTotals: [String: UsageTotals] = [:]
    private var recordIndex: [String: Int] = [:]   // message id -> index in records
    private var tools: [ToolRecord] = []
    private var seenToolIDs: Set<String> = []
    private var sessions: [String: SessionInfo] = [:]
    private var turns: [TurnRecord] = []
    private var compactions: [CompactionRecord] = []
    private var errors: [APIErrorRecord] = []
    private var lastReply: Date?
    private var seenSystemIDs: Set<String> = []
    private var titles: [String: String] = [:]
    private var fileCount = 0
    /// Shares one copy of repeated strings (session ids, paths, model names) to save memory.
    private var strings: [String: String] = [:]
    private func intern(_ s: String) -> String {
        if let e = strings[s] { return e }
        strings[s] = s
        return s
    }
    private let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private func scanSync(now: Date) -> UsageSnapshot {
        let fm = FileManager.default
        var files: [URL] = []
        if let e = fm.enumerator(at: root ?? AppPaths.claudeProjects, includingPropertiesForKeys: [.fileSizeKey]) {
            for case let url as URL in e where url.pathExtension == "jsonl" { files.append(url) }
        }
        fileCount = files.count
        var changed = false
        for url in files {
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { UInt64($0) } ?? 0
            var offset = offsets[url.path] ?? 0
            if size < offset { offset = 0 }           // file rewritten
            guard size > offset else { continue }
            // 0 = only a partial last line so far: nothing new yet.
            if let consumed = read(url, from: offset, to: size), consumed > 0 {
                offsets[url.path] = offset + consumed
                changed = true
            }
        }
        if changed {
            pruneIfDue(now: now)
            rebuildSessions()
            sorted = records.sorted { $0.time < $1.time }
            turns.sort { $0.time < $1.time }
            compactions.sort { $0.time < $1.time }
            errors.sort { $0.time < $1.time }
            sessionTotals = [:]
            for r in records { sessionTotals[r.session, default: UsageTotals()].add(r) }
        }
        return UsageSnapshot(records: sorted, sessionTotals: sessionTotals, tools: tools, sessions: sessions,
                             turns: turns, compactions: compactions, errors: errors, lastReply: lastReply,
                             files: fileCount, lastScan: now, changed: changed)
    }

    /// Reads complete lines in [from, to), in chunks; returns bytes consumed (nil when the file can't be opened).
    private func read(_ url: URL, from: UInt64, to: UInt64) -> UInt64? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        var pos = from
        var carry = Data()          // a line cut by the end of the previous chunk
        while pos < to {
            let want = Int(min(UInt64(chunkSize), to - pos))
            guard (try? h.seek(toOffset: pos)) != nil,
                  let chunk = try? h.read(upToCount: want), !chunk.isEmpty else { break }
            pos += UInt64(chunk.count)
            var data = carry
            data.append(chunk)
            guard let lastNL = data.lastIndex(of: 0x0A) else { carry = data; continue }
            autoreleasepool { parseLines(data[data.startIndex...lastNL]) }
            carry = Data(data[data.index(after: lastNL)...])
        }
        // Bytes up to the last complete line.
        return pos - UInt64(carry.count) - from
    }

    /// Parses newline-terminated lines.
    private func parseLines(_ data: Data) {
        let assistant = Array(#""type":"assistant""#.utf8)
        let aiTitle = Array(#""type":"ai-title""#.utf8)
        let turnDuration = Array(#""subtype":"turn_duration""#.utf8)
        let compact = Array(#""subtype":"compact_boundary""#.utf8)
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            guard let base = raw.baseAddress, raw.count > 0 else { return }
            let end = raw.count - 1          // offset of the last newline
            var pos = 0
            while pos <= end {
                let start = base + pos
                let remaining = end - pos + 1
                let nl = memchr(start, 0x0A, remaining)
                let len = nl.map { UnsafeRawPointer($0) - start } ?? remaining
                defer { pos += len + 1 }
                if len < 20 { continue }
                if memmem(start, len, turnDuration, turnDuration.count) != nil
                    || memmem(start, len, compact, compact.count) != nil {
                    parseSystem(Data(bytes: start, count: len))
                } else if memmem(start, len, assistant, assistant.count) != nil {
                    parseAssistant(Data(bytes: start, count: len))
                } else if memmem(start, len, aiTitle, aiTitle.count) != nil,
                          let obj = readJSONObject(Data(bytes: start, count: len)),
                          let sid = obj["sessionId"] as? String, let t = obj["aiTitle"] as? String {
                    titles[sid] = t
                }
            }
        }
    }

    private func parseAssistant(_ line: Data) {
        guard let obj = readJSONObject(line),
              obj["type"] as? String == "assistant",
              let msg = obj["message"] as? [String: Any] else { return }
        let session = intern(obj["sessionId"] as? String ?? "")
        let project = intern(obj["cwd"] as? String ?? "")
        let time = (obj["timestamp"] as? String).flatMap { iso.date(from: $0) } ?? Date.distantPast
        let model = intern(msg["model"] as? String ?? "unknown")

        if let content = msg["content"] as? [[String: Any]] {
            for block in content where block["type"] as? String == "tool_use" {
                let id = block["id"] as? String ?? UUID().uuidString
                guard seenToolIDs.insert(id).inserted else { continue }
                let name = intern(block["name"] as? String ?? "?")
                let input = block["input"] as? [String: Any]
                let file = input?["file_path"] as? String ?? input?["notebook_path"] as? String
                tools.append(ToolRecord(time: time, session: session, project: project, name: name, file: file))
            }
        }

        if obj["isApiErrorMessage"] as? Bool == true, let uuid = obj["uuid"] as? String, seenSystemIDs.insert(uuid).inserted {
            let text = (msg["content"] as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined(separator: " ") ?? ""
            errors.append(APIErrorRecord(id: uuid, time: time, session: session, project: project,
                                         kind: obj["error"] as? String ?? "error", text: text))
        }

        guard model != "<synthetic>", let u = msg["usage"] as? [String: Any] else { return }
        if time > (lastReply ?? .distantPast) { lastReply = time }
        let input = u["input_tokens"] as? Int ?? 0
        let output = u["output_tokens"] as? Int ?? 0
        let cacheRead = u["cache_read_input_tokens"] as? Int ?? 0
        let cacheWrite = u["cache_creation_input_tokens"] as? Int ?? 0
        let rec = UsageRecord(time: time, session: session, project: project, model: model,
                              input: input, output: output, cacheRead: cacheRead, cacheWrite: cacheWrite)
        let key = (msg["id"] as? String) ?? (obj["uuid"] as? String) ?? UUID().uuidString
        if let i = recordIndex[key] {
            // Same response written once per content block; keep the most complete usage.
            if rec.output >= records[i].output { records[i] = rec }
        } else {
            recordIndex[key] = records.count
            records.append(rec)
        }
    }

    private func parseSystem(_ line: Data) {
        guard let obj = readJSONObject(line),
              obj["type"] as? String == "system", let uuid = obj["uuid"] as? String,
              seenSystemIDs.insert(uuid).inserted else { return }
        let session = intern(obj["sessionId"] as? String ?? "")
        let project = intern(obj["cwd"] as? String ?? "")
        let time = (obj["timestamp"] as? String).flatMap { iso.date(from: $0) } ?? Date.distantPast
        switch obj["subtype"] as? String {
        case "turn_duration":
            if let ms = (obj["durationMs"] as? NSNumber)?.doubleValue {
                turns.append(TurnRecord(time: time, session: session, project: project, seconds: ms / 1000))
            }
        case "compact_boundary":
            let meta = obj["compactMetadata"] as? [String: Any]
            compactions.append(CompactionRecord(time: time, session: session, project: project,
                                                automatic: (meta?["trigger"] as? String) != "manual",
                                                tokensBefore: (meta?["preTokens"] as? NSNumber)?.intValue ?? 0))
        default: break
        }
    }

    /// Nothing shows more than 30 days: once an hour, drop what is older than 35, so a Maestro left open for weeks
    /// doesn't keep every record it ever read (memory, and the sorts and totals redone at each scan).
    static let keepDays = 35.0
    private var lastPrune = Date.distantPast

    private func pruneIfDue(now: Date) {
        guard now.timeIntervalSince(lastPrune) > 3600 else { return }
        lastPrune = now
        let cutoff = now.addingTimeInterval(-Self.keepDays * 86400)
        guard records.contains(where: { $0.time < cutoff }) || tools.contains(where: { $0.time < cutoff }) else { return }
        var newIndex: [Int: Int] = [:]
        var kept: [UsageRecord] = []
        kept.reserveCapacity(records.count)
        for (i, r) in records.enumerated() where r.time >= cutoff {
            newIndex[i] = kept.count
            kept.append(r)
        }
        records = kept
        recordIndex = recordIndex.compactMapValues { newIndex[$0] }
        tools.removeAll { $0.time < cutoff }
        turns.removeAll { $0.time < cutoff }
        compactions.removeAll { $0.time < cutoff }
        errors.removeAll { $0.time < cutoff }
    }

    private func rebuildSessions() {
        var s: [String: SessionInfo] = [:]
        for r in records {
            var info = s[r.session] ?? SessionInfo(id: r.session, project: r.project, title: titles[r.session], first: r.time, last: r.time)
            info.first = min(info.first, r.time)
            info.last = max(info.last, r.time)
            info.tokens += r.tokens
            info.output += r.output
            info.messages += 1
            info.model = r.model
            s[r.session] = info
        }
        for t in tools { s[t.session]?.toolCalls += 1 }
        for (k, v) in titles { s[k]?.title = v }
        sessions = s
    }
}
