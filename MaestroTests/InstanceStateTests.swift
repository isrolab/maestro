import Foundation
import Testing
@testable import Maestro

/// What an instance does with its hook events, without a terminal.
struct InstanceStateTests {
    let t0 = Date(timeIntervalSince1970: 2_000_000_000)
    let own = "11111111-2222-3333-4444-555555555555"

    private func at(_ s: Double) -> Date { t0.addingTimeInterval(s) }

    private func ev(_ name: String, session: String? = nil, tool: String? = nil, input: [String: Any]? = nil,
                    type: String? = nil, message: String? = nil) -> HookEvent {
        HookEvent(name: name, sessionID: session ?? own, toolName: tool, toolInput: input, notificationType: type,
                  message: message)
    }

    private func started() -> InstanceState {
        var s = InstanceState(sessionID: own, now: t0)
        _ = s.apply(ev("SessionStart"), now: at(1), focused: false)
        return s
    }

    private func permissions(_ effects: [InstanceState.Effect]) -> [(String, [String: Any]?)] {
        effects.compactMap { if case .permission(let t, let i) = $0 { (t, i) } else { nil } }
    }

    private func turnsFinished(_ effects: [InstanceState.Effect]) -> Int {
        effects.filter { if case .turnFinished = $0 { true } else { false } }.count
    }

    @Test func sessionStartMakesItIdle() {
        var s = InstanceState(sessionID: own, now: t0)
        #expect(s.status == .starting)
        let fx = s.apply(ev("SessionStart"), now: at(1), focused: false)
        #expect(s.status == .idle)
        guard case .statusChanged(let old, let since) = fx.first else { Issue.record("no status change"); return }
        #expect(old == .starting && since == t0)
    }

    @Test func stopFailureThenAWorkingTurnClearsIt() {
        var s = started()
        var e = HookEvent(name: "StopFailure", sessionID: own, error: "billing_error", errorText: "Payment is past due")
        var fx = s.apply(e, now: at(2), focused: false)
        #expect(s.failure == "Payment problem")
        #expect(s.status == .waiting)
        #expect(s.needsAttention)
        #expect(s.lastMessage == "Payment is past due")
        #expect(fx.contains { if case .failure(let k, _) = $0 { k == "billing_error" } else { false } })
        _ = s.apply(ev("PreToolUse", tool: "Bash", input: ["command": "ls"]), now: at(3), focused: false)
        #expect(s.failure == nil)
        // A harmless error doesn't set a failure; a Stop clears one.
        e.error = "max_output_tokens"
        e.errorText = "Response too long"
        fx = s.apply(e, now: at(4), focused: true)
        #expect(s.failure == nil)
        #expect(!s.needsAttention)
        _ = s.apply(HookEvent(name: "StopFailure", sessionID: own, error: "rate_limit"), now: at(5), focused: false)
        #expect(s.failure == "Usage limit reached")
        fx = s.apply(ev("Stop"), now: at(6), focused: false)
        #expect(s.failure == nil)
        #expect(fx.contains { if case .reply = $0 { true } else { false } })
    }

    @Test func idlePromptDoesNotNotify() {
        var s = started()
        _ = s.apply(ev("UserPromptSubmit"), now: at(2), focused: false)
        let fx = s.apply(ev("Notification", type: "idle_prompt", message: "Claude is waiting for your input"), now: at(70), focused: false)
        #expect(turnsFinished(fx) == 0)
        #expect(s.status == .waiting)
        #expect(!s.needsAttention)
        #expect(s.lastMessage == nil)
    }

    @Test func stopNotifiesOnlyAfterRealWork() {
        var s = started()
        _ = s.apply(ev("UserPromptSubmit"), now: at(2), focused: false)
        #expect(turnsFinished(s.apply(ev("Stop"), now: at(4), focused: false)) == 0)
        _ = s.apply(ev("UserPromptSubmit"), now: at(10), focused: false)
        #expect(turnsFinished(s.apply(ev("Stop"), now: at(30), focused: false)) == 1)
        #expect(s.needsAttention)
    }

    @Test func permissionRequestNameAndInputFromOneSource() {
        var s = started()
        _ = s.apply(ev("PreToolUse", tool: "Bash", input: ["command": "rm -rf build"]), now: at(2), focused: false)
        // The request names its own tool: its own input, never the previous tool's.
        var p = permissions(s.apply(ev("PermissionRequest", tool: "WebFetch", input: nil), now: at(3), focused: false))
        #expect(p.count == 1 && p[0].0 == "WebFetch" && p[0].1 == nil)
        // No tool in the request: the last tool, with its input.
        p = permissions(s.apply(ev("PermissionRequest"), now: at(4), focused: false))
        #expect(p.count == 1 && p[0].0 == "Bash" && p[0].1?["command"] as? String == "rm -rf build")
        // The notification right after it doesn't report it again.
        let fx = s.apply(ev("Notification", type: "permission_prompt", message: "Claude needs your permission to use Bash"),
                         now: at(5), focused: false)
        #expect(permissions(fx).isEmpty)
        #expect(turnsFinished(fx) == 1)
        #expect(s.status == .waiting)
    }

    @Test func permissionNotificationFallsBackToTheLastTool() {
        var s = started()
        _ = s.apply(ev("PreToolUse", tool: "Bash", input: ["command": "make"]), now: at(2), focused: false)
        // Older Claude Code: no PermissionRequest hook at all.
        var p = permissions(s.apply(ev("Notification", message: "Claude needs your permission to use Bash"), now: at(3), focused: false))
        #expect(p.count == 1 && p[0].0 == "Bash")
        // A PermissionRequest more than 10 s before doesn't stop the fallback; one within 10 s does.
        _ = s.apply(ev("PermissionRequest"), now: at(10), focused: false)
        p = permissions(s.apply(ev("Notification", type: "permission_prompt"), now: at(21), focused: false))
        #expect(p.count == 1)
        _ = s.apply(ev("PermissionRequest"), now: at(30), focused: false)
        p = permissions(s.apply(ev("Notification", type: "permission_prompt"), now: at(35), focused: false))
        #expect(p.isEmpty)
        // A tool more than 2 minutes old is not the one asking.
        p = permissions(s.apply(ev("Notification", type: "permission_prompt"), now: at(200), focused: false))
        #expect(p.isEmpty)
    }

    @Test func announcedSessionSwitchEndsThePreviousOne() {
        var s = started()
        let next = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
        let fx = s.apply(ev("SessionStart", session: next), now: at(50), focused: false)
        #expect(s.currentSessionID == next)
        #expect(s.sessionIDs == [own, next])
        #expect(s.sessionStarts[next] == at(50))
        #expect(fx.contains { if case .sessionEnded(let id, let start) = $0 { id == own && start == t0 } else { false } })
        // Back to a session it had (/resume): accepted without a SessionStart.
        _ = s.apply(ev("UserPromptSubmit", session: own), now: at(60), focused: false)
        #expect(s.currentSessionID == own)
    }

    @Test func unannouncedSessionIsIgnored() {
        var s = started()
        let stranger = "99999999-8888-7777-6666-555555555555"
        let fx = s.apply(ev("Stop", session: stranger), now: at(5), focused: false)
        #expect(fx.isEmpty)
        #expect(s.currentSessionID == own)
        #expect(s.status == .idle)
        // An invalid id is no session switch either.
        _ = s.apply(ev("UserPromptSubmit", session: "../../etc"), now: at(6), focused: false)
        #expect(s.currentSessionID == own)
    }

    @Test func postToolUseEditRecordsTheFile() {
        var s = started()
        _ = s.apply(ev("PostToolUse", tool: "Edit", input: ["file_path": "/p/a.swift"]), now: at(2), focused: false)
        _ = s.apply(ev("PostToolUse", tool: "NotebookEdit", input: ["notebook_path": "/p/n.ipynb"]), now: at(3), focused: false)
        _ = s.apply(ev("PostToolUse", tool: "Read", input: ["file_path": "/p/b.swift"]), now: at(4), focused: false)
        #expect(s.recentEdits == ["/p/a.swift": at(2), "/p/n.ipynb": at(3)])
        #expect(s.filesBySession[own] == ["/p/a.swift", "/p/n.ipynb"])
    }

    @Test func sessionEndMakesItAShell() {
        var s = started()
        let fx = s.apply(ev("SessionEnd"), now: at(9), focused: false)
        #expect(s.status == .shell)
        #expect(fx.contains { if case .sessionEnded(let id, _) = $0 { id == own } else { false } })
        // The shell's line after claude exited changes nothing more.
        #expect(s.apply(HookEvent(name: HookEvent.claudeExited, exitCode: 0), now: at(10), focused: false).isEmpty)
        #expect(s.failure == nil)
    }

    @Test func claudeThatNeverStartedIsReported() {
        var s = InstanceState(sessionID: own, now: t0)
        _ = s.apply(HookEvent(name: HookEvent.claudeExited, exitCode: 127), now: at(1), focused: false)
        #expect(s.status == .shell)
        #expect(s.failure == "claude not found")
        #expect(s.needsAttention)
        var other = InstanceState(sessionID: own, now: t0)
        _ = other.apply(HookEvent(name: HookEvent.claudeExited, exitCode: 1), now: at(1), focused: true)
        #expect(other.failure == "Claude didn't start")
        // A crash while working (no SessionEnd): a shell, no failure.
        var crashed = started()
        _ = crashed.apply(ev("UserPromptSubmit"), now: at(2), focused: false)
        _ = crashed.apply(HookEvent(name: HookEvent.claudeExited, exitCode: 134), now: at(3), focused: false)
        #expect(crashed.status == .shell)
        #expect(crashed.failure == nil)
    }
}

struct HookEventTests {
    @Test func parsesAnEventLine() throws {
        let line = #"{"session_id":"abc","hook_event_name":"StopFailure","error":"rate_limit","last_assistant_message":"Limit reached"}"#
        let e = try #require(HookEvent.parse(Data(line.utf8)))
        #expect(e.name == "StopFailure" && e.sessionID == "abc" && e.error == "rate_limit" && e.errorText == "Limit reached")
        #expect(HookEvent.parse(Data(#"{"no":"event"}"#.utf8)) == nil)
        #expect(HookEvent.parse(Data("not json".utf8)) == nil)
    }

    @Test func largeLinesArePickedApartWithoutDecoding() throws {
        let content = String(repeating: #"x \"file_path\": \"/fake\" \\ "#, count: 20_000)
        let line = #"{"session_id":"s-1","transcript_path":"/t.jsonl","hook_event_name": "PreToolUse","tool_name":"Write","tool_input":{"content":""#
            + content + #"","file_path":"/p/big \"quoted\".txt"}}"#
        let data = Data(line.utf8)
        #expect(data.count > HookEvent.largeLine)
        let e = try #require(HookEvent.parse(data))
        #expect(e.name == "PreToolUse")
        #expect(e.sessionID == "s-1")
        #expect(e.toolName == "Write")
        #expect(e.toolInput?["file_path"] as? String == #"/p/big "quoted".txt"#)
        #expect(e.message == nil)
    }

    @Test func stringValueSkipsAValueEqualToTheKey() {
        let d = Data(#"{"a":"tool_name","tool_name" : "Edit"}"#.utf8)
        #expect(HookEvent.stringValue(forKey: "tool_name", in: d) == "Edit")
        #expect(HookEvent.stringValue(forKey: "missing", in: d) == nil)
        #expect(HookEvent.stringValue(forKey: "n", in: Data(#"{"n":3}"#.utf8)) == nil)
    }

    @Test func leavingTheShellClosesThePaneButACrashKeepsIt() {
        let t = Date(timeIntervalSince1970: 1_000)
        // claude quit, then `exit` in the shell.
        var s = InstanceState(sessionID: "s-1", now: t)
        _ = s.apply(HookEvent(name: HookEvent.claudeExited, exitCode: 0), now: t, focused: true)
        #expect(s.status == .shell)
        let left = s.processEnded(now: t)
        #expect(left.closePane && s.status == .exited)
        // A second report (closing the pane terminates it) doesn't close again.
        #expect(!s.processEnded(now: t).closePane)
        // The process died before claude ever exited: keep the pane to show why.
        var died = InstanceState(sessionID: "s-2", now: t)
        #expect(!died.processEnded(now: t).closePane)
        #expect(died.status == .exited)
    }

    @Test func startCommandReportsClaudesExitAndDropsTheVariables() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("maestro-start-\(UUID().uuidString)")
        let bin = dir.appendingPathComponent("bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let events = dir.appendingPathComponent("events.jsonl")
        // The final shell prints whether MAESTRO_EVENTS is still set.
        let shell = dir.appendingPathComponent("fake-shell")
        try "#!/bin/sh\necho \"after:${MAESTRO_EVENTS:-unset}\"\n".write(to: shell, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: shell.path)

        func run() -> Shell.Result {
            let cmd = ClaudeInstance.startCommand(sessionID: "abc-1", resume: false, extraArgs: "--model haiku",
                                                  settings: "/s/settings.json", shell: shell.path)
            return Shell.run(executable: "/bin/sh", args: ["-c", cmd],
                             env: ["PATH": bin.path + ":/usr/bin:/bin", "MAESTRO_EVENTS": events.path], timeout: 10)
        }
        // No claude on PATH.
        var r = run()
        #expect(r.out.contains("after:unset"))
        var lines = try String(contentsOf: events, encoding: .utf8).split(separator: "\n")
        var e = try #require(HookEvent.parse(Data(lines[0].utf8)))
        #expect(e.name == HookEvent.claudeExited && e.exitCode == 127)
        // A claude that fails, and sees its arguments.
        try "#!/bin/sh\necho \"args:$*\"\nexit 3\n".write(to: bin.appendingPathComponent("claude"), atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bin.appendingPathComponent("claude").path)
        r = run()
        #expect(r.out.contains("args:--session-id abc-1 --settings /s/settings.json --model haiku"))
        lines = try String(contentsOf: events, encoding: .utf8).split(separator: "\n")
        e = try #require(HookEvent.parse(Data(lines[1].utf8)))
        #expect(e.exitCode == 3)
        try? FileManager.default.removeItem(at: dir)
    }
}
