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
        #expect(Array(a.drop { $0 != "diff" }.prefix(3)) == ["diff", "--no-ext-diff", "--no-textconv"])
        let show = Git.arguments(["show", "--format=", "abc"], in: "/p")
        #expect(show.contains("--no-ext-diff") && show.contains("--no-textconv"))
        #expect(!Git.arguments(["status"], in: "/p").contains("--no-ext-diff"))
        #expect(Git.timeout(for: ["push"]) == 120)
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
