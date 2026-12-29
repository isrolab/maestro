import AppKit
import SwiftUI
import UserNotifications

enum WindowRole: String, Codable, CaseIterable, Identifiable {
    case terminals, dashboard
    var id: String { rawValue }
    var label: String { self == .terminals ? "Terminals" : "Dashboard" }
}

enum PaneLayout: String, Codable, CaseIterable, Identifiable {
    case grid, tabs
    var id: String { rawValue }
}

/// The side panel's tabs. Code: Git and the project's files. Activity: instances, timeline, charts, sessions.
enum InspectorTab: String, Codable, CaseIterable, Identifiable {
    case code = "Code", activity = "Activity"
    var id: String { rawValue }

    /// Also accepts the names of the four panels there were before 2026-12-25 (saved window settings, `--panel`).
    init?(name: String) {
        switch name.lowercased() {
        case "code", "git", "files": self = .code
        case "activity", "usage": self = .activity
        default: return nil
        }
    }

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = InspectorTab(name: raw) ?? .code
    }
}

/// Per-window settings, kept across launches (macOS restores the windows).
struct WindowConfig: Codable, Hashable {
    var role: WindowRole = .terminals
    var layout: PaneLayout = .grid
    var columns: Int = 0            // 0 = automatic
    var projectPath: String?
    var showInspector = true
    var inspectorTab: InspectorTab = .code
    var selectedInstanceID: UUID?  // tab shown in tabs layout / zoomed pane
    var zoomed = false
}

struct SavedInstance: Codable {
    var id: UUID
    var name: String
    var cwd: String
    var windowID: UUID?
    var sessionID: String
}

@MainActor @Observable
final class AppModel {
    static let shared = AppModel()

    var instances: [ClaudeInstance] = []
    var windowConfigs: [UUID: WindowConfig] = [:]
    var openWindows: Set<UUID> = []
    var focusedInstanceID: UUID?
    var recentProjects: [String] = []

    let usage = UsageStore()
    let plan = PlanUsage()
    let activity = ActivityLog()
    let live = LiveSessions()
    let system = SystemMonitor()
    let layouts = LayoutStore()
    let account = ClaudeAccount()
    @ObservationIgnored var nsWindows: [UUID: NSWindow] = [:]
    @ObservationIgnored private var projects: [String: ProjectContext] = [:]
    @ObservationIgnored private var timer: Timer?

    // Settings (also editable in Settings…)
    var fontSize: Double {
        get { UserDefaults.standard.object(forKey: "fontSize") as? Double ?? 13 }
        set { UserDefaults.standard.set(newValue, forKey: "fontSize") }
    }
    var restoreInstances: Bool { UserDefaults.standard.object(forKey: "restoreInstances") as? Bool ?? true }
    var notificationsOn: Bool { UserDefaults.standard.object(forKey: "notifications") as? Bool ?? true }
    var claudeExtraArgs: String { UserDefaults.standard.string(forKey: "claudeExtraArgs") ?? "" }

    private init() {
        recentProjects = UserDefaults.standard.stringArray(forKey: "recentProjects") ?? []
        if let data = UserDefaults.standard.data(forKey: "windowConfigs"),
           let configs = try? JSONDecoder().decode([UUID: WindowConfig].self, from: data) {
            windowConfigs = configs
        }
    }

    func start() {
        HookSetup.install(clearEvents: true)
        GlobalTracking.repointIfChanged()
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
        usage.start()
        system.start()
        account.start()
        DashboardExport.shared.start()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
            MainActor.assumeIsolated { AppModel.shared.tick() }
        }
        if restoreInstances {
            if LaunchOptions.value("--project") == nil { restoreSavedInstances() }
            else { keptForNextLaunch = loadSavedInstances() }   // not resumed now, but not lost either
        }
        LaunchOptions.startSnapshots(model: self)
        UsageBarController.shared.restore()
    }

    private var tickCount = 0
    private func tick() {
        tickCount += 1
        for i in instances {
            i.pollEvents()
            if tickCount % 4 == 0 { i.pollStatusLine(into: plan) }
            if i.terminal.isFocused {
                if focusedInstanceID != i.id { focusedInstanceID = i.id }
                i.markSeen()
            }
        }
        if tickCount % 6 == 0 { system.sample(instances: instances) }
        if tickCount % 4 == 0 {
            pollGlobalStatus()
            for (time, obj) in live.poll() { plan.ingest(statusJSON: obj, at: time) }
        }
        if tickCount % 10 == 0 { checkConflicts() }
        if tickCount % 4 == 0, usage.version != outageCheckedVersion { checkTranscriptsForOutage() }
        if let r = outageRecovered, Date().timeIntervalSince(r.at) > 120 { outageRecovered = nil }
        if tickCount % 60 == 0 { activity.save() }
        let waiting = instances.filter(\.needsAttention).count
        let badge = waiting > 0 ? "\(waiting)" : nil
        if NSApp.dockTile.badgeLabel != badge { NSApp.dockTile.badgeLabel = badge }
    }

    @ObservationIgnored private var globalStatusDate: Date?
    var trackingAllSessions = GlobalTracking.isEnabled

    /// Status line input from Claude Code sessions outside Maestro (when tracking all sessions).
    private func pollGlobalStatus() {
        let path = AppPaths.globalStatus.path
        guard let mtime = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date,
              mtime != globalStatusDate,
              let data = FileManager.default.contents(atPath: path),
              let obj = readJSONObject(data) else { return }
        globalStatusDate = mtime
        plan.ingest(statusJSON: obj, at: mtime)
    }

    func toggleTrackAllSessions() {
        trackingAllSessions = GlobalTracking.toggleWithConfirmation()
    }

    // MARK: Windows

    func config(_ id: UUID) -> WindowConfig { windowConfigs[id] ?? WindowConfig(projectPath: recentProjects.first) }

    func update(_ id: UUID, _ change: (inout WindowConfig) -> Void) {
        var c = config(id)
        change(&c)
        windowConfigs[id] = c
        persistWindowConfigs()
    }

    private func persistWindowConfigs() {
        if let data = try? JSONEncoder().encode(windowConfigs) {
            UserDefaults.standard.set(data, forKey: "windowConfigs")
        }
    }

    @ObservationIgnored private var launchOptionsApplied = false

    func windowOpened(_ id: UUID) {
        openWindows.insert(id)
        if windowConfigs[id] == nil { update(id) { _ in } }
    }

    func migrateWindow(from old: UUID, to new: UUID) {
        for i in instances where i.windowID == old { i.windowID = new }
        if let oldConfig = windowConfigs[old] {
            if windowConfigs[new]?.projectPath == nil || !instances(in: new).isEmpty { windowConfigs[new] = oldConfig }
            windowConfigs[old] = nil
            persistWindowConfigs()
        }
        openWindows.remove(old)
        openWindows.insert(new)
        nsWindows[old] = nil
        saveInstances()
    }

    /// Called once the window's NSWindow exists.
    func windowReady(_ id: UUID) {
        openWindows.insert(id)
        if !launchOptionsApplied {
            launchOptionsApplied = true
            LaunchOptions.apply(to: id, model: self)
        }
    }

    func windowClosed(_ id: UUID) {
        openWindows.remove(id)
        releaseUnusedProjects()
        nsWindows[id] = nil
    }

    func instances(in window: UUID) -> [ClaudeInstance] { instances.filter { $0.windowID == window } }

    /// Instances you can't see: their window is closed or shows the dashboard (no terminals). Shown in every
    /// sidebar so they can be brought back.
    var unplacedInstances: [ClaudeInstance] {
        instances.filter { i in
            guard let w = i.windowID, openWindows.contains(w) else { return true }
            return config(w).role == .dashboard
        }
    }

    func windowTitle(_ id: UUID) -> String {
        let c = config(id)
        let project = c.projectPath.map { ($0 as NSString).lastPathComponent } ?? "No project"
        return c.role == .dashboard ? "\(project) — Dashboard" : project
    }

    // MARK: Projects

    func setProject(_ path: String, for window: UUID) {
        update(window) { $0.projectPath = path }
        releaseUnusedProjects()
        recentProjects.removeAll { $0 == path }
        recentProjects.insert(path, at: 0)
        recentProjects = Array(recentProjects.prefix(12))
        UserDefaults.standard.set(recentProjects, forKey: "recentProjects")
    }

    func chooseProject(for window: UUID) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Open Project"
        if panel.runModal() == .OK, let url = panel.url { setProject(url.path, for: window) }
    }

    func project(_ path: String) -> ProjectContext {
        if let m = projects[path] { return m }
        let m = ProjectContext(root: path)
        projects[path] = m
        return m
    }

    /// Stops watching and polling projects no open window shows any more (each one runs git every 15 s).
    private func releaseUnusedProjects() {
        let used = Set(openWindows.compactMap { config($0).projectPath })
        for (path, ctx) in projects where !used.contains(path) {
            ctx.stop()
            projects[path] = nil
        }
    }

    // MARK: Instances

    /// "<folder> #N" with the lowest N no instance uses: closing #1 of two and opening one gives #1, not a second #2.
    nonisolated static func freeName(base: String, taken: [String]) -> String {
        let used = Set(taken)
        var n = 1
        while used.contains("\(base) #\(n)") { n += 1 }
        return "\(base) #\(n)"
    }

    @discardableResult
    /// `launchArgs`: extra `claude` arguments for this instance only, after the ones from Settings (see `--claude-args`).
    /// `name`: keep an existing instance's name when it starts a new conversation (no transcript to resume yet).
    func newInstance(in window: UUID, cwd: String? = nil, name: String? = nil, resume: SavedInstance? = nil,
                     launchArgs: String = "") -> ClaudeInstance? {
        guard let dir = cwd ?? resume?.cwd ?? config(window).projectPath else {
            chooseProject(for: window)
            guard config(window).projectPath != nil else { return nil }
            return newInstance(in: window, launchArgs: launchArgs)
        }
        let name = name ?? resume?.name ?? Self.freeName(base: (dir as NSString).lastPathComponent, taken: instances.map(\.name))
        let inst = ClaudeInstance(id: resume?.id ?? UUID(), name: name, cwd: dir, windowID: window,
                                  resumeSessionID: resume?.sessionID,
                                  fontSize: CGFloat(fontSize),
                                  extraArgs: [claudeExtraArgs, launchArgs].filter { !$0.isEmpty }.joined(separator: " "))
        inst.onTurnFinished = { [weak self] inst, message in self?.notifyTurnFinished(inst, message: message) }
        inst.onStatusChange = { [weak self] inst, old, since in self?.logSpan(inst, status: old, since: since) }
        inst.onPermission = { [weak self] inst, tool, input in self?.logPermission(inst, tool: tool, input: input) }
        inst.onSessionEnded = { [weak self] inst, sid, start in self?.summarize(inst, session: sid, start: start) }
        inst.onFailure = { [weak self] inst, kind, text in
            self?.reportFailure(kind: kind, text: text, at: Date(), project: inst.cwd, instance: inst.id)
        }
        inst.onReply = { [weak self] _ in self?.reportReply(at: Date()) }
        instances.append(inst)
        update(window) { $0.selectedInstanceID = inst.id }
        saveInstances()
        return inst
    }

    func close(_ inst: ClaudeInstance) {
        logSpan(inst, status: inst.status, since: inst.statusSince)
        summarize(inst, session: inst.currentSessionID, start: inst.sessionStarts[inst.currentSessionID] ?? inst.startedAt)
        inst.terminate()
        instances.removeAll { $0.id == inst.id }
        saveInstances()
    }

    func move(_ inst: ClaudeInstance, to window: UUID) {
        inst.windowID = window
        update(window) { $0.selectedInstanceID = inst.id }
        saveInstances()
    }

    func restart(_ inst: ClaudeInstance) {
        guard let idx = instances.firstIndex(where: { $0.id == inst.id }) else { return }
        logSpan(inst, status: inst.status, since: inst.statusSince)
        let saved = SavedInstance(id: UUID(), name: inst.name, cwd: inst.cwd, windowID: inst.windowID, sessionID: inst.currentSessionID)
        inst.terminate()
        instances.remove(at: idx)
        guard let w = inst.windowID else { return }
        // A conversation can only be resumed once Claude has saved it (after the first message).
        if UsageStore.transcriptExists(sessionID: saved.sessionID) { newInstance(in: w, resume: saved) }
        else { newInstance(in: w, cwd: saved.cwd, name: saved.name) }
    }

    func focus(_ inst: ClaudeInstance) {
        if let w = inst.windowID, let window = nsWindows[w] {
            update(w) { $0.selectedInstanceID = inst.id }
            window.makeKeyAndOrderFront(nil)
        }
        NSApp.activate()
        DispatchQueue.main.async { inst.terminal.window?.makeFirstResponder(inst.terminal) }
    }

    /// Jump to the next instance that is waiting for you.
    func focusNextWaiting() {
        let waiting = instances.filter { $0.needsAttention || $0.status == .waiting }
        guard !waiting.isEmpty else { NSSound.beep(); return }
        let start = waiting.firstIndex { $0.id == focusedInstanceID }.map { $0 + 1 } ?? 0
        focus(waiting[start % waiting.count])
    }

    func applyFontSize() {
        for i in instances { TerminalTheme.apply(to: i.terminal, fontSize: CGFloat(fontSize)) }
    }

    // MARK: Persistence of running instances

    /// Instances saved by the previous run when this one was launched with `--project`: they aren't resumed
    /// now, so they are written back with the current ones and resumed at the next normal launch.
    @ObservationIgnored private var keptForNextLaunch: [SavedInstance] = []

    func saveInstances() {
        let saved = instances.filter { $0.status != .exited }.map {
            SavedInstance(id: $0.id, name: $0.name, cwd: $0.cwd, windowID: $0.windowID, sessionID: $0.currentSessionID)
        } + keptForNextLaunch
        if let data = try? JSONEncoder().encode(saved) { try? data.write(to: AppPaths.savedInstances, options: .atomic) }
    }

    private func loadSavedInstances() -> [SavedInstance] {
        guard let data = try? Data(contentsOf: AppPaths.savedInstances),
              let saved = try? JSONDecoder().decode([SavedInstance].self, from: data) else { return [] }
        // The session id ends up in a shell command (`claude --resume <id>`): only keep well-formed ones.
        return saved.filter { ClaudeInstance.isValidSessionID($0.sessionID) }
    }

    private func restoreSavedInstances() {
        let saved = loadSavedInstances()
        // Only resume sessions that actually have a transcript (Claude saves one after the first message).
        for s in saved where FileManager.default.fileExists(atPath: s.cwd) {
            let hasTranscript = UsageStore.transcriptExists(sessionID: s.sessionID)
            let window = s.windowID ?? openWindows.first ?? UUID()
            if hasTranscript { newInstance(in: window, resume: s) }
            else { newInstance(in: window, cwd: s.cwd, name: s.name) }
        }
    }

    func shutdown() {
        for i in instances { logSpan(i, status: i.status, since: i.statusSince) }
        activity.save()
        saveInstances()
        for i in instances { i.terminal.terminate() }
    }

    // MARK: Activity

    private func logSpan(_ inst: ClaudeInstance, status: InstanceStatus, since: Date) {
        let state: StatusSpan.State
        switch status {
        case .working: state = .working
        case .waiting, .idle: state = .waiting
        default: return
        }
        activity.addSpan(StatusSpan(instance: inst.id, name: inst.name, project: inst.cwd, state: state, start: since, end: Date()))
    }

    private func logPermission(_ inst: ClaudeInstance, tool: String, input: [String: Any]?) {
        let (detail, rule) = PermissionRules.describe(tool: tool, input: input, project: inst.cwd)
        // The same request reported twice (hook + notification) within a few seconds counts once.
        if let last = activity.permissions.last, last.instanceName == inst.name, last.rule == rule,
           Date().timeIntervalSince(last.time) < 15 { return }
        activity.addPermission(PermissionEvent(time: Date(), instanceName: inst.name, project: inst.cwd,
                                               tool: tool, detail: detail, rule: rule))
    }

    @ObservationIgnored private var summarized: Set<String> = []

    /// Writes what a session did and notifies you.
    private func summarize(_ inst: ClaudeInstance, session sid: String, start: Date) {
        guard !sid.isEmpty, summarized.insert(sid).inserted else { return }
        let end = Date()
        let tokens = usage.totals(sessions: [sid]).tokens
        let files = Array(inst.filesBySession[sid] ?? []).sorted()
        let lines = live.byID[sid]
        guard tokens > 0 || !files.isEmpty || end.timeIntervalSince(start) > 120 else { return }
        let cwd = inst.cwd, name = inst.name, title = usage.title(session: sid)
        Task {
            let since = ISO8601DateFormatter().string(from: start)
            let log = await Git.run(["log", "--since=\(since)", "--format=%h"], in: cwd)
            let commits = log.code == 0 ? log.out.split(separator: "\n").count : 0
            let summary = SessionSummary(id: sid, instanceName: name, title: title, project: cwd, start: start, end: end,
                                         tokens: tokens, files: files, commits: commits,
                                         linesAdded: lines?.linesAdded ?? 0, linesRemoved: lines?.linesRemoved ?? 0)
            self.activity.addSummary(summary)
            self.notify(title: "\(name) — session finished",
                        body: "\(Fmt.duration(summary.duration)) · \(Fmt.tokens(tokens)) tokens · \(files.count) files · \(commits) commits"
                            + (summary.linesAdded + summary.linesRemoved > 0 ? " · +\(summary.linesAdded) −\(summary.linesRemoved)" : ""),
                        instance: nil)
        }
    }

    // MARK: Conflicts

    struct FileConflict: Identifiable {
        var file: String
        var instances: [(name: String, id: UUID, time: Date)]
        var id: String { file }
    }

    /// Files changed by two or more instances in the last 10 minutes.
    var conflicts: [FileConflict] = []
    @ObservationIgnored private var notifiedConflicts: Set<String> = []
    static let conflictWindow: TimeInterval = 600

    private func checkConflicts() {
        let cutoff = Date().addingTimeInterval(-Self.conflictWindow)
        var byFile: [String: [(name: String, id: UUID, time: Date)]] = [:]
        for i in instances {
            for (f, t) in i.recentEdits where t >= cutoff { byFile[f, default: []].append((i.name, i.id, t)) }
        }
        let found = byFile.filter { $0.value.count > 1 }
            .map { FileConflict(file: $0.key, instances: $0.value.sorted { $0.time < $1.time }) }
            .sorted { $0.file < $1.file }
        if found.map(\.id) != conflicts.map(\.id) || found.map({ $0.instances.map(\.id) }) != conflicts.map({ $0.instances.map(\.id) }) {
            conflicts = found
        }
        for c in found {
            let key = c.file + "|" + c.instances.map(\.id.uuidString).sorted().joined()
            guard notifiedConflicts.insert(key).inserted else { continue }
            notify(title: "Same file changed by \(c.instances.count) instances",
                   body: "\((c.file as NSString).lastPathComponent): " + c.instances.map(\.name).joined(separator: " and "),
                   instance: c.instances.last?.id)
        }
    }

    func conflicts(for inst: ClaudeInstance) -> [FileConflict] {
        conflicts.filter { $0.instances.contains { $0.id == inst.id } }
    }

    // MARK: Claude stopped / works again

    /// Claude stopped answering (payment, account, limit, servers), in any session; shown in the usage bar.
    var outage: ServiceOutage?
    /// Claude answered again after an outage: shown in the bar for 2 minutes.
    var outageRecovered: (headline: String, since: Date, at: Date)?
    @ObservationIgnored private var outageCheckedVersion = -1
    @ObservationIgnored private var outageErrorsSeen = Date.distantPast

    /// A turn ended on an API error. Only errors that stop every request count (not a too-long reply).
    func reportFailure(kind: String, text: String, at time: Date, project: String, instance: UUID?) {
        guard ServiceStatus.isBlocking(kind: kind, text: text) else { return }
        if var o = outage {
            guard time > o.lastFailure else { return }
            o.lastFailure = time; o.kind = kind; o.message = text; o.project = project
            outage = o
            return
        }
        let o = ServiceOutage(kind: kind, message: text, since: time, lastFailure: time, project: project)
        outage = o
        outageRecovered = nil
        notify(title: "Claude stopped working: \(o.headline)",
               body: text.isEmpty ? "Your Claude Code sessions get an error instead of an answer." : text,
               instance: instance)
    }

    /// Claude answered after `time`: if that is after the last failure, it works again.
    func reportReply(at time: Date) {
        guard let o = outage, time > o.lastFailure else { return }
        outage = nil
        outageRecovered = (o.headline, o.since, Date())
        notify(title: "Claude works again",
               body: "It stopped \(Fmt.duration(time.timeIntervalSince(o.since))) (\(o.headline.lowercased())), "
                   + "since \(o.since.formatted(date: .omitted, time: .shortened)).",
               instance: nil)
    }

    /// Sessions outside Maestro (and Maestro's own, a few seconds later): API errors and replies in the transcripts.
    private func checkTranscriptsForOutage() {
        outageCheckedVersion = usage.version
        let snap = usage.snapshot
        if let e = ServiceStatus.latestFailure(in: snap.errors, after: outageErrorsSeen, lastReply: snap.lastReply) {
            reportFailure(kind: e.kind, text: e.text, at: e.time, project: e.project, instance: nil)
        }
        if let last = snap.errors.last?.time { outageErrorsSeen = max(outageErrorsSeen, last) }
        if let r = snap.lastReply { reportReply(at: r) }
    }

    // MARK: Notifications

    private func notify(title: String, body: String, instance: UUID?) {
        guard notificationsOn else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        if let instance { content.userInfo = ["instance": instance.uuidString] }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    private func notifyTurnFinished(_ inst: ClaudeInstance, message: String?) {
        guard notificationsOn else { return }
        let isFrontAndFocused = NSApp.isActive && inst.terminal.isFocused
        guard !isFrontAndFocused else { return }
        let content = UNMutableNotificationContent()
        content.title = inst.name
        content.body = message ?? "Finished — waiting for you"
        content.sound = .default
        content.userInfo = ["instance": inst.id.uuidString]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        if !NSApp.isActive { NSApp.requestUserAttention(.informationalRequest) }
    }
}
