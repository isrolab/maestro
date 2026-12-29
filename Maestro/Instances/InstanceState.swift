import Foundation

/// What a Claude instance is doing, worked out from its hook events: a value type without the terminal, so the
/// rules are unit tested. `ClaudeInstance` applies each event and acts on the returned effects.
struct InstanceState {
    enum Effect {
        /// (previous status, since when)
        case statusChanged(old: InstanceStatus, since: Date)
        /// A turn finished or Claude asks for something (notify).
        case turnFinished(message: String?)
        /// Claude asked for permission: (tool, its input).
        case permission(tool: String, input: [String: Any]?)
        /// A session ended or was replaced (/clear, /resume): (session id, its start).
        case sessionEnded(id: String, start: Date)
        /// A turn ended on an API error: (error type, Claude Code's message).
        case failure(kind: String, text: String)
        /// Claude answered (a tool call or a finished turn): the API works.
        case reply
    }

    static let editTools = ClaudeTools.edit

    private(set) var status: InstanceStatus = .starting
    private(set) var statusSince: Date
    var needsAttention = false
    /// Last notification text from Claude (e.g. a permission request).
    private(set) var lastMessage: String?
    /// The last turn ended on an API error (payment, limit, servers…), or claude didn't start: a headline,
    /// until a turn works.
    private(set) var failure: String?
    /// Every session id this instance has used (a /clear or /resume starts a new one); the last is current.
    private(set) var sessionIDs: [String]
    private(set) var sessionStarts: [String: Date]
    let startedAt: Date
    /// Files edited (absolute path → last edit).
    private(set) var recentEdits: [String: Date] = [:]
    /// Files edited per session, for the session summary.
    private(set) var filesBySession: [String: Set<String>] = [:]

    private var workingStartedAt: Date?
    private var lastTool: (name: String, input: [String: Any]?, time: Date)?
    private var lastPermissionRequest: Date?

    var currentSessionID: String { sessionIDs.last ?? "" }

    init(sessionID: String, now: Date) {
        sessionIDs = [sessionID]
        sessionStarts = [sessionID: now]
        startedAt = now
        statusSince = now
    }

    /// `focused`: you are looking at the instance's terminal (then it doesn't ask for attention).
    mutating func apply(_ e: HookEvent, now: Date, focused: Bool) -> [Effect] {
        var effects: [Effect] = []
        if let sid = e.sessionID, ClaudeInstance.isValidSessionID(sid), sid != currentSessionID {
            // A new session only when Claude Code announces it (/clear, /resume: SessionStart) or it is one this
            // instance already had. Anything else (another claude writing to this file) is ignored.
            guard e.name == "SessionStart" || sessionIDs.contains(sid) else { return [] }
            let previous = currentSessionID
            sessionIDs.removeAll { $0 == sid }
            sessionIDs.append(sid)
            if sessionStarts[sid] == nil { sessionStarts[sid] = now }
            if !previous.isEmpty { effects.append(.sessionEnded(id: previous, start: sessionStarts[previous] ?? startedAt)) }
        }
        if e.name == "PreToolUse", let tool = e.toolName { lastTool = (tool, e.toolInput, now) }
        if e.name == "PostToolUse", let tool = e.toolName, Self.editTools.contains(tool),
           let file = e.toolInput?["file_path"] as? String ?? e.toolInput?["notebook_path"] as? String {
            recentEdits[file] = now
            filesBySession[currentSessionID, default: []].insert(file)
        }
        switch e.name {
        case "SessionStart":
            if status == .starting || status == .shell { effects += setStatus(.idle, now: now) }
        case "UserPromptSubmit", "PreToolUse", "PostToolUse", "SubagentStart":
            if e.name == "PreToolUse" { failure = nil; effects.append(.reply) }
            if status != .working { workingStartedAt = now }
            lastMessage = nil
            needsAttention = false
            effects += setStatus(.working, now: now)
        case "PermissionRequest":
            lastPermissionRequest = now
            // Name and input from one source: mixing this request's name with the previous tool's input could
            // describe a different request.
            if let tool = e.toolName { effects.append(.permission(tool: tool, input: e.toolInput)) }
            else if let t = lastTool { effects.append(.permission(tool: t.name, input: t.input)) }
        case "Notification":
            // Claude Code's reminder after 60 s without input: the turn already finished (and notified).
            if e.notificationType == "idle_prompt" {
                if status == .working { effects += setStatus(.waiting, now: now) }
                break
            }
            lastMessage = e.message
            let isPermission = e.notificationType == "permission_prompt"
                || (e.notificationType == nil && (e.message ?? "").localizedCaseInsensitiveContains("permission"))
            // Older Claude Code versions have no PermissionRequest hook: use the tool that was about to run.
            if isPermission, lastPermissionRequest.map({ now.timeIntervalSince($0) > 10 }) ?? true,
               let t = lastTool, now.timeIntervalSince(t.time) < 120 {
                effects.append(.permission(tool: t.name, input: t.input))
            }
            effects += setStatus(.waiting, now: now)
            needsAttention = !focused
            effects.append(.turnFinished(message: lastMessage))
        case "Stop":
            failure = nil
            effects.append(.reply)
            effects += setStatus(.waiting, now: now)
            needsAttention = !focused
            let worked = workingStartedAt.map { now.timeIntervalSince($0) } ?? 0
            workingStartedAt = nil
            if worked > 5 { effects.append(.turnFinished(message: nil)) }
        case "StopFailure":
            // Instead of Stop when an API error ended the turn.
            let kind = e.error ?? "unknown"
            let text = e.errorText ?? ""
            workingStartedAt = nil
            failure = ServiceStatus.isBlocking(kind: kind, text: text) ? ServiceStatus.headline(kind: kind, text: text) : nil
            lastMessage = text.isEmpty ? nil : text
            effects += setStatus(.waiting, now: now)
            needsAttention = !focused
            effects.append(.failure(kind: kind, text: text))
        case "SessionEnd":
            effects.append(.sessionEnded(id: currentSessionID, start: sessionStarts[currentSessionID] ?? startedAt))
            effects += setStatus(.shell, now: now)
            needsAttention = false
        case HookEvent.claudeExited:
            // Claude never reported a session: it isn't installed, or it failed before starting.
            if status == .starting {
                let code = e.exitCode ?? -1
                failure = code == 127 ? "claude not found" : "Claude didn't start"
                lastMessage = code == 127
                    ? "The shell couldn't find `claude` (exit 127). Install Claude Code or add it to your PATH, then restart."
                    : "`claude` exited with code \(code) before starting a session. See the terminal, then restart."
                needsAttention = !focused
            }
            if status != .shell && status != .exited { effects += setStatus(.shell, now: now) }
        default: break
        }
        return effects
    }

    /// The pane's process is gone. True when it was the shell left after claude (`exit`, ⌃D): nothing remains to
    /// use, so the pane closes. Otherwise it stays, "Exited", with whatever the terminal says about why.
    mutating func processEnded(now: Date) -> (effects: [Effect], closePane: Bool) {
        let wasShell = status == .shell
        needsAttention = false
        return (setStatus(.exited, now: now), wasShell)
    }

    mutating func setStatus(_ s: InstanceStatus, now: Date) -> [Effect] {
        guard s != status else { return [] }
        let old = status, since = statusSince
        status = s
        statusSince = now
        return [.statusChanged(old: old, since: since)]
    }
}
