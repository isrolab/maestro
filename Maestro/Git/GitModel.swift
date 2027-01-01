import Foundation

struct GitFileChange: Identifiable, Hashable {
    var id: String { (staged ? "S:" : "W:") + path }
    var path: String
    var code: String          // e.g. "M", "A", "D", "R", "?"
    var staged: Bool
    var added: Int?
    var removed: Int?
    /// A renamed or copied file's path before, from the repository's top.
    var from: String?
}

struct GitBranch: Identifiable, Hashable {
    var id: String { name }
    var name: String
    var upstream: String
    var track: String         // "[ahead 1, behind 2]"
    var date: String
    var isCurrent: Bool
    /// The other folder (git worktree) this branch is open in: git refuses to switch to it here.
    var worktree: String?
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
    /// `Git.run`'s exit code when git was stopped after its timeout (it didn't answer).
    static let timedOutCode: Int32 = -2

    /// Whether git really runs here. Without the Command Line Tools, /usr/bin/git is a stub that only offers to
    /// install them (`xcode-select -p` fails): it is never run then. Checked once; blocking, so read it off the
    /// main thread (`checkAvailable()`).
    static let isAvailable: Bool = {
        guard FileManager.default.isExecutableFile(atPath: "/usr/bin/git") else { return false }
        let r = Shell.run(executable: "/usr/bin/xcode-select", args: ["-p"], timeout: 10)
        let dir = r.out.trimmingCharacters(in: .whitespacesAndNewlines)
        return r.status == 0 && !r.timedOut && !dir.isEmpty && FileManager.default.fileExists(atPath: dir)
    }()

    static func checkAvailable() async -> Bool {
        await Task.detached(priority: .utility) { Git.isAvailable }.value
    }

    static let unavailableMessage = "git is not available on this Mac: install the Command Line Tools "
        + "(xcode-select --install in Terminal), then reopen the project."

    @discardableResult
    static func run(_ args: [String], in dir: String, literal: Bool = true) async -> (out: String, err: String, code: Int32) {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                cont.resume(returning: runSync(args, in: dir, literal: literal))
            }
        }
    }

    /// What you ask for gets ten minutes: hooks, a big repository or a slow network can take that long, and stopping git
    /// halfway would leave the work half done. What Maestro reads by itself gets 30 s.
    static func timeout(for args: [String]) -> TimeInterval {
        ["add", "restore", "reset", "switch", "commit", "fetch", "pull", "push", "clone"].contains(args.first ?? "") ? 600 : 30
    }

    /// `diff`, `show` and `log` never run external diff drivers or text converters configured in the repository
    /// (a cloned repo's .git/config or .gitattributes could point them at any program), and no git command
    /// starts a filesystem monitor or a signature check; changes inside submodules aren't looked for (their own settings
    /// would apply). The repository's filters: `GitSafety`. Paths are literal (`--literal-pathspecs`: `*`, `?` and `[` in a file name are
    /// not patterns) unless `literal` is false, for a pathspec with magic such as `:(top,literal)path`.
    static func arguments(_ args: [String], in dir: String, literal: Bool = true) -> [String] {
        var a = args
        if let first = a.first, ["diff", "show", "log"].contains(first) {
            a.insert(contentsOf: ["--no-ext-diff", "--no-textconv"], at: 1)
        }
        if GitSafety.readsWorkingTree(a.first) { a.insert("--ignore-submodules=dirty", at: 1) }
        return ["-C", dir, "-c", "core.quotepath=off", "-c", "color.ui=false", "-c", "core.fsmonitor=false", "-c", "log.showSignature=false"]
            + (literal ? ["--literal-pathspecs"] : []) + a
    }

    /// With the login shell's PATH: opened from the Dock, the app's own has no Homebrew or Node, and the hooks,
    /// git-lfs, gpg and credential helpers that git starts weren't found, though they work in a terminal.
    static func environment(login: LoginEnvironment = .shared) -> [String: String] {
        var env = login.environmentForTools
        env["GIT_TERMINAL_PROMPT"] = "0"
        env["GIT_OPTIONAL_LOCKS"] = "0"     // read commands don't take the index lock
        return env
    }

    static func runSync(_ args: [String], in dir: String, literal: Bool = true,
                        login: LoginEnvironment = .shared) -> (out: String, err: String, code: Int32) {
        var env = environment(login: login)
        // `show` and `log` read no working file, but may fetch what a partial clone lacks.
        if GitSafety.readsWorkingTree(args.first) || args.first == "show" || args.first == "log" {
            let own = Shell.run(executable: "/usr/bin/git", args: ["-C", dir, "config", "--show-scope", "-z", "--get-regexp", GitSafety.pattern], env: env)
            env.merge(GitSafety.overrides(own.out).environment) { _, new in new }
        }
        let r = Shell.run(executable: "/usr/bin/git", args: arguments(args, in: dir, literal: literal), env: env,
                          timeout: timeout(for: args))
        return (r.out, r.err, r.timedOut ? timedOutCode : r.status)
    }

    /// The records of a `-z` output (NUL-terminated), without the empty one after the last NUL.
    nonisolated static func records(_ s: String) -> [Substring] {
        var r = s.split(separator: "\0", omittingEmptySubsequences: false)
        if r.last?.isEmpty == true { r.removeLast() }
        return r
    }
}

@MainActor @Observable
final class GitModel {
    let root: String
    private(set) var isRepo = true
    /// Why git shows nothing or old figures: git isn't installed, or the last `status` didn't answer in time.
    private(set) var problem: String?
    private(set) var branch = ""
    private(set) var isDetached = false
    private(set) var upstream = ""
    private(set) var ahead = 0
    private(set) var behind = 0
    private(set) var changes: [GitFileChange] = []
    private(set) var branches: [GitBranch] = []
    private(set) var commits: [GitCommit] = []
    private(set) var lastRefresh: Date?
    /// Lines committed and not committed today (the Activity panel), loaded with the git refresh while a panel
    /// shows it, at most every 15 s.
    private(set) var work = WorkToday()
    var actionOutput: String?
    /// The commit message being written: kept while the panel is closed or shows another project.
    var draft = "" { didSet { Self.drafts[root] = draft.isEmpty ? nil : draft } }
    private static var drafts: [String: String] = [:]
    /// An action has been running for a moment (`busyAfter`): the panel's buttons wait for it.
    private(set) var isBusy = false
    /// Staging a file takes a few hundredths of a second: greying the buttons out each time would only flicker.
    private static let busyAfter = Duration.milliseconds(300)
    /// The actions running or waiting: one at a time (git locks its index), in the order you asked, each only once.
    @ObservationIgnored private var queue: [[String]] = []
    @ObservationIgnored private var committing = false
    @ObservationIgnored private var lastAction: Task<Bool, Never>?
    @ObservationIgnored private var refreshing = false
    @ObservationIgnored private var pending = false
    /// The project's folder inside the repository ("" at the top, "app/" in a subfolder).
    @ObservationIgnored private var prefix = ""
    @ObservationIgnored private var workViewers = 0
    @ObservationIgnored private var workLoadedAt: Date?

    init(root: String) {
        self.root = root
        draft = Self.drafts[root] ?? ""
    }

    var totalAdded: Int { changes.compactMap(\.added).reduce(0, +) }
    var totalRemoved: Int { changes.compactMap(\.removed).reduce(0, +) }

    /// A panel showing `work` appeared or went away: `work` is only loaded while one shows it.
    func showsWork(_ shown: Bool) {
        workViewers = max(0, workViewers + (shown ? 1 : -1))
        if shown && workViewers == 1 { workLoadedAt = nil; refresh() }
    }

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
        guard await Git.checkAvailable() else {
            isRepo = false; problem = Git.unavailableMessage; lastRefresh = Date()
            return
        }
        // The project can be a subfolder of the repository. Paths are kept relative to the project (as the
        // Code panel's file rows and every git command run in it expect), and only the project's changes are listed:
        // `status` limited to "." with the subfolder prefix removed, `diff --relative`.
        let status = await Git.run(["status", "--porcelain=v1", "-z", "-b", "--", "."], in: root)
        if status.code == Git.timedOutCode {
            // Slow (a huge repository, a network volume): keep what is shown rather than say "not a repository".
            problem = "git status didn't answer within \(Int(Git.timeout(for: ["status"]))) s: the figures may be out of date."
            lastRefresh = Date()
            return
        }
        guard status.code == 0 else { isRepo = false; problem = nil; lastRefresh = Date(); return }
        isRepo = true
        problem = nil
        prefix = await Git.run(["rev-parse", "--show-prefix"], in: root).out.trimmingCharacters(in: .newlines)
        async let unstagedNum = Git.run(["diff", "--relative", "--numstat", "-z"], in: root)
        async let stagedNum = Git.run(["diff", "--cached", "--relative", "--numstat", "-z"], in: root)
        async let br = Git.run(["for-each-ref", "refs/heads", "--sort=-committerdate",
                                "--format=%(refname:lstrip=2)%1f%(upstream:short)%1f%(upstream:track)%1f%(committerdate:relative)%1f%(HEAD)%1f%(worktreepath)"], in: root)
        async let log = Git.run(["log", "-n", "150", "--date=relative",
                                 "--pretty=format:%H%x1f%h%x1f%an%x1f%ad%x1f%D%x1f%s%x1e"], in: root)
        let (u, s, b, l) = await (unstagedNum, stagedNum, br, log)

        let st = Self.parseStatus(status.out, prefix: prefix, unstaged: Self.parseNumstat(u.out), staged: Self.parseNumstat(s.out))
        branch = st.branch; isDetached = st.isDetached; upstream = st.upstream; ahead = st.ahead; behind = st.behind; changes = st.changes
        branches = b.out.split(separator: "\n").map { line in
            let f = line.split(separator: "\u{1f}", omittingEmptySubsequences: false).map(String.init)
            let isCurrent = f[safe: 4] == "*", folder = f[safe: 5] ?? ""
            return GitBranch(name: f[safe: 0] ?? "", upstream: f[safe: 1] ?? "", track: f[safe: 2] ?? "",
                             date: f[safe: 3] ?? "", isCurrent: isCurrent, worktree: isCurrent || folder.isEmpty ? nil : folder)
        }
        commits = l.out.split(separator: "\u{1e}").compactMap { rec in
            let f = rec.trimmingCharacters(in: .newlines).split(separator: "\u{1f}", omittingEmptySubsequences: false).map(String.init)
            guard f.count >= 6 else { return nil }
            return GitCommit(hash: f[0], short: f[1], author: f[2], date: f[3], refs: f[4], subject: f[5])
        }
        if workViewers > 0, workLoadedAt.map({ Date().timeIntervalSince($0) >= 15 }) ?? true {
            workLoadedAt = Date()
            work = await WorkToday.load(project: root)
        }
        lastRefresh = Date()
    }

    /// `git diff --numstat -z` (or `show --numstat -z`): path → (added, removed), nil for a binary file.
    /// A rename is "a\tr\t" followed by the old and the new path as records of their own: the new path is kept.
    nonisolated static func parseNumstat(_ s: String) -> [String: (Int?, Int?)] {
        var m: [String: (Int?, Int?)] = [:]
        let recs = Git.records(s)
        var i = 0
        while i < recs.count {
            // `show` starts the numstat after the (empty) commit message's newline.
            let rec = recs[i].drop { $0 == "\n" }
            i += 1
            let f = rec.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            guard f.count == 3 else { continue }
            var path = String(f[2])
            if path.isEmpty {
                guard i + 1 < recs.count else { break }
                path = String(recs[i + 1])
                i += 2
            }
            m[path] = (Int(f[0]), Int(f[1]))
        }
        return m
    }

    /// What `git status --porcelain=v1 -z -b` says, paths relative to the project folder.
    struct Status: Equatable {
        var branch = ""
        /// On a commit, not on a branch.
        var isDetached = false
        var upstream = ""
        var ahead = 0
        var behind = 0
        var changes: [GitFileChange] = []
    }

    /// `s`: the output of `git status --porcelain=v1 -z -b`. Each entry is "XY path", NUL-terminated, paths
    /// unquoted (tabs, newlines, quotes and " -> " are plain characters); a rename or copy is followed by its
    /// original path as a record of its own. `prefix`: the project's folder inside the repository ("" at the top),
    /// removed from the paths.
    nonisolated static func parseStatus(_ s: String, prefix: String, unstaged: [String: (Int?, Int?)],
                                        staged: [String: (Int?, Int?)]) -> Status {
        var st = Status()
        let recs = Git.records(s)
        var i = 0
        while i < recs.count {
            let rec = recs[i]
            i += 1
            if rec.hasPrefix("## ") {
                parseBranchLine(String(rec.dropFirst(3)), into: &st)
                continue
            }
            // Bytes, not characters: a combining mark at the start of a name would join the space before it.
            let bytes = Array(rec.utf8)
            guard bytes.count > 3, bytes[2] == UInt8(ascii: " ") else { continue }
            let x = Character(UnicodeScalar(bytes[0])), y = Character(UnicodeScalar(bytes[1]))
            var from: String?
            if "RC".contains(x) || "RC".contains(y) { from = recs[safe: i].map(String.init); i += 1 }    // the path before
            var path = String(decoding: bytes[3...], as: UTF8.self)
            if !prefix.isEmpty, path.hasPrefix(prefix) { path = String(path.dropFirst(prefix.count)) }
            if x == "?" {
                st.changes.append(GitFileChange(path: path, code: "?", staged: false))
                continue
            }
            if x == "!" { continue }
            // A merge conflict ("UU", "AA", "DU"…): one row, to be staged once solved.
            if x == "U" || y == "U" || (x == y && "AD".contains(x)) {
                let n = unstaged[path]
                st.changes.append(GitFileChange(path: path, code: "U", staged: false, added: n?.0, removed: n?.1))
                continue
            }
            if x != " " {
                let n = staged[path]
                st.changes.append(GitFileChange(path: path, code: String(x), staged: true, added: n?.0, removed: n?.1,
                                                from: "RC".contains(x) ? from : nil))
            }
            if y != " " {
                let n = unstaged[path]
                st.changes.append(GitFileChange(path: path, code: String(y), staged: false, added: n?.0, removed: n?.1,
                                                from: "RC".contains(y) ? from : nil))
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
        if head == "HEAD (no branch)" { st.isDetached = true }     // a branch's name has no space: "HEAD-fixes" is one
        if head.hasPrefix("No commits yet on ") { head = String(head.dropFirst(18)) }
        st.branch = head
    }

    // MARK: Details

    func diff(for change: GitFileChange) async -> String {
        if change.code == "?" {
            let url = URL(fileURLWithPath: root).appendingPathComponent(change.path)
            return await Task.detached(priority: .userInitiated) { Self.untrackedPreview(url, path: change.path) }.value
        }
        // Both paths of a rename, or the file would look all new.
        let args = ["diff"] + (change.staged ? ["--cached"] : []) + ["--"] + Self.pathspecs(change, prefix: prefix)
        return await Git.run(args, in: root, literal: false).out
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

    /// `commit`: its hash.
    func files(of commit: String) async -> [GitCommitFile] {
        let r = await Git.run(["show", "--numstat", "-z", "--format=", commit], in: root)
        return Self.parseNumstat(r.out).map { GitCommitFile(path: $0.key, added: $0.value.0, removed: $0.value.1) }
            .sorted { $0.path < $1.path }
    }

    func diff(of commit: String, path: String) async -> String {
        // Commit file paths are relative to the repository's top, not to the project folder; `literal`: `*`, `?`
        // and `[` in the name are not patterns (the global --literal-pathspecs would turn the magic off too).
        await Git.run(["show", "--format=", commit, "--", ":(top,literal)" + path], in: root, literal: false).out
    }

    // MARK: Actions

    func stage(_ c: GitFileChange) { act(["add", "--", c.path]) }
    /// `reset`, not `restore --staged`, which fails before the first commit. Both paths of a rename.
    func unstage(_ c: GitFileChange) { act(["reset", "-q", "--"] + Self.pathspecs(c, prefix: prefix), literal: false) }

    /// The change's paths from the repository's top, as they are (`literal`: a `*` in a name is no pattern).
    nonisolated static func pathspecs(_ c: GitFileChange, prefix: String) -> [String] {
        [prefix + c.path, c.code == "R" ? c.from : nil].compactMap { $0 }.map { ":(top,literal)" + $0 }
    }
    func stageAll() { act(["add", "-A", "--", "."]) }
    func unstageAll() { act(["reset", "-q", "--", "."]) }
    /// Returns whether the commit succeeded, so the message is kept when it fails (hook, missing identity…).
    /// In a repository subfolder the panel lists only the folder's changes, but `git commit` takes everything
    /// staged in the repository: refuse when files outside the folder are staged, rather than commit them unseen.
    func commit(message: String) async -> Bool {
        guard !committing else { return false }     // a double click
        committing = true
        defer { committing = false }
        _ = await lastAction?.value     // what you staged just before
        if !prefix.isEmpty {
            let names = await Git.run(["diff", "--cached", "--name-only", "-z"], in: root).out
            let staged = Git.records(names).map(String.init)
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
    /// The same project in another worktree: its subfolder there when this project is a subfolder of the repository.
    func project(inWorktree folder: String) -> String {
        guard !prefix.isEmpty else { return folder }
        let same = folder + "/" + prefix.dropLast()
        return ProjectPath.isFolder(same) ? same : folder
    }

    func checkout(_ b: GitBranch) { act(["switch", b.name], show: true) }
    func fetch() { act(["fetch", "--all", "--prune"], show: true) }
    func pull() { act(["pull", "--ff-only"], show: true) }
    func push() {
        if isDetached {
            actionOutput = "Not on a branch (detached HEAD): switch to a branch before pushing."
            return
        }
        guard upstream.isEmpty else { act(["push"], show: true); return }
        // No upstream yet: push to the branch's configured remote, else remote.pushDefault, else the first remote.
        let branch = self.branch
        Task {
            async let configured = Git.run(["config", "--get", "branch.\(branch).remote"], in: root)
            async let pushDefault = Git.run(["config", "--get", "remote.pushDefault"], in: root)
            async let remotes = Git.run(["remote"], in: root)
            let (c, d, r) = await (configured, pushDefault, remotes)
            guard let remote = Self.pushRemote(branchRemote: c.out, pushDefault: d.out, remotes: r.out) else {
                actionOutput = "Not pushed: this repository has no remote. Add one with git remote add <name> <url>."
                return
            }
            await actNow(["push", "-u", remote, branch], show: true)
        }
    }

    /// Where a branch without an upstream is pushed: its `branch.<name>.remote` (unless "." = this repository),
    /// else `remote.pushDefault`, else the first remote `git remote` lists ("origin" when there is one).
    nonisolated static func pushRemote(branchRemote: String, pushDefault: String, remotes: String) -> String? {
        let list = remotes.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        for candidate in [branchRemote, pushDefault] {
            let c = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            if !c.isEmpty, c != "." { return c }
        }
        return list.contains("origin") ? "origin" : list.first
    }

    private func act(_ args: [String], show: Bool = false, literal: Bool = true) {
        Task { await actNow(args, show: show, literal: literal) }
    }

    @discardableResult
    private func actNow(_ args: [String], show: Bool = false, literal: Bool = true) async -> Bool {
        guard !queue.contains(args) else { return false }      // a double click
        queue.append(args)
        if queue.count == 1 {
            Task {
                try? await Task.sleep(for: Self.busyAfter)
                if !queue.isEmpty { isBusy = true }
            }
        }
        let before = lastAction
        let task = Task {
            _ = await before?.value
            let done = await run(args, show: show, literal: literal)
            queue.removeAll { $0 == args }
            if queue.isEmpty { isBusy = false }
            return done
        }
        lastAction = task
        return await task.value
    }

    private func run(_ args: [String], show: Bool, literal: Bool) async -> Bool {
        let r = await Git.run(args, in: root, literal: literal)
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
