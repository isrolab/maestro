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

    /// Commands that talk to a remote or run hooks get more time than local reads.
    static func timeout(for args: [String]) -> TimeInterval {
        ["fetch", "pull", "push", "commit", "clone"].contains(args.first ?? "") ? 120 : 30
    }

    /// `diff` and `show` never run external diff drivers or text converters configured in the repository
    /// (a cloned repo's .git/config or .gitattributes could point them at any program), and no git command
    /// starts a filesystem monitor.
    static func arguments(_ args: [String], in dir: String) -> [String] {
        var a = args
        if let first = a.first, first == "diff" || first == "show" {
            a.insert(contentsOf: ["--no-ext-diff", "--no-textconv"], at: 1)
        }
        return ["-C", dir, "-c", "core.quotepath=off", "-c", "color.ui=false", "-c", "core.fsmonitor=false"] + a
    }

    static func runSync(_ args: [String], in dir: String) -> (out: String, err: String, code: Int32) {
        var env = ProcessInfo.processInfo.environment
        env["GIT_TERMINAL_PROMPT"] = "0"
        env["GIT_OPTIONAL_LOCKS"] = "0"     // read commands don't take the index lock
        let r = Shell.run(executable: "/usr/bin/git", args: arguments(args, in: dir), env: env, timeout: timeout(for: args))
        return (r.out, r.err, r.timedOut ? -2 : r.status)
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
    /// The project's folder inside the repository ("" at the top, "app/" in a subfolder).
    @ObservationIgnored private var prefix = ""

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
        // The project can be a subfolder of the repository. Paths are kept relative to the project (as the
        // Code panel's file rows and every git command run in it expect), and only the project's changes are listed:
        // `status` limited to "." with the subfolder prefix removed, `diff --relative`.
        let status = await Git.run(["status", "--porcelain=v1", "-b", "--", "."], in: root)
        guard status.code == 0 else { isRepo = false; lastRefresh = Date(); return }
        isRepo = true
        prefix = await Git.run(["rev-parse", "--show-prefix"], in: root).out.trimmingCharacters(in: .newlines)
        async let unstagedNum = Git.run(["diff", "--relative", "--numstat"], in: root)
        async let stagedNum = Git.run(["diff", "--cached", "--relative", "--numstat"], in: root)
        async let br = Git.run(["for-each-ref", "refs/heads", "--sort=-committerdate",
                                "--format=%(refname:short)%1f%(upstream:short)%1f%(upstream:track)%1f%(committerdate:relative)%1f%(HEAD)"], in: root)
        async let log = Git.run(["log", "-n", "150", "--date=relative",
                                 "--pretty=format:%H%x1f%h%x1f%an%x1f%ad%x1f%D%x1f%s%x1e"], in: root)
        let (u, s, b, l) = await (unstagedNum, stagedNum, br, log)

        let st = Self.parseStatus(status.out, prefix: prefix, unstaged: Self.parseNumstat(u.out), staged: Self.parseNumstat(s.out))
        branch = st.branch; upstream = st.upstream; ahead = st.ahead; behind = st.behind; changes = st.changes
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

    nonisolated static func parseNumstat(_ s: String) -> [String: (Int?, Int?)] {
        var m: [String: (Int?, Int?)] = [:]
        for line in s.split(separator: "\n") {
            let f = line.split(separator: "\t", maxSplits: 2).map(String.init)
            guard f.count == 3 else { continue }
            var path = f[2]
            if path.contains(" => ") { path = renamedTarget(path) }
            m[path] = (Int(f[0]), Int(f[1]))
        }
        return m
    }

    /// The new path of a numstat rename: "dir/{old => new}/x" or "old => new".
    nonisolated static func renamedTarget(_ p: String) -> String {
        guard let arrow = p.range(of: " => ") else { return p }
        if let open = p.firstIndex(of: "{"), let close = p.firstIndex(of: "}"), open < close {
            let prefix = p[..<open], suffix = p[p.index(after: close)...]
            let inner = p[p.index(after: open)..<close]
            let new = inner.components(separatedBy: " => ").last ?? ""
            return (prefix + new + suffix).replacingOccurrences(of: "//", with: "/")
        }
        return String(p[arrow.upperBound...])
    }

    /// What `git status --porcelain=v1 -b` says, paths relative to the project folder.
    struct Status: Equatable {
        var branch = ""
        var upstream = ""
        var ahead = 0
        var behind = 0
        var changes: [GitFileChange] = []
    }

    /// `prefix`: the project's folder inside the repository ("" at the top), removed from the paths.
    nonisolated static func parseStatus(_ s: String, prefix: String, unstaged: [String: (Int?, Int?)],
                                        staged: [String: (Int?, Int?)]) -> Status {
        var st = Status()
        for line in s.split(separator: "\n").map(String.init) {
            if line.hasPrefix("## ") {
                parseBranchLine(String(line.dropFirst(3)), into: &st)
                continue
            }
            guard line.count > 3 else { continue }
            let x = line[line.startIndex], y = line[line.index(after: line.startIndex)]
            var path = String(line.dropFirst(3))
            if let r = path.range(of: " -> ") { path = String(path[r.upperBound...]) }
            if path.hasPrefix("\""), path.hasSuffix("\""), path.count >= 2 { path = String(path.dropFirst().dropLast()) }
            if !prefix.isEmpty, path.hasPrefix(prefix) { path = String(path.dropFirst(prefix.count)) }
            if x == "?" {
                st.changes.append(GitFileChange(path: path, code: "?", staged: false))
                continue
            }
            if x != " " {
                let n = staged[path]
                st.changes.append(GitFileChange(path: path, code: String(x), staged: true, added: n?.0, removed: n?.1))
            }
            if y != " " {
                let n = unstaged[path]
                st.changes.append(GitFileChange(path: path, code: String(y), staged: false, added: n?.0, removed: n?.1))
            }
        }
        return st
    }

    nonisolated private static func parseBranchLine(_ s: String, into st: inout Status) {
        // "main...origin/main [ahead 1, behind 2]" or "No commits yet on main" or "HEAD (no branch)"
        var head = s
        if let b = head.range(of: " [") {
            let track = head[b.upperBound...].dropLast()
            for part in track.split(separator: ",") {
                let t = part.trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("ahead ") { st.ahead = Int(t.dropFirst(6)) ?? 0 }
                if t.hasPrefix("behind ") { st.behind = Int(t.dropFirst(7)) ?? 0 }
            }
            head = String(head[..<b.lowerBound])
        }
        if let dots = head.range(of: "...") {
            st.upstream = String(head[dots.upperBound...])
            head = String(head[..<dots.lowerBound])
        }
        if head.hasPrefix("No commits yet on ") { head = String(head.dropFirst(18)) }
        st.branch = head
    }

    // MARK: Details

    func diff(for change: GitFileChange) async -> String {
        if change.code == "?" {
            let url = URL(fileURLWithPath: root).appendingPathComponent(change.path)
            return await Task.detached(priority: .userInitiated) { Self.untrackedPreview(url, path: change.path) }.value
        }
        let args = change.staged ? ["diff", "--cached", "--", change.path] : ["diff", "--", change.path]
        return await Git.run(args, in: root).out
    }

    /// An untracked file shown as all added lines: at most 256 KB of it, and no content for binary files.
    nonisolated static func untrackedPreview(_ url: URL, path: String, limit: Int = 256 * 1024) -> String {
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
            return "New folder (untracked): \(path)"
        }
        guard let h = try? FileHandle(forReadingFrom: url) else { return "New file (untracked)\n(unreadable file)" }
        defer { try? h.close() }
        let data = (try? h.read(upToCount: limit + 1)) ?? Data()
        if data.contains(0) { return "New file (untracked)\n(binary file, not shown)" }
        let truncated = data.count > limit
        var text = String(decoding: data.prefix(limit), as: UTF8.self)
        if truncated, let lastNL = text.lastIndex(of: "\n") { text = String(text[..<lastNL]) }
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false).map { "+" + $0 }
        if truncated { lines.append("… (only the first \(limit / 1024) KB are shown)") }
        return "New file (untracked)\n" + lines.joined(separator: "\n")
    }

    func files(of commit: GitCommit) async -> [GitCommitFile] {
        let r = await Git.run(["show", "--numstat", "--format=", commit.hash], in: root)
        return Self.parseNumstat(r.out).map { GitCommitFile(path: $0.key, added: $0.value.0, removed: $0.value.1) }
            .sorted { $0.path < $1.path }
    }

    func diff(of commit: GitCommit, path: String) async -> String {
        // Commit file paths are relative to the repository's top, not to the project folder.
        await Git.run(["show", "--format=", commit.hash, "--", ":(top)" + path], in: root).out
    }

    // MARK: Actions

    func stage(_ c: GitFileChange) { act(["add", "--", c.path]) }
    func unstage(_ c: GitFileChange) { act(["restore", "--staged", "--", c.path]) }
    func stageAll() { act(["add", "-A", "--", "."]) }
    func unstageAll() { act(["reset", "-q", "--", "."]) }
    /// Returns whether the commit succeeded, so the message is kept when it fails (hook, missing identity…).
    /// In a repository subfolder the panel lists only the folder's changes, but `git commit` takes everything
    /// staged in the repository: refuse when files outside the folder are staged, rather than commit them unseen.
    func commit(message: String) async -> Bool {
        if !prefix.isEmpty {
            let staged = await Git.run(["diff", "--cached", "--name-only"], in: root).out
                .split(separator: "\n").map(String.init)
            let outside = Self.outsideFolder(staged, prefix: prefix)
            if !outside.isEmpty {
                actionOutput = "Not committed: \(outside.count) staged file\(outside.count == 1 ? " is" : "s are") outside "
                    + "this folder (\(prefix)) and would go into the same commit:\n"
                    + outside.prefix(8).joined(separator: "\n") + (outside.count > 8 ? "\n…" : "")
                    + "\nUnstage them (git restore --staged <file>) or commit from the repository's top folder."
                return false
            }
        }
        return await actNow(["commit", "-m", message], show: true)
    }

    /// Repository-relative paths that are not inside `prefix` ("app/").
    nonisolated static func outsideFolder(_ paths: [String], prefix: String) -> [String] {
        prefix.isEmpty ? [] : paths.filter { !$0.isEmpty && !$0.hasPrefix(prefix) }
    }
    func checkout(_ b: GitBranch) { act(["switch", b.name], show: true) }
    func fetch() { act(["fetch", "--all", "--prune"], show: true) }
    func pull() { act(["pull", "--ff-only"], show: true) }
    func push() {
        if upstream.isEmpty && branch.hasPrefix("HEAD") {
            actionOutput = "Not on a branch (detached HEAD): switch to a branch before pushing."
            return
        }
        act(upstream.isEmpty ? ["push", "-u", "origin", branch] : ["push"], show: true)
    }

    private func act(_ args: [String], show: Bool = false) {
        Task { await actNow(args, show: show) }
    }

    @discardableResult
    private func actNow(_ args: [String], show: Bool = false) async -> Bool {
        isBusy = true
        let r = await Git.run(args, in: root)
        isBusy = false
        let text = (r.out + r.err).trimmingCharacters(in: .whitespacesAndNewlines)
        if show || r.code != 0 {
            actionOutput = "$ git \(args.joined(separator: " "))\n" + (text.isEmpty ? "(done)" : text)
        }
        refresh()
        return r.code == 0
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
