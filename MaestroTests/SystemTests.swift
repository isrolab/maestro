import Foundation
import Testing
@testable import Maestro

struct ShellTests {
    @Test func exitStatusOutputAndFolder() throws {
        let dir = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        let r = Shell.run(executable: "/bin/sh", args: ["-c", "pwd -P; echo oops >&2; exit 3"], cwd: dir.path)
        #expect(r.status == 3)
        #expect(r.out.trimmingCharacters(in: .newlines).hasSuffix(dir.path))
        #expect(r.err == "oops\n")
        #expect(!r.timedOut)
        #expect(Shell.run(executable: "/nonexistent/tool", args: []).status == -1)
    }

    @Test func timeoutStopsTheWholeProcessGroup() throws {
        let start = Date()
        // The shell starts a grandchild in the background, prints its pid and waits.
        let r = Shell.run(executable: "/bin/sh", args: ["-c", "sleep 60 & echo $!; wait"], timeout: 1)
        #expect(r.timedOut)
        #expect(Date().timeIntervalSince(start) < 10)
        let pid = try #require(pid_t(r.out.trimmingCharacters(in: .whitespacesAndNewlines)))
        // Killed with its parent (give the kernel a moment).
        var alive = true
        for _ in 0..<50 where alive {
            alive = kill(pid, 0) == 0
            if alive { usleep(20_000) }
        }
        #expect(!alive)
    }
}

struct LoginEnvironmentTests {
    let home = URL(fileURLWithPath: "/Users/someone")

    @Test func parsesTheVariablesAfterTheMarker() {
        let out = "Welcome!\nPATH=/wrong\n\(LoginEnvironment.marker)\nPATH=/opt/bin:/usr/bin\nCLAUDE_CONFIG_DIR=~/cfg\nEMPTY=\nX=a=b\n"
        let v = LoginEnvironment.parse(out)
        #expect(v?["PATH"] == "/opt/bin:/usr/bin")
        #expect(v?["CLAUDE_CONFIG_DIR"] == "~/cfg")
        #expect(v?["X"] == "a=b")
        #expect(LoginEnvironment.parse("no marker") == nil)
    }

    @Test func loginShellWinsOverTheAppsEnvironment() {
        let env = LoginEnvironment(appValues: ["PATH": "/usr/bin", "CLAUDE_CONFIG_DIR": ""], home: home)
        #expect(env.claudeHome.path == "/Users/someone/.claude")
        #expect(env.claudeGlobalConfig.path == "/Users/someone/.claude.json")
        env.set(["CLAUDE_CONFIG_DIR": "~/work-claude", "PATH": "/opt/homebrew/bin:/usr/bin"])
        #expect(env.claudeHome.path == "/Users/someone/work-claude")
        #expect(env.claudeGlobalConfig.path == "/Users/someone/work-claude/.claude.json")
        #expect(env.environmentForClaude["PATH"] == "/opt/homebrew/bin:/usr/bin")
        // No value in the login shell: the app's.
        env.set(["PATH": ""])
        #expect(env.value("PATH") == "/usr/bin")
        env.set(nil)
        #expect(env.claudeHome.path == "/Users/someone/.claude")
    }

    @Test func findsAnExecutableInPath() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("maestro-path-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("claude-dir/claude"), withIntermediateDirectories: true)
        let bin = dir.appendingPathComponent("bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let tool = bin.appendingPathComponent("claude")
        try "#!/bin/sh\n".write(to: tool, atomically: true, encoding: .utf8)
        #expect(LoginEnvironment.find("claude", inPath: bin.path) == nil)        // not executable yet
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        // A folder named claude is skipped.
        #expect(LoginEnvironment.find("claude", inPath: dir.appendingPathComponent("claude-dir").path + ":" + bin.path) == tool.path)
    }
}

/// Saved files: unreadable ones are set aside, failed writes are retried.
@MainActor
struct StoredFileTests {
    let dir: URL

    init() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("maestro-files-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    @Test func unreadableFileIsKeptAsBad() throws {
        let url = dir.appendingPathComponent("plan-history.json")
        try Data("[{\"truncated".utf8).write(to: url)
        let h = PlanHistory(url: url)
        #expect(h.samples.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(try Data(contentsOf: StoredFile.badURL(for: url)) == Data("[{\"truncated".utf8))
        // A missing file is no error and leaves nothing behind.
        #expect(StoredFile.load([Int].self, from: dir.appendingPathComponent("none.json")) == nil)
        try? FileManager.default.removeItem(at: dir)
    }

    @Test func saveAndLoadRoundTrip() throws {
        let url = dir.appendingPathComponent("sub/x.json")
        #expect(StoredFile.save([1, 2, 3], to: url))
        #expect(StoredFile.load([Int].self, from: url) == [1, 2, 3])
        try? FileManager.default.removeItem(at: dir)
    }

    @Test func activityStaysDirtyWhenTheWriteFails() throws {
        let blocker = dir.appendingPathComponent("not-a-folder")
        try Data().write(to: blocker)
        let log = ActivityLog(url: blocker.appendingPathComponent("activity.json"))
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        log.addSpan(StatusSpan(instance: UUID(), name: "a", project: "/p", state: .working,
                               start: now.addingTimeInterval(-60), end: now))
        log.save(now: now)
        #expect(log.dirty)
        let ok = ActivityLog(url: dir.appendingPathComponent("activity.json"))
        ok.addSpan(StatusSpan(instance: UUID(), name: "a", project: "/p", state: .waiting,
                              start: now.addingTimeInterval(-60), end: now))
        ok.save(now: now)
        #expect(!ok.dirty)
        #expect(ActivityLog(url: dir.appendingPathComponent("activity.json")).spans.count == 1)
        try? FileManager.default.removeItem(at: dir)
    }

    @Test func liveSessionsForgetRemovedFiles() throws {
        let live = LiveSessions(folder: dir)
        let file = dir.appendingPathComponent("abc.json")
        try Data(#"{"session_id":"abc","cost":{"total_lines_added":3}}"#.utf8).write(to: file)
        #expect(live.poll().count == 1)
        #expect(live.byID["abc"]?.linesAdded == 3)
        try FileManager.default.removeItem(at: file)
        live.poll()
        #expect(live.byID["abc"] == nil)
        try? FileManager.default.removeItem(at: dir)
    }
}
