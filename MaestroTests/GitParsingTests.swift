import Foundation
import Testing
@testable import Maestro

/// `git status -z` / `--numstat -z` parsing with names git would otherwise quote, and the git command arguments.
struct GitParsingTests {
    @Test func oddNamesComeThroughAsTheyAre() {
        let out = ["## main", "?? we\"ird.txt", " M tab\there.txt", "A  new\nline.txt", "?? a -> b.txt",
                   "R  moved -> here.txt", "old name.txt", "C  copy.txt", "orig.txt", " M \u{301}accent.txt"]
            .joined(separator: "\0") + "\0"
        let st = GitModel.parseStatus(out, prefix: "", unstaged: ["tab\there.txt": (2, 1)], staged: ["moved -> here.txt": (0, 0)])
        #expect(st.changes.map(\.path) == ["we\"ird.txt", "tab\there.txt", "new\nline.txt", "a -> b.txt",
                                           "moved -> here.txt", "copy.txt", "\u{301}accent.txt"])
        #expect(st.changes.map(\.code) == ["?", "M", "A", "?", "R", "C", "M"])
        #expect(st.changes[1].added == 2 && st.changes[1].removed == 1)
        #expect(st.changes[4].staged && st.changes[4].added == 0)
    }

    @Test func numstatWithOddNamesAndAShowPrefix() {
        let m = GitModel.parseNumstat("\n1\t0\tnew\nline.txt\0" + "4\t2\t\0a -> b.txt\0c\td.txt\0")
        #expect(m["new\nline.txt"]?.0 == 1)
        #expect(m["c\td.txt"]?.0 == 4 && m["c\td.txt"]?.1 == 2)
        #expect(m.count == 2)
        #expect(GitModel.parseNumstat("").isEmpty)
    }

    @Test func pathsAreLiteralExceptForMagicPathspecs() {
        let a = Git.arguments(["diff", "--", "*.swift"], in: "/p")
        #expect(a.contains("--literal-pathspecs"))
        #expect(a.firstIndex(of: "--literal-pathspecs")! < a.firstIndex(of: "diff")!)
        #expect(!Git.arguments(["show", "--", ":(top,literal)x"], in: "/p", literal: false).contains("--literal-pathspecs"))
        #expect(Git.records("a\0b\0") == ["a", "b"])
        #expect(Git.records("a\0\0") == ["a", ""])
        #expect(Git.records("").isEmpty)
    }

    @Test func pushRemoteWithoutUpstream() {
        #expect(GitModel.pushRemote(branchRemote: "fork\n", pushDefault: "", remotes: "origin\nfork\n") == "fork")
        #expect(GitModel.pushRemote(branchRemote: ".", pushDefault: "", remotes: "upstream\n") == "upstream")
        #expect(GitModel.pushRemote(branchRemote: "", pushDefault: "mine\n", remotes: "origin\nmine\n") == "mine")
        #expect(GitModel.pushRemote(branchRemote: "", pushDefault: "", remotes: "github\norigin\n") == "origin")
        #expect(GitModel.pushRemote(branchRemote: "", pushDefault: "", remotes: "github\n") == "github")
        #expect(GitModel.pushRemote(branchRemote: "", pushDefault: "", remotes: "") == nil)
    }

    /// A real repository (in a temporary folder) with names git quotes or treats as patterns.
    @Test(.enabled(if: Git.isAvailable)) func realRepositoryWithOddNames() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("maestro-git-\(UUID().uuidString)")
        let app = dir.appendingPathComponent("app")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let git = { (args: [String], d: URL) in Git.runSync(args, in: d.path) }
        #expect(git(["init", "-q"], dir).code == 0)
        _ = git(["config", "user.email", "test@example.com"], dir)
        _ = git(["config", "user.name", "Test"], dir)
        try "a\nb\n".write(to: app.appendingPathComponent("x y.txt"), atomically: true, encoding: .utf8)
        try "q\n".write(to: app.appendingPathComponent("star*[1].txt"), atomically: true, encoding: .utf8)
        try "s\n".write(to: app.appendingPathComponent("stars.txt"), atomically: true, encoding: .utf8)
        _ = git(["add", "-A"], dir)
        #expect(git(["commit", "-qm", "init"], dir).code == 0)
        _ = git(["mv", "app/x y.txt", "app/a -> b.txt"], dir)
        try "q\nr\n".write(to: app.appendingPathComponent("star*[1].txt"), atomically: true, encoding: .utf8)
        try "u\n".write(to: app.appendingPathComponent("new\nline.txt"), atomically: true, encoding: .utf8)

        let status = git(["status", "--porcelain=v1", "-z", "-b", "--", "."], app)
        let staged = GitModel.parseNumstat(git(["diff", "--cached", "--relative", "--numstat", "-z"], app).out)
        let unstaged = GitModel.parseNumstat(git(["diff", "--relative", "--numstat", "-z"], app).out)
        let st = GitModel.parseStatus(status.out, prefix: "app/", unstaged: unstaged, staged: staged)
        #expect(Set(st.changes.map(\.id)) == ["S:a -> b.txt", "W:star*[1].txt", "W:new\nline.txt"])
        #expect(st.changes.first { $0.path == "star*[1].txt" }?.added == 1)

        // Literal: staging "star*[1].txt" must not take "stars.txt" (which a pattern would match) along.
        try "t\n".write(to: app.appendingPathComponent("stars.txt"), atomically: true, encoding: .utf8)
        _ = git(["add", "--", "star*[1].txt"], app)
        let names = Git.records(git(["diff", "--cached", "--name-only", "-z"], dir).out).map(String.init)
        #expect(names.contains("app/star*[1].txt"))
        #expect(!names.contains("app/stars.txt"))
        let diff = Git.runSync(["show", "--format=", "HEAD", "--", ":(top,literal)app/star*[1].txt"], in: app.path, literal: false)
        #expect(diff.out.contains("+q"))
        #expect(!diff.out.contains("+s"))
    }
}
