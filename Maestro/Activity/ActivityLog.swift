import Foundation

/// A stretch of time a Maestro instance spent in one state.
struct StatusSpan: Codable, Identifiable {
    enum State: String, Codable { case working, waiting }
    var instance: UUID
    var name: String
    var project: String
    var state: State
    var start: Date
    var end: Date
    var id: String { "\(instance)-\(start.timeIntervalSince1970)" }
    var seconds: Double { end.timeIntervalSince(start) }
}

/// Claude stopped to ask for permission.
struct PermissionEvent: Codable, Identifiable {
    var id = UUID()
    var time: Date
    var instanceName: String
    var project: String
    var tool: String
    /// What was asked for: a command, a file, a URL.
    var detail: String
    /// The allow-list rule that would cover it, e.g. `Bash(npm test:*)`.
    var rule: String
}

/// What one session did, written when it ends.
struct SessionSummary: Codable, Identifiable {
    var id: String          // session id
    var instanceName: String
    var title: String?
    var project: String
    var start: Date
    var end: Date
    var tokens: Int
    var files: [String]
    var commits: Int
    var linesAdded: Int
    var linesRemoved: Int
    var duration: TimeInterval { end.timeIntervalSince(start) }
}

/// Activity of Maestro's own instances, kept 30 days in activity.json.
@MainActor @Observable
final class ActivityLog {
    private(set) var spans: [StatusSpan] = []
    private(set) var permissions: [PermissionEvent] = []
    private(set) var summaries: [SessionSummary] = []
    /// Rules you added from Maestro, so the list can show them as allowed.
    private(set) var allowedRules: Set<String> = []
    @ObservationIgnored private(set) var dirty = false
    /// Where the log is kept; nil keeps it in memory only (tests).
    @ObservationIgnored private let url: URL?

    private struct Stored: Codable {
        var spans: [StatusSpan]
        var permissions: [PermissionEvent]
        var summaries: [SessionSummary]
        var allowedRules: [String]?
    }

    init(url: URL? = AppPaths.activity) {
        self.url = url
        if let url, let s = StoredFile.load(Stored.self, from: url) {
            spans = s.spans; permissions = s.permissions; summaries = s.summaries
            allowedRules = Set(s.allowedRules ?? [])
        }
    }

    func addSpan(_ span: StatusSpan) {
        guard span.seconds >= 1 else { return }
        spans.append(span)
        dirty = true
    }

    func addPermission(_ e: PermissionEvent) {
        permissions.append(e)
        dirty = true
    }

    func addSummary(_ s: SessionSummary) {
        summaries.removeAll { $0.id == s.id }
        summaries.append(s)
        dirty = true
        save()
    }

    func markAllowed(_ rule: String) {
        allowedRules.insert(rule)
        dirty = true
        save()
    }

    /// Writes the file if something changed; drops entries older than 30 days. Stays dirty when the write
    /// fails, so the next save tries again.
    func save(now: Date = Date()) {
        guard dirty else { return }
        let cutoff = now.addingTimeInterval(-30 * 86400)
        spans.removeAll { $0.end < cutoff }
        permissions.removeAll { $0.time < cutoff }
        summaries.removeAll { $0.end < cutoff }
        guard let url else { dirty = false; return }
        let s = Stored(spans: spans, permissions: permissions, summaries: summaries, allowedRules: Array(allowedRules))
        if StoredFile.save(s, to: url) { dirty = false }
    }
}

/// The latest status line data of every Claude Code session that reported one
/// (Maestro's instances always; your other sessions when tracking all sessions).
struct LiveSession {
    var id: String
    var project: String
    var updatedAt: Date
    var linesAdded: Int
    var linesRemoved: Int
    var contextPercent: Double?
}

@MainActor @Observable
final class LiveSessions {
    private(set) var byID: [String: LiveSession] = [:]
    @ObservationIgnored private var mtimes: [String: Date] = [:]
    /// File path → the session id read from it, to forget sessions whose file is gone.
    @ObservationIgnored private var sessionByPath: [String: String] = [:]
    @ObservationIgnored private let folder: URL

    /// `folder`: a temporary one in tests.
    init(folder: URL = AppPaths.sessionStatus) {
        self.folder = folder
    }

    /// Reads the session files that changed. Returns their payloads (for plan usage).
    @discardableResult
    func poll(now: Date = Date()) -> [(Date, [String: Any])] {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey]) else { return [] }
        var payloads: [(Date, [String: Any])] = []
        let old = now.addingTimeInterval(-30 * 86400)
        var present: Set<String> = []
        for url in urls where url.pathExtension == "json" {
            guard let mtime = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate else { continue }
            if mtime < old { try? fm.removeItem(at: url); continue }
            present.insert(url.path)
            if mtimes[url.path] == mtime { continue }
            mtimes[url.path] = mtime
            guard let data = try? Data(contentsOf: url),
                  let obj = readJSONObject(data),
                  let sid = obj["session_id"] as? String else { continue }
            sessionByPath[url.path] = sid
            let cost = obj["cost"] as? [String: Any]
            let ws = obj["workspace"] as? [String: Any]
            let project = ws?["project_dir"] as? String ?? ws?["current_dir"] as? String ?? obj["cwd"] as? String ?? ""
            let ctx = (obj["context_window"] as? [String: Any])?["used_percentage"] as? NSNumber
            byID[sid] = LiveSession(id: sid, project: project, updatedAt: mtime,
                                    linesAdded: (cost?["total_lines_added"] as? NSNumber)?.intValue ?? 0,
                                    linesRemoved: (cost?["total_lines_removed"] as? NSNumber)?.intValue ?? 0,
                                    contextPercent: ctx?.doubleValue)
            payloads.append((mtime, obj))
        }
        // Files removed (pruned, or by hand): forget their sessions.
        for path in mtimes.keys where !present.contains(path) {
            mtimes[path] = nil
            if let sid = sessionByPath.removeValue(forKey: path), byID[sid] != nil { byID[sid] = nil }
        }
        return payloads.sorted { $0.0 < $1.0 }
    }

    /// Lines changed by Claude in sessions active since `date`, optionally in one project.
    func lines(since date: Date, project: String?) -> (added: Int, removed: Int, sessions: Int) {
        var a = 0, r = 0, n = 0
        for s in byID.values where s.updatedAt >= date {
            if let project, !(s.project == project || s.project.hasPrefix(project + "/")) { continue }
            a += s.linesAdded; r += s.linesRemoved; n += 1
        }
        return (a, r, n)
    }
}
