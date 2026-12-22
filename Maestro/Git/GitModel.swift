import Foundation

struct GitFileChange: Identifiable, Hashable {
    var id: String { (staged ? "S:" : "W:") + path }
    var path: String
    var code: String          // e.g. "M", "A", "D", "R", "?"
    var staged: Bool
    var added: Int?
    var removed: Int?
}

struct GitBranch: Identifiable, Hashable {
    var id: String { name }
    var name: String
    var upstream: String
    var track: String         // "[ahead 1, behind 2]"
    var date: String
    var isCurrent: Bool
}

struct GitCommit: Identifiable, Hashable {
    var id: String { hash }
    var hash: String
    var short: String
    var author: String
    var date: String
    var refs: String
    var subject: String
}

struct GitCommitFile: Identifiable, Hashable {
    var id: String { path }
    var path: String
    var added: Int?
    var removed: Int?
}

/// Runs git commands in the background.
enum Git {
    @discardableResult
    static func run(_ args: [String], in dir: String) async -> (out: String, err: String, code: Int32) {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                cont.resume(returning: runSync(args, in: dir))
            }
        }
    }

    static func runSync(_ args: [String], in dir: String) -> (out: String, err: String, code: Int32) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = ["-C", dir, "-c", "core.quotepath=off", "-c", "color.ui=false"] + args
        var env = ProcessInfo.processInfo.environment
        env["GIT_TERMINAL_PROMPT"] = "0"
        env["GIT_OPTIONAL_LOCKS"] = "0"     // read commands don't take the index lock
        p.environment = env
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        do { try p.run() } catch { return ("", error.localizedDescription, -1) }
        // Read before waiting so large outputs don't block the pipe.
        let o = out.fileHandleForReading.readDataToEndOfFile()
        let e = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (String(decoding: o, as: UTF8.self), String(decoding: e, as: UTF8.self), p.terminationStatus)
    }
}

@MainActor @Observable
final class GitModel {
    let root: String
    private(set) var isRepo = true
    private(set) var branch = ""
    private(set) var upstream = ""
    private(set) var ahead = 0
    private(set) var behind = 0
    private(set) var changes: [GitFileChange] = []
    private(set) var branches: [GitBranch] = []
    private(set) var commits: [GitCommit] = []
    private(set) var lastRefresh: Date?
    var actionOutput: String?
    var isBusy = false
    @ObservationIgnored private var refreshing = false
    @ObservationIgnored private var pending = false

    init(root: String) { self.root = root }

    var stagedCount: Int { changes.filter(\.staged).count }
    var totalAdded: Int { changes.compactMap(\.added).reduce(0, +) }
    var totalRemoved: Int { changes.compactMap(\.removed).reduce(0, +) }

    func refresh() {
        if refreshing { pending = true; return }
        refreshing = true
        Task {
            await load()
            refreshing = false
            if pending { pending = false; refresh() }
        }
    }

    private func load() async {
        let status = await Git.run(["status", "--porcelain=v1", "-b"], in: root)
        guard status.code == 0 else { isRepo = false; lastRefresh = Date(); return }
        isRepo = true
        async let unstagedNum = Git.run(["diff", "--numstat"], in: root)
        async let stagedNum = Git.run(["diff", "--cached", "--numstat"], in: root)
        async let br = Git.run(["for-each-ref", "refs/heads", "--sort=-committerdate",
                                "--format=%(refname:short)%1f%(upstream:short)%1f%(upstream:track)%1f%(committerdate:relative)%1f%(HEAD)"], in: root)
        async let log = Git.run(["log", "-n", "150", "--date=relative",
                                 "--pretty=format:%H%x1f%h%x1f%an%x1f%ad%x1f%D%x1f%s%x1e"], in: root)
        let (u, s, b, l) = await (unstagedNum, stagedNum, br, log)

        parseStatus(status.out, unstaged: parseNumstat(u.out), staged: parseNumstat(s.out))
        branches = b.out.split(separator: "\n").map { line in
            let f = line.split(separator: "\u{1f}", omittingEmptySubsequences: false).map(String.init)
            return GitBranch(name: f[safe: 0] ?? "", upstream: f[safe: 1] ?? "", track: f[safe: 2] ?? "",
                             date: f[safe: 3] ?? "", isCurrent: (f[safe: 4] ?? "") == "*")
        }
        commits = l.out.split(separator: "\u{1e}").compactMap { rec in
            let f = rec.trimmingCharacters(in: .newlines).split(separator: "\u{1f}", omittingEmptySubsequences: false).map(String.init)
            guard f.count >= 6 else { return nil }
            return GitCommit(hash: f[0], short: f[1], author: f[2], date: f[3], refs: f[4], subject: f[5])
        }
        lastRefresh = Date()
    }

    private func parseNumstat(_ s: String) -> [String: (Int?, Int?)] {
        var m: [String: (Int?, Int?)] = [:]
        for line in s.split(separator: "\n") {
            let f = line.split(separator: "\t", maxSplits: 2).map(String.init)
            guard f.count == 3 else { continue }
            var path = f[2]
            if let r = path.range(of: " => ") { path = renamedTarget(path, arrow: r) }
            m[path] = (Int(f[0]), Int(f[1]))
        }
        return m
    }

    private func renamedTarget(_ p: String, arrow: Range<String.Index>) -> String {
        // "dir/{old => new}/x" or "old => new"
        if let open = p.firstIndex(of: "{"), let close = p.firstIndex(of: "}") {
            let prefix = p[..<open], suffix = p[p.index(after: close)...]
            let inner = p[p.index(after: open)..<close]
            let new = inner.components(separatedBy: " => ").last ?? ""
            return (prefix + new + suffix).replacingOccurrences(of: "//", with: "/")
        }
        return String(p[arrow.upperBound...])
    }

    private func parseStatus(_ s: String, unstaged: [String: (Int?, Int?)], staged: [String: (Int?, Int?)]) {
        var list: [GitFileChange] = []
        for line in s.split(separator: "\n").map(String.init) {
            if line.hasPrefix("## ") {
                parseBranchLine(String(line.dropFirst(3)))
                continue
            }
            guard line.count > 3 else { continue }
            let x = line[line.startIndex], y = line[line.index(after: line.startIndex)]
            var path = String(line.dropFirst(3))
            if let r = path.range(of: " -> ") { path = String(path[r.upperBound...]) }
            if path.hasPrefix("\""), path.hasSuffix("\"") { path = String(path.dropFirst().dropLast()) }
            if x == "?" {
                list.append(GitFileChange(path: path, code: "?", staged: false))
                continue
            }
            if x != " " {
                let n = staged[path]
                list.append(GitFileChange(path: path, code: String(x), staged: true, added: n?.0, removed: n?.1))
            }
            if y != " " {
                let n = unstaged[path]
                list.append(GitFileChange(path: path, code: String(y), staged: false, added: n?.0, removed: n?.1))
            }
        }
        changes = list
    }

    private func parseBranchLine(_ s: String) {
        // "main...origin/main [ahead 1, behind 2]" or "No commits yet on main" or "HEAD (no branch)"
        var head = s
        ahead = 0; behind = 0; upstream = ""
        if let b = head.range(of: " [") {
            let track = head[b.upperBound...].dropLast()
            for part in track.split(separator: ",") {
                let t = part.trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("ahead ") { ahead = Int(t.dropFirst(6)) ?? 0 }
                if t.hasPrefix("behind ") { behind = Int(t.dropFirst(7)) ?? 0 }
            }
            head = String(head[..<b.lowerBound])
        }
        if let dots = head.range(of: "...") {
            upstream = String(head[dots.upperBound...])
            head = String(head[..<dots.lowerBound])
        }
        if head.hasPrefix("No commits yet on ") { head = String(head.dropFirst(18)) }
        branch = head
    }

    // MARK: Details

    func diff(for change: GitFileChange) async -> String {
        if change.code == "?" {
            let url = URL(fileURLWithPath: root).appendingPathComponent(change.path)
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                return "New folder (untracked): \(change.path)"
            }
            let text = (try? String(contentsOf: url, encoding: .utf8)) ?? "(binary or unreadable file)"
            return "New file (untracked)\n" + text.split(separator: "\n", omittingEmptySubsequences: false).map { "+" + $0 }.joined(separator: "\n")
        }
        let args = change.staged ? ["diff", "--cached", "--", change.path] : ["diff", "--", change.path]
        return await Git.run(args, in: root).out
    }

    func files(of commit: GitCommit) async -> [GitCommitFile] {
        let r = await Git.run(["show", "--numstat", "--format=", commit.hash], in: root)
        return parseNumstat(r.out).map { GitCommitFile(path: $0.key, added: $0.value.0, removed: $0.value.1) }
            .sorted { $0.path < $1.path }
    }

    func commitMessage(_ commit: GitCommit) async -> String {
        await Git.run(["show", "-s", "--format=%B%n%an <%ae>%n%ad", "--date=format:%Y-%m-%d %H:%M", commit.hash], in: root).out
    }

    func diff(of commit: GitCommit, path: String) async -> String {
        await Git.run(["show", "--format=", commit.hash, "--", path], in: root).out
    }

    // MARK: Actions

    func stage(_ c: GitFileChange) { act(["add", "--", c.path]) }
    func unstage(_ c: GitFileChange) { act(["restore", "--staged", "--", c.path]) }
    func stageAll() { act(["add", "-A"]) }
    func unstageAll() { act(["reset", "-q"]) }
    func commit(message: String) { act(["commit", "-m", message], show: true) }
    func checkout(_ b: GitBranch) { act(["switch", b.name], show: true) }
    func fetch() { act(["fetch", "--all", "--prune"], show: true) }
    func pull() { act(["pull", "--ff-only"], show: true) }
    func push() { act(upstream.isEmpty ? ["push", "-u", "origin", branch] : ["push"], show: true) }

    private func act(_ args: [String], show: Bool = false) {
        isBusy = true
        Task {
            let r = await Git.run(args, in: root)
            isBusy = false
            let text = (r.out + r.err).trimmingCharacters(in: .whitespacesAndNewlines)
            if show || r.code != 0 {
                actionOutput = "$ git \(args.joined(separator: " "))\n" + (text.isEmpty ? "(done)" : text)
            }
            refresh()
        }
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
