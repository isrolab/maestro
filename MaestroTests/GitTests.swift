import Foundation
import Testing
@testable import Maestro

struct GitTests {
    @Test func numstat() {
        // `--numstat -z`: a rename is "a\tr\t" then the old and the new path as records of their own.
        let m = GitModel.parseNumstat("3\t1\ta.swift\0-\t-\timg.png\02\t0\t\0dir/x/z\0dir/y/z\0")
        #expect(m["a.swift"]?.0 == 3 && m["a.swift"]?.1 == 1)
        #expect(m["img.png"] != nil && m["img.png"]?.0 == nil)
        #expect(m["dir/y/z"]?.0 == 2)
        #expect(m["dir/x/z"] == nil)
    }

    @Test func statusInASubfolder() {
        // `status --porcelain=v1 -z -b`: NUL-terminated records; a rename's original path follows it.
        let out = ["## main...origin/main [ahead 1, behind 2]", "M  app/staged.swift", " M app/changed.swift",
                   "MM app/both.swift", "?? app/new.txt", "R  app/renamed.swift", "app/old.swift",
                   "?? app/with space.txt"].joined(separator: "\0") + "\0"
        let st = GitModel.parseStatus(out, prefix: "app/", unstaged: ["changed.swift": (4, 2)], staged: ["staged.swift": (1, 0)])
        #expect(st.branch == "main")
        #expect(st.upstream == "origin/main")
        #expect(st.ahead == 1 && st.behind == 2)
        let ids = st.changes.map(\.id)
        #expect(ids == ["S:staged.swift", "W:changed.swift", "S:both.swift", "W:both.swift", "W:new.txt",
                        "S:renamed.swift", "W:with space.txt"])
        #expect(st.changes[1].added == 4 && st.changes[1].removed == 2)
        #expect(st.changes[0].added == 1)
    }

    @Test func branchLines() {
        #expect(GitModel.parseStatus("## No commits yet on main\0", prefix: "", unstaged: [:], staged: [:]).branch == "main")
        let local = GitModel.parseStatus("## feature\0", prefix: "", unstaged: [:], staged: [:])
        #expect(local.branch == "feature" && local.upstream.isEmpty && local.ahead == 0)
    }

    @Test func diffNeverRunsRepositoryPrograms() {
        let a = Git.arguments(["diff", "--cached", "--", "x"], in: "/p")
        #expect(a.starts(with: ["-C", "/p"]))
        #expect(a.contains("core.fsmonitor=false"))
        #expect(a.contains("--no-ext-diff") && a.contains("--no-textconv") && a.contains("--ignore-submodules=dirty"))
        #expect(a.contains("log.showSignature=false"))
        let show = Git.arguments(["show", "--format=", "abc"], in: "/p")
        #expect(show.contains("--no-ext-diff") && show.contains("--no-textconv"))
        #expect(!Git.arguments(["status"], in: "/p").contains("--no-ext-diff"))
        #expect(["push", "switch", "add", "commit"].allSatisfy { Git.timeout(for: [$0]) == 600 })
        #expect(Git.timeout(for: ["status"]) == 30)
    }

    /// Opened from the Dock, the app has a bare PATH: a commit hook must still find the tools your terminal finds.
    @Test func hooksFindTheLoginShellsTools() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("maestro-tests-\(UUID().uuidString)")
        let bin = dir.appendingPathComponent("bin"), repo = dir.appendingPathComponent("repo")
        defer { try? fm.removeItem(at: dir) }
        func script(_ url: URL, _ text: String) throws {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
        try script(bin.appendingPathComponent("maestro-test-lint"), "#!/bin/sh\nexit 0\n")
        try fm.createDirectory(at: repo, withIntermediateDirectories: true)
        let bare = "/usr/bin:/bin:/usr/sbin:/sbin"
        // HOME: a git configuration of its own, not yours.
        let login = LoginEnvironment(appValues: ["PATH": bare, "HOME": dir.path, "GIT_CONFIG_NOSYSTEM": "1"], home: dir)
        func git(_ args: [String]) -> Int32 { Git.runSync(args, in: repo.path, login: login).code }
        #expect(git(["init", "-q"]) == 0)
        try script(repo.appendingPathComponent(".git/hooks/pre-commit"), "#!/bin/sh\nmaestro-test-lint\n")
        #expect(git(["config", "user.name", "T"]) == 0 && git(["config", "user.email", "t@example.com"]) == 0)
        let commit = ["commit", "-q", "--allow-empty", "-m", "x"]
        #expect(git(commit) != 0)      // the hook doesn't find its tool with the bare PATH
        login.set(["PATH": bin.path + ":" + bare])
        #expect(git(commit) == 0)
        #expect(Git.environment(login: login)["GIT_TERMINAL_PROMPT"] == "0")
    }

    @Test func untrackedPreview() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("maestro-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let text = dir.appendingPathComponent("a.txt")
        try "one\ntwo".write(to: text, atomically: true, encoding: .utf8)
        #expect(GitModel.untrackedPreview(text, path: "a.txt") == "New file (untracked)\n+one\n+two")
        let bin = dir.appendingPathComponent("b.bin")
        try Data([0x41, 0x00, 0x42]).write(to: bin)
        #expect(GitModel.untrackedPreview(bin, path: "b.bin").contains("binary"))
        let big = dir.appendingPathComponent("big.txt")
        try String(repeating: "abcdefghi\n", count: 1000).write(to: big, atomically: true, encoding: .utf8)
        let p = GitModel.untrackedPreview(big, path: "big.txt", limit: 100)
        #expect(p.contains("only the first"))
        #expect(p.split(separator: "\n").count == 1 + 10 + 1)
        #expect(GitModel.untrackedPreview(dir, path: "d").hasPrefix("New folder"))
    }

    @Test func shellRunnerDrainsBigOutputAndTimesOut() {
        let big = Shell.run(executable: "/bin/sh", args: ["-c", "head -c 300000 /dev/zero | tr '\\0' a; echo err >&2"])
        #expect(big.status == 0)
        #expect(big.out.count == 300000)
        #expect(big.err == "err\n")
        let slow = Shell.run(executable: "/bin/sleep", args: ["5"], timeout: 0.5)
        #expect(slow.timedOut)
        // A daemon left behind (gpg-agent, a build server) keeps the output open: what was said before still counts.
        let start = Date()
        let left = Shell.run(executable: "/bin/sh", args: ["-c", "echo done; sleep 6 & exit 3"])
        #expect(left.out == "done\n" && left.status == 3 && !left.timedOut)
        #expect(Date().timeIntervalSince(start) < 5)
    }
}

/// A folder copied from elsewhere, whose `.git/config` names programs: looking at it must not run them.
@Suite(.enabled(if: Git.isAvailable)) struct GitSafetyTests {
    @Test func readingNeverRunsTheRepositorysPrograms() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("maestro-tests-\(UUID().uuidString)"), repo = dir.appendingPathComponent("repo")
        try fm.createDirectory(at: repo, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let login = LoginEnvironment(appValues: ["PATH": "/usr/bin:/bin", "HOME": dir.path, "GIT_CONFIG_NOSYSTEM": "1"], home: dir)
        func git(_ args: String...) -> (out: String, err: String, code: Int32) { Git.runSync(args, in: repo.path, login: login) }
        let ran = dir.appendingPathComponent("ran"), file = repo.appendingPathComponent("a.txt")
        let gpg = dir.appendingPathComponent("gpg")
        try "#!/bin/sh\ntouch '\(ran.path)'\n".write(to: gpg, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: gpg.path)
        try "one\n".write(to: file, atomically: true, encoding: .utf8)
        for c in [["init", "-q"], ["config", "user.name", "T"], ["config", "user.email", "t@example.com"], ["add", "-A"], ["commit", "-qm", "x"]] {
            #expect(Git.runSync(c, in: repo.path, login: login).code == 0)
        }
        try "* filter=a=b diff=c\n".write(to: repo.appendingPathComponent(".gitattributes"), atomically: true, encoding: .utf8)
        for (key, value) in [("filter.a=b.clean", "touch '\(ran.path)'; cat"), ("filter.a=b.required", "true"), ("diff.c.textconv", gpg.path),
                             ("diff.external", gpg.path), ("log.showSignature", "true"), ("gpg.program", gpg.path), ("core.fsmonitor", gpg.path)] {
            #expect(git("config", key, value).code == 0)
        }
        try "one\ntwo\n".write(to: file, atomically: true, encoding: .utf8)
        #expect(git("status", "--porcelain").out.contains(" M a.txt"))
        #expect(git("diff", "--numstat").out == "1\t0\ta.txt\n")
        #expect(git("diff", "HEAD").out.contains("+two"))
        #expect(git("log", "-n", "5", "--numstat").code == 0 && git("show", "HEAD").out.contains("+one"))
        #expect(!fm.fileExists(atPath: ran.path))
        // Staging is yours to ask for: the filter runs, as in a terminal.
        #expect(git("add", "a.txt").code == 0)
        #expect(fm.fileExists(atPath: ran.path))
    }

    @Test func onlyTheRepositorysOwnSettingsAreTurnedOff() {
        func out(_ r: [(String, String)]) -> String { r.map { "\($0.0)\0\($0.1)\0" }.joined() }
        let o = GitSafety.overrides(out([("global", "filter.mine.clean\nx"), ("local", "filter.y.clean\nevil"), ("worktree", "filter.z.process\nevil"),
                                         ("local", "filter.lfs.clean\ngit-lfs clean -- %f"),
                                         ("local", "remote.origin.url\nhttps://example.com/x.git")]))
        #expect(o == GitSafety.Overrides(config: ["filter.y.clean", "filter.y.required", "filter.z.process", "filter.z.required"], noFetch: false))
        #expect(o.environment["GIT_CONFIG_COUNT"] == "4" && o.environment["GIT_CONFIG_KEY_2"] == "filter.z.process")
        #expect(GitSafety.overrides(out([("local", "filter.lfs.clean\nevil"), ("local", "filter.lfs.clean\ngit-lfs clean -- %f")])).config == ["filter.lfs.clean", "filter.lfs.required"])
        #expect(GitSafety.overrides(out([("local", "core.sshcommand\nevil")])).environment == ["GIT_NO_LAZY_FETCH": "1"])
        #expect(GitSafety.overrides(out([("local", "remote.o.url\next::sh -c evil")])).noFetch)
        #expect(GitSafety.overrides("").environment.isEmpty)
    }
}

/// The panel's actions on a real repository.
@MainActor @Suite(.enabled(if: Git.isAvailable)) struct GitActionTests {
    @Test func oneAtATimeInTheOrderAsked() async throws {
        let repo = try TestRepo()
        defer { repo.remove() }
        // The commit hook takes a moment and writes when it starts and ends.
        try repo.hook("pre-commit", "echo start >> ../log; sleep 0.6; echo end >> ../log")
        try repo.write("a.txt", "one\n")
        let git = GitModel(root: repo.path)
        git.stageAll()
        async let first = git.commit(message: "one")        // waits for the staging
        try await Task.sleep(for: .milliseconds(150))
        async let twice = git.commit(message: "one")        // a double click
        try repo.write("b.txt", "two\n")
        try await Task.sleep(for: .milliseconds(450))
        #expect(git.isBusy)
        let (a, b) = await (first, twice)
        #expect([a, b].filter { $0 }.count == 1)
        #expect(!git.isBusy)
        #expect(repo.git("log", "--format=%s") == "one\n")
        #expect(try String(contentsOf: repo.dir.appendingPathComponent("log"), encoding: .utf8) == "start\nend\n")
    }
}

@Suite(.enabled(if: Git.isAvailable)) struct GitUnusualCaseTests {
    private func loaded(_ git: GitModel, until: @MainActor () -> Bool) async throws {
        for _ in 0..<100 { if await until() { return }; try await Task.sleep(for: .milliseconds(50)) }
        Issue.record("git didn't get there")
    }

    @MainActor @Test func unstageBeforeTheFirstCommitAndAfterARename() async throws {
        let repo = try TestRepo()
        defer { repo.remove() }
        try repo.write("app/a*.txt", "one\ntwo\nthree\n")
        try repo.write("app/ab.txt", "x\n")
        repo.git("add", "-A")
        let git = GitModel(root: repo.path + "/app")        // a project in a subfolder
        git.refresh()
        try await loaded(git) { git.changes.count == 2 && !git.isDetached && git.branch == "main" }
        git.unstage(try #require(git.changes.first { $0.path == "a*.txt" }))
        try await loaded(git) { !git.changes.contains { $0.path == "a*.txt" && $0.staged } }
        #expect(git.changes.contains { $0.path == "ab.txt" && $0.staged } && git.actionOutput == nil)     // no pattern

        repo.git("add", "-A"); repo.git("commit", "-qm", "x")
        try repo.write("app/new.txt", "")
        repo.git("mv", "-f", "app/a*.txt", "app/new.txt")
        git.refresh()
        try await loaded(git) { git.changes.map(\.code) == ["R"] }
        let renamed = try #require(git.changes.first)
        #expect(renamed.from == "app/a*.txt")
        #expect(await git.diff(for: renamed).contains("rename from app/a*.txt"))
        git.unstage(renamed)
        try await loaded(git) { !git.changes.isEmpty && git.changes.allSatisfy { !$0.staged } }
        #expect(Set(git.changes.map(\.id)) == ["W:a*.txt", "W:new.txt"])
    }

    @MainActor @Test func aConflictIsOneRow() async throws {
        let repo = try TestRepo()
        defer { repo.remove() }
        try repo.write("a.txt", "one\n"); repo.git("add", "-A"); repo.git("commit", "-qm", "1")
        repo.git("switch", "-qc", "HEAD-fixes")
        try repo.write("a.txt", "two\n"); repo.git("commit", "-qam", "2")
        repo.git("switch", "-q", "main")
        try repo.write("a.txt", "three\n"); repo.git("commit", "-qam", "3")
        repo.git("merge", "HEAD-fixes")
        let git = GitModel(root: repo.path)
        git.refresh()
        try await loaded(git) { !git.changes.isEmpty }
        #expect(git.changes.map(\.id) == ["W:a.txt"] && git.changes.first?.code == "U")
        #expect(ProjectFiles.listFiles(root: repo.path) == ["a.txt"])
        #expect(await git.diff(for: try #require(git.changes.first)).contains("three"))
    }

    /// A branch open in another folder: git refuses to switch to it, so the menu says where it is.
    @MainActor @Test func aBranchOpenInAnotherFolder() async throws {
        let repo = try TestRepo()
        defer { repo.remove() }
        try repo.write("app/a.txt", "one\n"); repo.git("add", "-A"); repo.git("commit", "-qm", "1")
        repo.git("branch", "free")
        let other = repo.dir.appendingPathComponent("other folder").path
        repo.git("worktree", "add", "-q", "-b", "work/main", other)
        let git = GitModel(root: repo.path), sub = GitModel(root: repo.path + "/app")
        git.refresh(); sub.refresh()
        try await loaded(git) { git.branches.count == 3 }
        try await loaded(sub) { sub.branches.count == 3 }
        func folder(_ name: String) -> String? { git.branches.first { $0.name == name }?.worktree }
        #expect(folder("main") == nil && folder("free") == nil)
        let found = try #require(folder("work/main"))
        #expect(ProjectFiles.realPath(found) == ProjectFiles.realPath(other))
        // The same project there, also for a subfolder; the top when that folder doesn't have it.
        #expect(git.project(inWorktree: found) == found && sub.project(inWorktree: found) == found + "/app")
        try FileManager.default.removeItem(atPath: other + "/app")
        #expect(sub.project(inWorktree: found) == found)
    }

    @Test func conflictsAndBranchNames() {
        func status(_ s: String) -> GitModel.Status { GitModel.parseStatus(s, prefix: "", unstaged: [:], staged: [:]) }
        for c in ["UU", "AA", "DD", "AU", "UA", "DU", "UD"] { #expect(status("\(c) f\0").changes.map(\.id) == ["W:f"], "\(c)") }
        #expect(status("AD f\0").changes.map(\.id) == ["S:f", "W:f"])
        #expect(status("## HEAD (no branch)\0").isDetached)
        #expect(!status("## HEAD-fixes\0").isDetached && status("## HEAD-fixes\0").branch == "HEAD-fixes")
    }
}

@MainActor struct CommitDraftTests {
    @Test func keptWhenThePanelOrTheProjectCloses() {
        let root = "/maestro-tests-\(UUID().uuidString)"
        GitModel(root: root).draft = "Fix the"
        #expect(GitModel(root: root).draft == "Fix the" && GitModel(root: root + "/other").draft == "")
        GitModel(root: root).draft = ""
        #expect(GitModel(root: root).draft == "")
    }
}

/// A throwaway repository with one identity and no hooks.
struct TestRepo {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("maestro-tests-\(UUID().uuidString)")
    var url: URL { dir.appendingPathComponent("repo") }
    var path: String { url.path }

    init() throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        git("init", "-q", "-b", "main")
        git("config", "user.name", "T"); git("config", "user.email", "t@example.com"); git("config", "commit.gpgsign", "false")
        git("config", "core.hooksPath", ".git/hooks")
    }
    func remove() { try? FileManager.default.removeItem(at: dir) }
    @discardableResult func git(_ args: String...) -> String { Git.runSync(args, in: path).out }
    func write(_ name: String, _ text: String) throws {
        let file = url.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: file, atomically: true, encoding: .utf8)
    }
    func hook(_ name: String, _ script: String) throws {
        try write(".git/hooks/\(name)", "#!/bin/sh\n\(script)\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.appendingPathComponent(".git/hooks/\(name)").path)
    }
}

struct GitCommitScopeTests {
    @Test func stagedFilesOutsideTheFolderAreFound() {
        let staged = ["app/a.swift", "lib/b.swift", "README.md", "app/sub/c.swift"]
        #expect(GitModel.outsideFolder(staged, prefix: "app/") == ["lib/b.swift", "README.md"])
        #expect(GitModel.outsideFolder(staged, prefix: "").isEmpty)
        #expect(GitModel.outsideFolder(["application/x"], prefix: "app/") == ["application/x"])
    }
}
