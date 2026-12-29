import Foundation
import Testing
@testable import Maestro

/// A temporary Claude config folder and support folder.
struct TempSetup {
    let base: URL
    let claudeHome: URL
    let paths: SupportPaths

    init() throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("maestro-setup-\(UUID().uuidString)")
        claudeHome = base.appendingPathComponent("claude")
        paths = SupportPaths(root: base.appendingPathComponent("support"))
        try FileManager.default.createDirectory(at: claudeHome, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: paths.root, withIntermediateDirectories: true)
    }

    var tracking: GlobalTracking { GlobalTracking(claudeHome: claudeHome, paths: paths) }

    func remove() { try? FileManager.default.removeItem(at: base) }

    static func json(_ url: URL) -> [String: Any]? { readJSONObject(url) }

    static func permissions(_ url: URL) -> Int? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.posixPermissions] as? Int
    }
}

struct GlobalTrackingTests {
    let userLine: [String: Any] = ["type": "command", "command": "~/bin/my-statusline"]

    private func writeSettings(_ obj: [String: Any], to url: URL, mode: Int = 0o644) throws {
        try JSONSerialization.data(withJSONObject: obj).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
    }

    @Test func enableAndDisableRoundTrip() throws {
        let s = try TempSetup()
        defer { s.remove() }
        let t = s.tracking
        try writeSettings(["model": "opus", "statusLine": userLine], to: t.settingsURL)
        try t.enable()
        #expect(t.isEnabled)
        let on = try #require(TempSetup.json(t.settingsURL))
        #expect(on["model"] as? String == "opus")
        #expect(((on["statusLine"] as? [String: Any])?["command"] as? String)?.contains(s.paths.root.path) == true)
        #expect(t.savedOriginal?["command"] as? String == "~/bin/my-statusline")
        // The user's own line is chained.
        #expect(try String(contentsOf: s.paths.userStatusLine, encoding: .utf8) == "~/bin/my-statusline\n")
        #expect(TempSetup.permissions(t.settingsURL) == 0o644)
        try t.disable()
        #expect(!t.isEnabled)
        let off = try #require(TempSetup.json(t.settingsURL))
        #expect((off["statusLine"] as? [String: Any])?["command"] as? String == "~/bin/my-statusline")
        #expect(t.savedOriginal == nil)
        #expect(TempSetup.permissions(t.settingsURL) == 0o644)
    }

    @Test func firstBackupIsWrittenOnceAndNeverOverwritten() throws {
        let s = try TempSetup()
        defer { s.remove() }
        let t = s.tracking
        try writeSettings(["first": true], to: t.settingsURL)
        try t.enable()
        let orig = try Data(contentsOf: t.firstBackupURL)
        try t.disable()
        try writeSettings(["second": true], to: t.settingsURL)
        try t.enable()
        #expect(try Data(contentsOf: t.firstBackupURL) == orig)
        #expect(TempSetup.json(t.backupURL)?["second"] as? Bool == true)
    }

    @Test func enableWithoutStatusLineClearsAStaleOriginal() throws {
        let s = try TempSetup()
        defer { s.remove() }
        let t = s.tracking
        try JSONSerialization.data(withJSONObject: ["type": "command", "command": "old"]).write(to: s.paths.originalStatusLine)
        try writeSettings([:], to: t.settingsURL)
        try t.enable()
        #expect(t.savedOriginal == nil)
        try t.disable()
        #expect(TempSetup.json(t.settingsURL)?["statusLine"] == nil)
    }

    @Test func disableLeavesAForeignStatusLineAlone() throws {
        let s = try TempSetup()
        defer { s.remove() }
        let t = s.tracking
        try writeSettings(["statusLine": userLine], to: t.settingsURL)
        try t.enable()
        // You set another status line since.
        let other: [String: Any] = ["type": "command", "command": "starship statusline"]
        try writeSettings(["statusLine": other], to: t.settingsURL)
        try t.disable()
        #expect((TempSetup.json(t.settingsURL)?["statusLine"] as? [String: Any])?["command"] as? String == "starship statusline")
        #expect(t.savedOriginal == nil)
    }

    @Test func symlinkedSettingsStayALink() throws {
        let s = try TempSetup()
        defer { s.remove() }
        let t = s.tracking
        let dotfiles = s.base.appendingPathComponent("dotfiles")
        try FileManager.default.createDirectory(at: dotfiles, withIntermediateDirectories: true)
        let real = dotfiles.appendingPathComponent("settings.json")
        try writeSettings(["statusLine": userLine], to: real, mode: 0o600)
        try FileManager.default.createSymbolicLink(at: t.settingsURL, withDestinationURL: real)
        try t.enable()
        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: t.settingsURL.path)) == real.path)
        #expect(t.isEnabled)
        #expect(TempSetup.permissions(real) == 0o600)
        try t.disable()
        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: t.settingsURL.path)) == real.path)
        #expect((TempSetup.json(real)?["statusLine"] as? [String: Any])?["command"] as? String == "~/bin/my-statusline")
    }

    @Test func invalidJSONIsRefused() throws {
        let s = try TempSetup()
        defer { s.remove() }
        let t = s.tracking
        try Data("{ not json".utf8).write(to: t.settingsURL)
        #expect(throws: (any Error).self) { try t.enable() }
        #expect(throws: (any Error).self) { try t.disable() }
        #expect(try String(contentsOf: t.settingsURL, encoding: .utf8) == "{ not json")
    }
}

/// The scripts run by /bin/sh, as Claude Code runs them.
struct HookScriptTests {
    private func run(_ script: URL, input: String, env: [String: String]) throws -> Shell.Result {
        let stdin = script.deletingLastPathComponent().appendingPathComponent("stdin-\(UUID().uuidString)")
        try Data(input.utf8).write(to: stdin)
        // Shell.run gives the child /dev/null as stdin: feed the payload through a redirection.
        return Shell.run(executable: "/bin/sh", args: ["-c", "/bin/sh \"$0\" < \"$1\"", script.path, stdin.path],
                         env: env.merging(["PATH": "/usr/bin:/bin"]) { a, _ in a }, timeout: 20)
    }

    @Test func hookDropsToolResponseAndWritesOneJSONLine() throws {
        let s = try TempSetup()
        defer { s.remove() }
        HookSetup.install(paths: s.paths, claudeHome: s.claudeHome)
        let events = s.paths.events.appendingPathComponent("i.jsonl")
        let big = String(repeating: "line of output \\\"quoted\\\",\"tool_response\":x\\n", count: 5000)
        let payload = """
        {"session_id":"abc","hook_event_name":"PostToolUse","tool_name":"Bash",
        "tool_input":{"command":"cat big"},"tool_response":{"stdout":"\(big)","stderr":""}}
        """
        _ = try run(s.paths.hookScript, input: payload, env: ["MAESTRO_EVENTS": events.path])
        let text = try String(contentsOf: events, encoding: .utf8)
        let lines = text.split(separator: "\n")
        #expect(lines.count == 1)
        let obj = try #require(readJSONObject(Data(lines[0].utf8)))
        #expect(obj["tool_response"] == nil)
        #expect(obj["hook_event_name"] as? String == "PostToolUse")
        #expect((obj["tool_input"] as? [String: Any])?["command"] as? String == "cat big")
        #expect(!FileManager.default.fileExists(atPath: events.path + ".lock"))
    }

    @Test func hookLeavesALiveLockAloneAndTakesOverAStaleOne() throws {
        let s = try TempSetup()
        defer { s.remove() }
        HookSetup.install(paths: s.paths, claudeHome: s.claudeHome)
        let events = s.paths.events.appendingPathComponent("i.jsonl")
        let lock = URL(fileURLWithPath: events.path + ".lock")
        // A lock held by another hook right now: wait, write anyway, don't remove it.
        try FileManager.default.createDirectory(at: lock, withIntermediateDirectories: false)
        _ = try run(s.paths.hookScript, input: #"{"hook_event_name":"Stop"}"#, env: ["MAESTRO_EVENTS": events.path])
        #expect(FileManager.default.fileExists(atPath: lock.path))
        #expect(try String(contentsOf: events, encoding: .utf8) == "{\"hook_event_name\":\"Stop\"}\n")
        // A lock a minute old: a killed hook's, taken over and removed.
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-60)], ofItemAtPath: lock.path)
        _ = try run(s.paths.hookScript, input: #"{"hook_event_name":"Stop"}"#, env: ["MAESTRO_EVENTS": events.path])
        #expect(!FileManager.default.fileExists(atPath: lock.path))
    }

    @Test func statusLineSavesPerInstanceAndPerSession() throws {
        let s = try TempSetup()
        defer { s.remove() }
        try Data("echo mine".utf8).write(to: s.claudeHome.appendingPathComponent("settings.json"))   // invalid: ignored
        try JSONSerialization.data(withJSONObject: ["statusLine": ["type": "command", "command": "echo my-line"]])
            .write(to: s.claudeHome.appendingPathComponent("settings.local.json"))
        HookSetup.install(paths: s.paths, claudeHome: s.claudeHome)
        let events = s.paths.events.appendingPathComponent("i.jsonl")
        let payload = #"{"session_id":"abc-123","rate_limits":{},"context_window":{"used_percentage":12}}"#
        let r = try run(s.paths.statusLineScript, input: payload, env: ["MAESTRO_EVENTS": events.path])
        #expect(r.out.contains("my-line"))
        #expect(try String(contentsOf: URL(fileURLWithPath: events.path + ".status"), encoding: .utf8) == payload)
        #expect(try String(contentsOf: s.paths.sessionStatus.appendingPathComponent("abc-123.json"), encoding: .utf8) == payload)
        // Outside Maestro: the global file. A session id that isn't letters, digits and dashes is no file name.
        let evil = #"{"session_id":"../../evil","x":1}"#
        _ = try run(s.paths.statusLineScript, input: evil, env: [:])
        #expect(try String(contentsOf: s.paths.globalStatus, encoding: .utf8) == evil)
        let files = try FileManager.default.contentsOfDirectory(atPath: s.paths.sessionStatus.path)
        #expect(files == ["abc-123.json"])
        #expect(!FileManager.default.fileExists(atPath: s.base.appendingPathComponent("evil.json").path))
    }

    @Test func settingsRunTheHookForEveryEvent() throws {
        let paths = SupportPaths(root: URL(fileURLWithPath: "/tmp/support dir"))
        let obj = try #require(readJSONObject(try HookSetup.settingsJSON(paths: paths)))
        let hooks = try #require(obj["hooks"] as? [String: Any])
        #expect(Set(hooks.keys) == Set(HookSetup.events))
        #expect((obj["statusLine"] as? [String: Any])?["command"] as? String == "'/tmp/support dir/maestro-statusline.sh'")
    }

    @Test func scriptsAreExecutable() throws {
        let s = try TempSetup()
        defer { s.remove() }
        HookSetup.install(paths: s.paths, claudeHome: s.claudeHome)
        #expect(TempSetup.permissions(s.paths.hookScript) == 0o755)
        #expect(TempSetup.permissions(s.paths.statusLineScript) == 0o755)
    }
}
