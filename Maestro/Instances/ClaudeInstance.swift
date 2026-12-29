import AppKit
import SwiftTerm

/// What a Claude instance is doing, as reported by its Claude Code hooks.
enum InstanceStatus: String, Codable {
    case starting      // process launched, no hook event yet
    case working       // a prompt is being processed / tools are running
    case waiting       // Claude finished or asks for something: your turn
    case idle          // session started, no prompt yet
    case shell         // claude exited; the pane is a plain shell
    case exited        // the whole process is gone

    var label: String {
        switch self {
        case .starting: "Starting"
        case .working: "Working"
        case .waiting: "Waiting for you"
        case .idle: "Idle"
        case .shell: "Shell"
        case .exited: "Exited"
        }
    }
}

/// One running `claude` process in a pseudo-terminal.
@MainActor @Observable
final class ClaudeInstance: Identifiable {
    let id: UUID
    var name: String
    let cwd: String
    /// Window this instance is shown in.
    var windowID: UUID?
    var status: InstanceStatus = .starting
    var needsAttention = false
    /// Last notification text from Claude (e.g. a permission request).
    var lastMessage: String?
    /// The last turn ended on an API error (payment, limit, servers…): its headline, until a turn works.
    var failure: String?
    var statusSince = Date()
    var terminalTitle: String = ""
    /// Every session id this instance has used (a /clear or /resume starts a new one).
    private(set) var sessionIDs: [String]
    var currentSessionID: String { sessionIDs.last ?? "" }
    let startedAt = Date()
    /// Resident memory of the instance's process tree, in bytes.
    var memoryBytes: UInt64 = 0
    var cpuPercent: Double = 0

    @ObservationIgnored let terminal: MaestroTerminalView
    @ObservationIgnored private var eventsURL: URL
    @ObservationIgnored private var eventsOffset: UInt64 = 0
    @ObservationIgnored private var statusDate: Date?
    /// Context window used by the current conversation, from the status line (0…100).
    var contextPercent: Double?
    @ObservationIgnored private var workingStartedAt: Date?
    @ObservationIgnored var onTurnFinished: ((ClaudeInstance, String?) -> Void)?
    /// (instance, previous status, since when)
    @ObservationIgnored var onStatusChange: ((ClaudeInstance, InstanceStatus, Date) -> Void)?
    /// Claude asked for permission: (instance, tool, tool input)
    @ObservationIgnored var onPermission: ((ClaudeInstance, String, [String: Any]?) -> Void)?
    /// A session ended or was replaced (/clear, /resume): (instance, session id, its start)
    @ObservationIgnored var onSessionEnded: ((ClaudeInstance, String, Date) -> Void)?
    /// A turn ended on an API error: (instance, error type, Claude Code's message)
    @ObservationIgnored var onFailure: ((ClaudeInstance, String, String) -> Void)?
    /// Claude answered (a tool call or a finished turn): the API works.
    @ObservationIgnored var onReply: ((ClaudeInstance) -> Void)?

    /// Files this instance edited (absolute path → last edit), from its hooks.
    var recentEdits: [String: Date] = [:]
    /// Files edited per session, for the session summary.
    @ObservationIgnored var filesBySession: [String: Set<String>] = [:]
    @ObservationIgnored var sessionStarts: [String: Date] = [:]
    @ObservationIgnored private var lastTool: (name: String, input: [String: Any]?, time: Date)?
    @ObservationIgnored private var lastPermissionRequest: Date?
    @ObservationIgnored private lazy var delegateBox = TerminalDelegate(owner: self)

    init(id: UUID = UUID(), name: String, cwd: String, windowID: UUID?, resumeSessionID: String?, fontSize: CGFloat, extraArgs: String) {
        self.id = id
        self.name = name
        self.cwd = cwd
        self.windowID = windowID
        // A resumed id goes into a shell command line: anything but letters, digits and dashes starts a new session.
        let resumeSessionID = resumeSessionID.flatMap { Self.isValidSessionID($0) ? $0 : nil }
        let session = resumeSessionID ?? UUID().uuidString.lowercased()
        self.sessionIDs = [session]
        self.sessionStarts[session] = Date()
        self.eventsURL = AppPaths.events.appendingPathComponent("\(id.uuidString).jsonl")
        self.terminal = MaestroTerminalView(frame: NSRect(x: 0, y: 0, width: 800, height: 500))
        terminal.owner = self
        TerminalTheme.apply(to: terminal, fontSize: fontSize)
        terminal.processDelegate = delegateBox
        launch(resume: resumeSessionID != nil, extraArgs: extraArgs)
    }

    var pid: pid_t { terminal.process?.shellPid ?? 0 }

    private func launch(resume: Bool, extraArgs: String) {
        FileManager.default.createFile(atPath: eventsURL.path, contents: nil)
        eventsOffset = 0
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        var claude = "claude "
        claude += (resume ? "--resume " : "--session-id ") + shellQuote(currentSessionID)
        claude += " --settings \(shellQuote(AppPaths.hookSettings.path))"
        if !extraArgs.trimmingCharacters(in: .whitespaces).isEmpty { claude += " " + extraArgs }
        // Run claude through a login shell so PATH etc. match your Terminal,
        // and keep the pane alive as a shell after claude exits.
        let command = "\(claude); printf '\\n[claude exited — this pane is now a shell]\\n'; exec \(shell) -l -i"

        var env = ProcessInfo.processInfo.environment
        env["TERM"] = "xterm-256color"
        env["COLORTERM"] = "truecolor"
        env["LANG"] = env["LANG"] ?? "en_US.UTF-8"
        env["MAESTRO_EVENTS"] = eventsURL.path
        env["MAESTRO_INSTANCE"] = id.uuidString
        env["MAESTRO_HOOK"] = AppPaths.hookScript.path
        terminal.startProcess(executable: shell,
                              args: ["-l", "-i", "-c", command],
                              environment: env.map { "\($0.key)=\($0.value)" },
                              execName: nil,
                              currentDirectory: cwd)
    }

    func terminate() {
        terminal.terminate()
        status = .exited
        try? FileManager.default.removeItem(at: eventsURL)
        try? FileManager.default.removeItem(atPath: eventsURL.path + ".status")
    }

    /// You looked at it: drop the highlight (the status stays "Waiting for you").
    func markSeen() {
        if needsAttention { needsAttention = false }
    }

    /// Claude Code session ids are UUIDs: letters, digits and dashes only (they are used in shell commands and
    /// file names).
    nonisolated static func isValidSessionID(_ s: String) -> Bool {
        !s.isEmpty && s.count <= 64 && s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
    }

    // MARK: Hook events

    /// Reads the latest status line payload (plan usage, context) if it changed.
    func pollStatusLine(into plan: PlanUsage) {
        let url = URL(fileURLWithPath: eventsURL.path + ".status")
        guard let mtime = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date,
              mtime != statusDate,
              let data = try? Data(contentsOf: url),
              let obj = readJSONObject(data) else { return }
        statusDate = mtime
        plan.ingest(statusJSON: obj, at: mtime)
        if let cw = obj["context_window"] as? [String: Any], let pct = (cw["used_percentage"] as? NSNumber)?.doubleValue {
            contextPercent = pct
        }
    }

    /// Read the hook events appended since the last call.
    func pollEvents() {
        guard let fh = try? FileHandle(forReadingFrom: eventsURL) else { return }
        defer { try? fh.close() }
        guard let size = try? fh.seekToEnd(), size > eventsOffset else { return }
        try? fh.seek(toOffset: eventsOffset)
        guard let data = try? fh.read(upToCount: Int(size - eventsOffset)),
              let lastNewline = data.lastIndex(of: 0x0A) else { return }
        let complete = data[data.startIndex...lastNewline]
        eventsOffset += UInt64(complete.count)
        for line in complete.split(separator: 0x0A) {
            guard let obj = readJSONObject(Data(line)),
                  let event = obj["hook_event_name"] as? String else { continue }
            handle(event: event, payload: obj)
        }
    }

    private func handle(event: String, payload: [String: Any]) {
        if let sid = payload["session_id"] as? String, Self.isValidSessionID(sid), sid != currentSessionID {
            let previous = currentSessionID
            sessionIDs.removeAll { $0 == sid }
            sessionIDs.append(sid)
            if sessionStarts[sid] == nil { sessionStarts[sid] = Date() }
            if !previous.isEmpty { onSessionEnded?(self, previous, sessionStarts[previous] ?? startedAt) }
        }
        let toolName = payload["tool_name"] as? String
        let toolInput = payload["tool_input"] as? [String: Any]
        if event == "PreToolUse", let toolName { lastTool = (toolName, toolInput, Date()) }
        if event == "PostToolUse", let toolName, ["Edit", "Write", "MultiEdit", "NotebookEdit"].contains(toolName),
           let file = toolInput?["file_path"] as? String ?? toolInput?["notebook_path"] as? String {
            recentEdits[file] = Date()
            filesBySession[currentSessionID, default: []].insert(file)
        }
        switch event {
        case "SessionStart":
            if status == .starting || status == .shell { setStatus(.idle) }
        case "UserPromptSubmit", "PreToolUse", "PostToolUse", "SubagentStart":
            if event == "PreToolUse" { failure = nil; onReply?(self) }
            if status != .working { workingStartedAt = Date() }
            lastMessage = nil
            needsAttention = false
            setStatus(.working)
        case "PermissionRequest":
            lastPermissionRequest = Date()
            // Name and input from one source: mixing this request's name with the previous tool's input could
            // describe a different request.
            if let toolName { onPermission?(self, toolName, toolInput) }
            else if let t = lastTool { onPermission?(self, t.name, t.input) }
        case "Notification":
            let kind = payload["notification_type"] as? String
            // Claude Code's reminder after 60 s without input: the turn already finished (and notified).
            if kind == "idle_prompt" {
                if status == .working { setStatus(.waiting) }
                break
            }
            lastMessage = payload["message"] as? String
            let isPermission = kind == "permission_prompt" || (kind == nil && (lastMessage ?? "").localizedCaseInsensitiveContains("permission"))
            // Older Claude Code versions have no PermissionRequest hook: use the tool that was about to run.
            if isPermission, lastPermissionRequest.map({ Date().timeIntervalSince($0) > 10 }) ?? true,
               let t = lastTool, Date().timeIntervalSince(t.time) < 120 {
                onPermission?(self, t.name, t.input)
            }
            setStatus(.waiting)
            needsAttention = !terminal.isFocused
            onTurnFinished?(self, lastMessage)
        case "Stop":
            failure = nil
            onReply?(self)
            setStatus(.waiting)
            needsAttention = !terminal.isFocused
            let worked = workingStartedAt.map { Date().timeIntervalSince($0) } ?? 0
            workingStartedAt = nil
            if worked > 5 { onTurnFinished?(self, nil) }
        case "StopFailure":
            // Instead of Stop when an API error ended the turn.
            let kind = payload["error"] as? String ?? "unknown"
            let text = payload["last_assistant_message"] as? String ?? payload["error_details"] as? String ?? ""
            workingStartedAt = nil
            failure = ServiceStatus.isBlocking(kind: kind, text: text) ? ServiceStatus.headline(kind: kind, text: text) : nil
            lastMessage = text.isEmpty ? nil : text
            setStatus(.waiting)
            needsAttention = !terminal.isFocused
            onFailure?(self, kind, text)
        case "SessionEnd":
            onSessionEnded?(self, currentSessionID, sessionStarts[currentSessionID] ?? startedAt)
            setStatus(.shell)
            needsAttention = false
        default: break
        }
    }

    fileprivate func setStatus(_ s: InstanceStatus) {
        guard s != status else { return }
        let old = status, since = statusSince
        status = s
        statusSince = Date()
        onStatusChange?(self, old, since)
    }

    fileprivate func processEnded() {
        setStatus(.exited)
        needsAttention = false
    }
}

/// Terminal view that reports focus to its instance.
final class MaestroTerminalView: LocalProcessTerminalView {
    weak var owner: ClaudeInstance?
    var isFocused: Bool { window?.isKeyWindow == true && window?.firstResponder === self }
}

private final class TerminalDelegate: LocalProcessTerminalViewDelegate {
    weak var owner: ClaudeInstance?
    init(owner: ClaudeInstance) { self.owner = owner }

    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}
    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {
        MainActor.assumeIsolated { owner?.terminalTitle = title }
    }
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func processTerminated(source: TerminalView, exitCode: Int32?) {
        Task { @MainActor [weak owner] in owner?.processEnded() }
    }
}

enum TerminalTheme {
    static let background = NSColor(calibratedRed: 0.09, green: 0.09, blue: 0.10, alpha: 1)

    @MainActor static func apply(to view: TerminalView, fontSize: CGFloat) {
        view.font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        view.nativeBackgroundColor = background
        view.nativeForegroundColor = NSColor(calibratedWhite: 0.90, alpha: 1)
        view.caretColor = NSColor.systemOrange
        view.optionAsMetaKey = true
    }
}

func shellQuote(_ s: String) -> String {
    "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
}
