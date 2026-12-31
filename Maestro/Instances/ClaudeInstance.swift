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
    /// Status, session ids, edited files…, from the hook events (`InstanceState` has the rules).
    private(set) var state: InstanceState
    var status: InstanceStatus { state.status }
    var statusSince: Date { state.statusSince }
    var needsAttention: Bool { state.needsAttention }
    /// Last notification text from Claude (e.g. a permission request).
    var lastMessage: String? { state.lastMessage }
    /// The last turn ended on an API error (payment, limit, servers…), or claude didn't start: its headline,
    /// until a turn works.
    var failure: String? { state.failure }
    /// Every session id this instance has used (a /clear or /resume starts a new one).
    var sessionIDs: [String] { state.sessionIDs }
    var currentSessionID: String { state.currentSessionID }
    var startedAt: Date { state.startedAt }
    /// Resident memory of the instance's process tree, in bytes.
    var memoryBytes: UInt64 = 0
    var cpuPercent: Double = 0

    @ObservationIgnored let terminal: MaestroTerminalView
    @ObservationIgnored private var eventsURL: URL
    @ObservationIgnored private var eventsOffset: UInt64 = 0
    @ObservationIgnored private var statusDate: Date?
    /// Context window used by the current conversation, from the status line (0…100).
    var contextPercent: Double?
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
    /// You left the shell that follows claude (`exit`, ⌃D): the pane has nothing left to run.
    @ObservationIgnored var onShellExited: ((ClaudeInstance) -> Void)?

    /// Files this instance edited (absolute path → last edit), from its hooks.
    var recentEdits: [String: Date] { state.recentEdits }
    /// Files edited per session, for the session summary.
    var filesBySession: [String: Set<String>] { state.filesBySession }
    var sessionStarts: [String: Date] { state.sessionStarts }
    @ObservationIgnored private lazy var delegateBox = TerminalDelegate(owner: self)

    init(id: UUID = UUID(), name: String, cwd: String, windowID: UUID?, resumeSessionID: String?, fontSize: CGFloat, extraArgs: String,
         paths: SupportPaths = .standard, starts: Bool = true) {
        self.id = id
        self.name = name
        self.cwd = cwd
        self.windowID = windowID
        // A resumed id goes into a shell command line: anything but letters, digits and dashes starts a new session.
        let resumeSessionID = resumeSessionID.flatMap { Self.isValidSessionID($0) ? $0 : nil }
        let session = resumeSessionID ?? UUID().uuidString.lowercased()
        self.state = InstanceState(sessionID: session, now: Date())
        self.eventsURL = paths.events.appendingPathComponent("\(id.uuidString).jsonl")
        self.terminal = MaestroTerminalView(frame: NSRect(x: 0, y: 0, width: 800, height: 500))
        terminal.owner = self
        TerminalTheme.apply(to: terminal, fontSize: fontSize)
        terminal.processDelegate = delegateBox
        if starts { launch(resume: resumeSessionID != nil, extraArgs: extraArgs, paths: paths) }      // not in tests
    }

    var pid: pid_t { terminal.process?.shellPid ?? 0 }

    private func launch(resume: Bool, extraArgs: String, paths: SupportPaths) {
        FileManager.default.createFile(atPath: eventsURL.path, contents: nil)
        eventsOffset = 0
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        let command = Self.startCommand(sessionID: currentSessionID, resume: resume, extraArgs: extraArgs,
                                        settings: paths.hookSettings.path, shell: shell)

        var env = ProcessInfo.processInfo.environment
        env["TERM"] = "xterm-256color"
        env["COLORTERM"] = "truecolor"
        env["LANG"] = env["LANG"] ?? "en_US.UTF-8"
        env["MAESTRO_EVENTS"] = eventsURL.path
        env["MAESTRO_INSTANCE"] = id.uuidString
        env["MAESTRO_HOOK"] = paths.hookScript.path
        terminal.startProcess(executable: shell,
                              args: ["-l", "-i", "-c", command],
                              environment: env.map { "\($0.key)=\($0.value)" },
                              execName: nil,
                              currentDirectory: cwd)
    }

    /// The pane's command, run by `shell -l -i -c` so PATH etc. match your Terminal. After claude exits (or isn't
    /// found) it tells the app with its exit status, then the pane stays a plain shell without the MAESTRO_*
    /// variables (a claude you start there by hand is not this instance).
    nonisolated static func startCommand(sessionID: String, resume: Bool, extraArgs: String, settings: String,
                                         shell: String) -> String {
        var claude = "claude "
        claude += (resume ? "--resume " : "--session-id ") + shellQuote(sessionID)
        claude += " --settings \(shellQuote(settings))"
        if !extraArgs.trimmingCharacters(in: .whitespaces).isEmpty { claude += " " + extraArgs }
        // fish has no $?; the line is written by /bin/sh whatever your shell is.
        let exitStatus = (shell as NSString).lastPathComponent == "fish" ? "$status" : "$?"
        let report = #"[ -n "$MAESTRO_EVENTS" ] && printf "{\"hook_event_name\":\"\#(HookEvent.claudeExited)\",\"exit_code\":%d}\n" "$1" >> "$MAESTRO_EVENTS""#
        return "\(claude); /bin/sh -c \(shellQuote(report)) maestro \(exitStatus); "
            + "printf '\\n[claude exited — this pane is now a shell; type exit to close it]\\n'; "
            + "exec /usr/bin/env -u MAESTRO_EVENTS -u MAESTRO_INSTANCE -u MAESTRO_HOOK \(shellQuote(shell)) -l -i"
    }

    func terminate() {
        terminal.terminate()
        _ = state.setStatus(.exited, now: Date())   // no status callback: closing already logged the span
        try? FileManager.default.removeItem(at: eventsURL)
        try? FileManager.default.removeItem(atPath: eventsURL.path + ".status")
    }

    /// You looked at it: drop the highlight (the status stays "Waiting for you").
    func markSeen() {
        if state.needsAttention { state.needsAttention = false }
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
            guard let event = HookEvent.parse(Data(line)) else { continue }
            handle(event)
        }
    }

    func handle(_ event: HookEvent) {
        apply(state.apply(event, now: Date(), focused: terminal.isFocused))
    }

    private func apply(_ effects: [InstanceState.Effect]) {
        for effect in effects {
            switch effect {
            case .statusChanged(let old, let since): onStatusChange?(self, old, since)
            case .turnFinished(let message): onTurnFinished?(self, message)
            case .permission(let tool, let input): onPermission?(self, tool, input)
            case .sessionEnded(let id, let start): onSessionEnded?(self, id, start)
            case .failure(let kind, let text): onFailure?(self, kind, text)
            case .reply: onReply?(self)
            }
        }
    }

    fileprivate func processEnded() {
        pollEvents()   // claude's own exit may not have been read yet (polled every 0.5 s)
        let ended = state.processEnded(now: Date())
        apply(ended.effects)
        if ended.closePane { onShellExited?(self) }
    }
}

/// Terminal view that reports focus to its instance.
final class MaestroTerminalView: LocalProcessTerminalView {
    weak var owner: ClaudeInstance?
    var isFocused: Bool { window?.isKeyWindow == true && window?.firstResponder === self }

    /// The line next to a terminal shows its resize cursor, even over the terminal's edge.
    override func pointerCursor(modifiers: NSEvent.ModifierFlags) -> NSCursor {
        ResizeCursor.current ?? super.pointerCursor(modifiers: modifiers)
    }

    override func pointerShowsHand(overLink link: String, isExplicit: Bool) -> Bool {
        ResizeCursor.current == nil && super.pointerShowsHand(overLink: link, isExplicit: isExplicit)
    }
}

private final class TerminalDelegate: LocalProcessTerminalViewDelegate {
    weak var owner: ClaudeInstance?
    init(owner: ClaudeInstance) { self.owner = owner }

    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}
    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {}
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
