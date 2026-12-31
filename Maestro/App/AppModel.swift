import AppKit
import SwiftUI

enum WindowRole: String, Codable, CaseIterable, Identifiable {
    case terminals, dashboard
    var id: String { rawValue }
    var label: String { self == .terminals ? "Terminals" : "Dashboard" }
}

enum PaneLayout: String, Codable, CaseIterable, Identifiable {
    case grid, tabs
    var id: String { rawValue }
}

/// A terminals window's two panels. Activity, on the left: instances, timeline, charts, sessions. Code, on the right:
/// git and the project's files.
enum SidePanel {
    case activity, code

    /// For `--panel`; also accepts the names of the four panels there were before 2026-12-25.
    init?(name: String) {
        switch name.lowercased() {
        case "code", "git", "files": self = .code
        case "activity", "usage": self = .activity
        default: return nil
        }
    }
}

/// Per-window settings, kept across launches (macOS restores the windows).
struct WindowConfig: Codable, Hashable {
    var role: WindowRole = .terminals
    var layout: PaneLayout = .grid
    var columns: Int = 0            // 0 = automatic
    var projectPath: String?
    var showInspector = true        // Code, on the right
    var showActivity: Bool?         // Activity, on the left; optional: settings saved before 2026-12-29 don't have it
    var selectedInstanceID: UUID?  // tab shown in tabs layout / zoomed pane
    var zoomed = false
    var gridSizes: GridSizes?       // panes resized by hand; optional: settings saved before 2026-12-30 don't have it

    /// What the toolbar's folder button says, the same in both views (the window's title isn't). `ToolbarSpace` counts on it.
    var folderName: String { projectPath.map { ($0 as NSString).lastPathComponent } ?? "Project" }

    /// The grid with this many columns, every pane the same size.
    mutating func arrange(columns: Int) {
        layout = .grid
        self.columns = columns
        gridSizes = nil
        zoomed = false
    }

    /// The window shows this terminal: the Dashboard shows none, and tabs or a zoomed pane only the selected one.
    mutating func show(_ id: UUID) {
        role = .terminals
        selectedInstanceID = id
    }

    /// Without this, a zoomed pane that closes would leave the window zooming into the next pane clicked.
    /// The terminals left share the room equally.
    mutating func instanceClosed(_ id: UUID) {
        gridSizes = nil
        guard selectedInstanceID == id else { return }
        selectedInstanceID = nil
        zoomed = false
    }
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

    @ObservationIgnored private let world: AppWorld
    let usage = UsageStore()
    let plan: PlanUsage
    let activity: ActivityLog
    let live: LiveSessions
    let system = SystemMonitor()
    let layouts: LayoutStore
    let account = ClaudeAccount()
    let notifier: Notifier
    /// Claude stopped / works again (`outage`, `outageRecovered` forward to it).
    let outageMonitor: OutageMonitor
    /// Files changed by several instances (`conflicts` forwards to it).
    let conflictDetector: ConflictDetector
    @ObservationIgnored var nsWindows: [UUID: NSWindow] = [:]
    /// SwiftUI's own way to open a workspace window, handed over by the first one; it works with no window left too.
    @ObservationIgnored var openWindow: ((UUID) -> Void)?
    @ObservationIgnored var openSettings: (() -> Void)?
    @ObservationIgnored private var projects: [String: ProjectContext] = [:]
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private let closedProjects: ClosedProjects

    // Settings (also editable in Settings…)
    /// The terminals' text size until the user picks one: the panels' (`Font.panelText`).
    nonisolated static let defaultFontSize = 10.0
    var fontSize: Double {
        get { world.defaults.object(forKey: "fontSize") as? Double ?? Self.defaultFontSize }
        set { world.defaults.set(newValue, forKey: "fontSize") }
    }
    var restoreInstances: Bool { world.defaults.object(forKey: "restoreInstances") as? Bool ?? true }
    var claudeExtraArgs: String { world.defaults.string(forKey: "claudeExtraArgs") ?? "" }

    /// `AppModel.shared` in the app; tests make their own, with another `world`.
    init(world: AppWorld = AppWorld()) {
        self.world = world
        plan = PlanUsage(defaults: world.defaults, history: PlanHistory(url: world.paths.planHistory))
        activity = ActivityLog(url: world.paths.activity)
        live = LiveSessions(folder: world.paths.sessionStatus)
        layouts = LayoutStore(url: world.paths.layouts)
        closedProjects = ClosedProjects(url: world.paths.closedProjects)
        let notifier = world.notifier
        self.notifier = notifier
        outageMonitor = OutageMonitor(notify: { notifier.notify(title: $0, body: $1, instance: $2) })
        conflictDetector = ConflictDetector(notify: { notifier.notify(title: $0, body: $1, instance: $2) })
        recentProjects = world.defaults.stringArray(forKey: "recentProjects") ?? []
        if let data = world.defaults.data(forKey: "windowConfigs"),
           let configs = try? JSONDecoder().decode([UUID: WindowConfig].self, from: data) {
            // Maestro opens on the project list; only windows whose terminals are about to resume keep their project.
            let resuming = restoreInstances
                ? Set(loadSavedInstances().filter { ProjectPath.isFolder($0.cwd) }.compactMap(\.windowID)) : []
            windowConfigs = Self.configsAtLaunch(configs, resuming: resuming)
        }
    }

    /// The settings of closed windows aren't needed any more, unless a terminal waits to come back to one (each window has a
    /// new id, so they piled up).
    nonisolated static func configsToKeep(_ all: [UUID: WindowConfig], open: Set<UUID>, saved: [SavedInstance]) -> [UUID: WindowConfig] {
        let used = open.union(saved.compactMap(\.windowID))
        return all.filter { used.contains($0.key) }
    }

    nonisolated static func configsAtLaunch(_ saved: [UUID: WindowConfig], resuming: Set<UUID>) -> [UUID: WindowConfig] {
        var configs = saved
        for (id, c) in saved {
            configs[id]?.showActivity = nil      // the left panel is closed at every launch
            if c.role == .terminals && !resuming.contains(id) { configs[id]?.projectPath = nil }
        }
        return configs
    }

    func start() {
        // Hooks first: an instance may start before the login shell has answered (they don't depend on it).
        HookSetup.install(clearEvents: true)
        notifier.requestAuthorization()
        system.start()
        DashboardExport.shared.start(model: self)
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        readSavedInstances(resuming: LaunchOptions.value("--project") == nil)
        LaunchOptions.startSnapshots(model: self)
        UsageBarController.shared.restore()
        account.onInfo = { [weak self] in self?.plan.signedIn(as: $0.identity) }
        // Where Claude Code's folder is (CLAUDE_CONFIG_DIR may be set in .zshrc only) and where `claude` is.
        let before = AppPaths.claudeHome
        Task {
            await LoginEnvironment.shared.load()
            if AppPaths.claudeHome != before { HookSetup.install() }   // your own status line, from the right folder
            GlobalTracking.repointIfChanged()
            trackingAllSessions = GlobalTracking.isEnabled
            usage.start()
            account.start()
            bringTerminalsBack()
        }
    }

    /// At launch: read now, resumed once the Claude folder is known (`bringTerminalsBack`); saved with the others meanwhile.
    func readSavedInstances(resuming: Bool) {
        guard restoreInstances else { return }
        if resuming { toRestore = loadSavedInstances() } else { keptForNextLaunch = loadSavedInstances() }   // not lost either
    }

    func bringTerminalsBack() {
        restoreSavedInstances()
        canResume = true
        for w in reopenWhenReady { reopenTerminals(in: w) }
        reopenWhenReady = []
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
        if tickCount % 10 == 0 {
            conflictDetector.check(instances.map { .init(name: $0.name, id: $0.id, files: $0.recentEdits) })
        }
        if tickCount % 4 == 0 {
            let snap = usage.snapshot
            outageMonitor.checkTranscripts(version: usage.version, errors: snap.errors, lastReply: snap.lastReply)
        }
        outageMonitor.expireRecovered()
        if tickCount % 60 == 0 { activity.save() }
        UsageBarController.shared.update()
        let waiting = instances.filter(\.needsAttention).count
        let badge = waiting > 0 ? "\(waiting)" : nil
        if NSApp.dockTile.badgeLabel != badge { NSApp.dockTile.badgeLabel = badge }
    }

    @ObservationIgnored private var globalStatusDate: Date?
    var trackingAllSessions = GlobalTracking.isEnabled

    /// Status line input from Claude Code sessions outside Maestro (when tracking all sessions).
    private func pollGlobalStatus() {
        let path = world.paths.globalStatus.path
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

    func config(_ id: UUID) -> WindowConfig { windowConfigs[id] ?? WindowConfig() }

    func update(_ id: UUID, _ change: (inout WindowConfig) -> Void) {
        var c = config(id)
        change(&c)
        windowConfigs[id] = c
        persistWindowConfigs()
    }

    private func persistWindowConfigs() {
        if let data = try? JSONEncoder().encode(windowConfigs) {
            world.defaults.set(data, forKey: "windowConfigs")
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
            // The first render's config wins only if something was opened in it (`--project`, a quick click).
            let saved = windowConfigs[new]
            if saved == nil || (saved?.projectPath == nil && oldConfig.projectPath != nil) || !instances(in: new).isEmpty {
                windowConfigs[new] = oldConfig
            }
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

    /// Instances you can't see: their window is closed or shows the dashboard (no terminals). The toolbar's
    /// "2 hidden" menu brings them back.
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
        world.defaults.set(recentProjects, forKey: "recentProjects")
    }

    func chooseProject(for window: UUID) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Open Project"
        if panel.runModal() == .OK, let url = panel.url { openProject(url.path, in: window) }
    }

    /// The user opens a project: its terminals come back as they were when it was closed.
    /// (`setProject` alone only changes the window's folder: `--project`, an instance moved to an empty window.)
    func openProject(_ path: String, in window: UUID) {
        guard folderIsThere(path) else { return }
        setProject(path, for: window)
        if canResume { reopenTerminals(in: window) } else { reopenWhenReady.append(window) }
    }

    /// Says so when the folder is missing. A terminal started there would silently open in another folder, and the
    /// project's terminals couldn't come back.
    func folderIsThere(_ path: String) -> Bool {
        if ProjectPath.isFolder(path) { return true }
        let alert = NSAlert()
        alert.messageText = "The folder \((path as NSString).lastPathComponent) isn't there"
        alert.informativeText = "\((path as NSString).abbreviatingWithTildeInPath)\n\nIt was moved or deleted, or its disk isn't connected. "
            + "Terminals saved for it are kept until it is back."
        _ = world.confirm(alert)
        return false
    }

    /// False until Claude Code's folder is known (a moment after launch): conversations are looked up there.
    @ObservationIgnored private var canResume = false
    @ObservationIgnored private var reopenWhenReady: [UUID] = []

    private func reopenTerminals(in window: UUID) {
        guard restoreInstances, config(window).role == .terminals, instances(in: window).isEmpty,
              let path = config(window).projectPath,
              let closed = closedProjects.take(path, running: Set(instances.map(\.currentSessionID))) else { return }
        update(window) {
            $0.layout = closed.layout
            $0.columns = closed.columns
            $0.gridSizes = nil
        }
        let opened = closed.instances.map { old in
            // A new id: the closed process may still be writing its last events under the old one.
            var s = old
            s.id = UUID()
            if instances.contains(where: { $0.name == s.name }) {
                s.name = Self.freeName(base: (s.cwd as NSString).lastPathComponent, taken: instances.map(\.name))
            }
            return resume(s, in: window)
        }
        if let i = closed.selected, let inst = opened[i] { update(window) { $0.selectedInstanceID = inst.id } }
    }

    /// Continues the saved conversation, or starts a new one when nothing was said in it (Claude saves a
    /// conversation after the first message).
    @discardableResult
    private func resume(_ s: SavedInstance, in window: UUID) -> ClaudeInstance? {
        world.conversationExists(s.sessionID)
            ? newInstance(in: window, resume: s, keepingSizes: true)
            : newInstance(in: window, cwd: s.cwd, name: s.name, keepingSizes: true)
    }

    /// Back to "Choose a project folder" in this window, after closing the terminals it shows (asks first when some
    /// still run). Other windows on the same project keep theirs; a dashboard shows no terminals, so it closes none.
    func closeProject(in window: UUID) {
        guard let path = config(window).projectPath else { return }
        let shown = shownInstances(in: window)
        let running = shown.filter { $0.status != .exited }
        if !running.isEmpty {
            let alert = NSAlert()
            alert.messageText = "Close \((path as NSString).lastPathComponent)?"
            alert.informativeText = Self.closeProjectMessage(running: running.count,
                                                             working: running.filter { $0.status == .working }.count,
                                                             reopens: restoreInstances)
            alert.addButton(withTitle: "Close Project")
            alert.addButton(withTitle: "Cancel")
            guard world.confirm(alert) else { return }
        }
        if restoreInstances {
            let c = config(window)
            closedProjects.remember(ClosedProject(instances: running.map(saved), layout: c.layout, columns: c.columns,
                                                  selected: running.firstIndex { $0.id == c.selectedInstanceID }), for: path)
        } else { closedProjects.forget(path) }
        for inst in shown { close(inst) }
        update(window) {
            $0.projectPath = nil
            $0.selectedInstanceID = nil
            $0.zoomed = false
        }
        releaseUnusedProjects()
    }

    nonisolated static func closeProjectMessage(running: Int, working: Int, reopens: Bool) -> String {
        "This stops the \(running == 1 ? "terminal" : "\(running) terminals") in this window. "
            + (working > 0 ? "\(working) \(working == 1 ? "is" : "are") still working. " : "")
            + (reopens ? "Opening the project again brings \(running == 1 ? "it" : "them") back, with the same conversations. "
                : "Conversations stay saved: resume them from Activity › Sessions. ")
            + "No files are changed."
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
    /// `place`: its place among the instances (restart); last by default.
    /// `keepingSizes`: for terminals coming back (relaunch, restart, saved layout); a new one evens out the sizes.
    func newInstance(in window: UUID, cwd: String? = nil, name: String? = nil, resume: SavedInstance? = nil,
                     launchArgs: String = "", keepingSizes: Bool = false, at place: Int? = nil) -> ClaudeInstance? {
        guard let dir = cwd ?? resume?.cwd ?? config(window).projectPath else {
            chooseProject(for: window)
            guard config(window).projectPath != nil else { return nil }
            if let reopened = instances(in: window).last { return reopened }   // the project came back with its terminals
            return newInstance(in: window, launchArgs: launchArgs)
        }
        guard folderIsThere(dir) else { return nil }
        let name = name ?? resume?.name ?? Self.freeName(base: (dir as NSString).lastPathComponent, taken: instances.map(\.name))
        let inst = ClaudeInstance(id: resume?.id ?? UUID(), name: name, cwd: dir, windowID: window,
                                  resumeSessionID: resume?.sessionID,
                                  fontSize: CGFloat(fontSize),
                                  extraArgs: [claudeExtraArgs, launchArgs].filter { !$0.isEmpty }.joined(separator: " "),
                                  paths: world.paths, starts: world.startsClaude)
        inst.onTurnFinished = { [weak self] inst, message in self?.notifier.notifyTurnFinished(inst, message: message) }
        inst.onStatusChange = { [weak self] inst, old, since in self?.logSpan(inst, status: old, since: since) }
        inst.onPermission = { [weak self] inst, tool, input in self?.logPermission(inst, tool: tool, input: input) }
        inst.onSessionEnded = { [weak self] inst, sid, start in
            self?.summarize(inst, session: sid, start: start)
            self?.saveInstances()       // after /clear or /resume, the terminal has another conversation to come back to
        }
        inst.onFailure = { [weak self] inst, kind, text in
            self?.outageMonitor.reportFailure(kind: kind, text: text, at: Date(), project: inst.cwd, instance: inst.id)
        }
        inst.onReply = { [weak self] _ in self?.outageMonitor.reportReply(at: Date()) }
        inst.onShellExited = { [weak self] inst in
            guard let self, !self.isShuttingDown else { return }
            self.close(inst)
        }
        instances.insert(inst, at: min(place ?? instances.count, instances.count))
        update(window) {
            $0.selectedInstanceID = inst.id
            if !keepingSizes { $0.gridSizes = nil }
        }
        saveInstances()
        return inst
    }

    func close(_ inst: ClaudeInstance) {
        logSpan(inst, status: inst.status, since: inst.statusSince)
        summarize(inst, session: inst.currentSessionID, start: inst.sessionStarts[inst.currentSessionID] ?? inst.startedAt)
        inst.terminate()
        instances.removeAll { $0.id == inst.id }
        if let w = inst.windowID { update(w) { $0.instanceClosed(inst.id) } }
        saveInstances()
    }

    /// Whether closing an instance would lose something: work under way, a conversation, or a shell in use. One where
    /// nothing was said yet closes at once.
    func asksBeforeClosing(_ inst: ClaudeInstance) -> Bool {
        Self.asksBeforeClosing(status: inst.status, hasConversation: world.conversationExists(inst.currentSessionID))
    }

    nonisolated static func asksBeforeClosing(status: InstanceStatus, hasConversation: Bool) -> Bool {
        switch status {
        case .exited: false
        case .working, .shell: true
        case .starting, .waiting, .idle: hasConversation
        }
    }

    /// The terminals a window shows; a dashboard shows none.
    func shownInstances(in window: UUID) -> [ClaudeInstance] {
        config(window).role == .terminals ? instances(in: window) : []
    }

    /// Closes every terminal the window shows, after asking; the project stays open.
    func closeAllInstances(in window: UUID) {
        let shown = shownInstances(in: window)
        let running = shown.filter { $0.status != .exited }
        if !running.isEmpty {
            let alert = NSAlert()
            alert.messageText = running.count == 1 ? "Close \(running[0].name)?" : "Close all \(running.count) instances?"
            alert.informativeText = Self.closeAllMessage(running: running.count, working: running.filter { $0.status == .working }.count)
            alert.addButton(withTitle: running.count == 1 ? "Close Instance" : "Close All")
            alert.addButton(withTitle: "Cancel")
            guard world.confirm(alert) else { return }
        }
        for inst in shown { close(inst) }
    }

    nonisolated static func closeAllMessage(running: Int, working: Int) -> String {
        "This stops the \(running == 1 ? "terminal" : "\(running) terminals") in this window; the project stays open. "
            + (working > 0 ? "\(working) \(working == 1 ? "is" : "are") still working. " : "")
            + "Conversations stay saved: resume them from Activity › Sessions."
    }

    func move(_ inst: ClaudeInstance, to window: UUID) {
        if let old = inst.windowID, old != window { update(old) { $0.gridSizes = nil } }
        inst.windowID = window
        // A window without a project shows no terminals: take the instance's folder.
        if config(window).projectPath == nil { setProject(inst.cwd, for: window) }
        update(window) {
            $0.show(inst.id)
            $0.gridSizes = nil
        }
        saveInstances()
    }

    @discardableResult
    func restart(_ inst: ClaudeInstance) -> ClaudeInstance? {
        guard folderIsThere(inst.cwd) else { return nil }
        if asksBeforeClosing(inst) {
            let alert = NSAlert()
            alert.messageText = "Restart \(inst.name)?"
            alert.informativeText = Self.restartMessage(status: inst.status, resumes: world.conversationExists(inst.currentSessionID))
            alert.addButton(withTitle: "Restart")
            alert.addButton(withTitle: "Cancel")
            guard world.confirm(alert) else { return nil }
        }
        // The dialog lets the app run: the list may have changed meanwhile.
        guard let idx = instances.firstIndex(where: { $0.id == inst.id }) else { return nil }
        logSpan(inst, status: inst.status, since: inst.statusSince)
        let saved = SavedInstance(id: UUID(), name: inst.name, cwd: inst.cwd, windowID: inst.windowID, sessionID: inst.currentSessionID)
        inst.terminate()
        instances.remove(at: idx)
        guard let w = inst.windowID else { saveInstances(); return nil }
        // A conversation can only be resumed once Claude has saved it (after the first message).
        return world.conversationExists(saved.sessionID)
            ? newInstance(in: w, resume: saved, keepingSizes: true, at: idx)
            : newInstance(in: w, cwd: saved.cwd, name: saved.name, keepingSizes: true, at: idx)
    }

    nonisolated static func restartMessage(status: InstanceStatus, resumes: Bool) -> String {
        (status == .working ? "Claude is still working: this stops it. "
            : status == .shell ? "This stops the shell and anything running in it. " : "")
            + (resumes ? "The conversation continues in a new terminal, in the same place." : "A new conversation starts, in the same place.")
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

    /// Instances saved by the previous run that aren't resumed now, because this one was launched with `--project` or their
    /// folder is missing (a disk not connected): written back with the current ones, for the next launch.
    @ObservationIgnored private var keptForNextLaunch: [SavedInstance] = []
    /// Instances of the previous run, until they are resumed (a moment after launch).
    @ObservationIgnored private var toRestore: [SavedInstance] = []

    private var toSave: [SavedInstance] {
        Self.instancesToSave(running: instances.filter { $0.status != .exited }.map(saved), waiting: toRestore + keptForNextLaunch)
    }

    func saveInstances() { StoredFile.save(toSave, to: world.paths.savedInstances) }

    /// The running ones, and those still waiting to come back unless you resumed their conversation yourself meanwhile.
    nonisolated static func instancesToSave(running: [SavedInstance], waiting: [SavedInstance]) -> [SavedInstance] {
        let open = Set(running.map(\.sessionID))
        return running + waiting.filter { !open.contains($0.sessionID) }
    }

    private func saved(_ i: ClaudeInstance) -> SavedInstance {
        SavedInstance(id: i.id, name: i.name, cwd: i.cwd, windowID: i.windowID, sessionID: i.currentSessionID)
    }

    private func loadSavedInstances() -> [SavedInstance] {
        guard let saved = StoredFile.load([SavedInstance].self, from: world.paths.savedInstances) else { return [] }
        // The session id ends up in a shell command (`claude --resume <id>`): only keep well-formed ones.
        return saved.filter { ClaudeInstance.isValidSessionID($0.sessionID) }
    }

    /// macOS usually doesn't reopen windows after a quit, so the saved window is gone: use an open one still on the
    /// project list, with the old window's settings. None free: the instance is listed under "Not in a window".
    private func windowForResuming(_ s: SavedInstance) -> UUID? {
        if let old = s.windowID, openWindows.contains(old) { return old }
        if let old = s.windowID, let new = resumedWindows[old] { return new }
        guard let free = openWindows.first(where: { config($0).projectPath == nil && instances(in: $0).isEmpty })
        else { return s.windowID }
        var c = s.windowID.flatMap { windowConfigs[$0] } ?? WindowConfig()
        c.role = .terminals
        c.projectPath = c.projectPath ?? s.cwd
        update(free) { $0 = c }
        if let old = s.windowID { resumedWindows[old] = free }
        return free
    }
    /// Saved window → the open window that took its instances at launch.
    @ObservationIgnored private var resumedWindows: [UUID: UUID] = [:]

    private func restoreSavedInstances() {
        let saved = toRestore
        toRestore = []
        keptForNextLaunch += saved.filter { !ProjectPath.isFolder($0.cwd) }
        // Each new terminal selects itself: the one that was selected (your tab, the zoomed one) is again at the end.
        let wereSelected = Set(windowConfigs.values.compactMap(\.selectedInstanceID))
        var selected: [UUID: UUID] = [:]
        for var s in saved where ProjectPath.isFolder(s.cwd) {
            s.windowID = windowForResuming(s)
            let window = s.windowID ?? openWindows.first ?? UUID()
            let inst = resume(s, in: window)
            if wereSelected.contains(s.id) { selected[window] = inst?.id }
        }
        for (window, id) in selected { update(window) { $0.selectedInstanceID = id } }
    }

    /// Quitting ends every shell too: those panes must stay in the saved list.
    @ObservationIgnored private var isShuttingDown = false

    func shutdown() {
        isShuttingDown = true
        for i in instances { logSpan(i, status: i.status, since: i.statusSince) }
        activity.save()
        saveInstances()
        // Only when quitting: macOS brings back the windows open now, with the same ids.
        windowConfigs = Self.configsToKeep(windowConfigs, open: openWindows, saved: toSave)
        persistWindowConfigs()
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
            self.notifier.notify(title: "\(name) — session finished",
                        body: "\(Fmt.duration(summary.duration)) · \(Fmt.tokens(tokens)) tokens · \(files.count) files · \(commits) commits"
                            + (summary.linesAdded + summary.linesRemoved > 0 ? " · +\(summary.linesAdded) −\(summary.linesRemoved)" : ""),
                        instance: nil)
        }
    }

    // MARK: Conflicts, outages (forwarded for the views)

    typealias FileConflict = Maestro.FileConflict

    /// Files changed by two or more instances in the last 10 minutes.
    var conflicts: [FileConflict] { conflictDetector.conflicts }

    func conflicts(for inst: ClaudeInstance) -> [FileConflict] { conflictDetector.conflicts(for: inst.id) }

    /// Claude stopped answering (payment, account, limit, servers), in any session; shown in the usage bar.
    var outage: ServiceOutage? { outageMonitor.outage }
    /// Claude answered again after an outage: shown in the bar for 2 minutes.
    var outageRecovered: OutageMonitor.Recovered? { outageMonitor.recovered }
}
