import Foundation

/// Git numbers for "Lines changed today" (Activity panel). Loaded by the project's `GitModel` with its refresh,
/// so every panel showing the project shares one computation.
struct WorkToday: Equatable {
    var commits = 0
    var committedAdded = 0, committedRemoved = 0
    var uncommittedAdded = 0, uncommittedRemoved = 0
    var uncommittedFiles = 0
    /// Oldest change not committed yet (file modification time, not before the last commit).
    var uncommittedSince: Date?

    var isStale: Bool {
        guard let s = uncommittedSince else { return false }
        return Date().timeIntervalSince(s) > 3600 && uncommittedAdded + uncommittedRemoved >= 100
    }

    /// Only the project folder counts, even when it is a subfolder of the repository: log and diff are limited to
    /// `.`, and the diff's paths are made folder-relative (`--relative`) so their files can be found.
    static func load(project: String) async -> WorkToday {
        var w = WorkToday()
        let midnight = ISO8601DateFormatter().string(from: Calendar.current.startOfDay(for: Date()))
        async let logRun = Git.run(["log", "--since=\(midnight)", "--numstat", "--format=@%h", "--", "."], in: project)
        async let diffRun = Git.run(["diff", "HEAD", "--numstat", "-z", "--relative", "--", "."], in: project)
        async let untrackedRun = Git.run(["ls-files", "-z", "--others", "--exclude-standard"], in: project)
        async let lastRun = Git.run(["log", "-1", "--format=%ct"], in: project)
        let (log, diff, untracked, last) = await (logRun, diffRun, untrackedRun, lastRun)
        // Only the numbers are read here, so a path with odd characters can't confuse it.
        for line in log.out.split(separator: "\n") {
            if line.hasPrefix("@") { w.commits += 1; continue }
            let f = line.split(separator: "\t")
            if f.count >= 2 { w.committedAdded += Int(f[0]) ?? 0; w.committedRemoved += Int(f[1]) ?? 0 }
        }
        let changed = GitModel.parseNumstat(diff.out)
        for (a, r) in changed.values { w.uncommittedAdded += a ?? 0; w.uncommittedRemoved += r ?? 0 }
        let paths = Array(changed.keys) + Git.records(untracked.out).map(String.init)
        w.uncommittedFiles = paths.count
        let lastCommit = Double(last.out.trimmingCharacters(in: .whitespacesAndNewlines)).map { Date(timeIntervalSince1970: $0) } ?? .distantPast
        let mtimes = await Task.detached(priority: .utility) {
            let fm = FileManager.default
            return paths.prefix(500).compactMap {
                (try? fm.attributesOfItem(atPath: (project as NSString).appendingPathComponent($0)))?[.modificationDate] as? Date
            }
        }.value
        if let oldest = mtimes.min() { w.uncommittedSince = max(oldest, lastCommit) }
        return w
    }
}
