import SwiftUI

struct WorkspaceWindow: View {
    let windowID: UUID
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    @AppStorage("usageBarVisible") private var showUsageBar = true
    @State private var windowWidth: CGFloat = 0
    @State private var toolbarLabels = ToolbarLabels()

    private var config: WindowConfig { model.config(windowID) }
    /// Both panels need a project; a dashboard shows them across the window.
    private var panelsProject: String? { config.role == .terminals ? config.projectPath : nil }
    private var activityShown: Bool { panelsProject != nil && config.showActivity ?? false }

    var body: some View {
        VStack(spacing: 0) {
            if showUsageBar { UsageBarStrip() }
            SlidingPanels(showLeading: activityShown, showTrailing: panelsProject != nil && config.showInspector) {
                if let path = panelsProject { WithProject(path: path) { ActivityPanel(project: $0) } }
            } main: {
                detail
            } trailing: {
                if let path = panelsProject { WithProject(path: path) { CodePanel(project: $0) } }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { windowWidth = $0 }
        .navigationTitle(model.windowTitle(windowID))
        .toolbar { toolbar }
        .modifier(NoToolbarTitle())
        .focusedSceneValue(\.maestroWindow, windowID)
        .task {
            if LaunchOptions.takeOpenSettings() {
                try? await Task.sleep(for: .seconds(2))
                openSettings()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .maestroOpenSettings)) { _ in
            // Every window gets it; opening Settings twice just brings it forward.
            openSettings()
        }
        .background(WindowAccessor { window in
            toolbarLabels.watch(window.toolbar)
            guard model.nsWindows[windowID] !== window else { return }
            // SwiftUI can hand the same window a different (restored) id after the first render.
            if let old = model.nsWindows.first(where: { $0.value === window && $0.key != windowID })?.key {
                model.migrateWindow(from: old, to: windowID)
            }
            model.nsWindows[windowID] = window
            window.tabbingMode = .disallowed
            model.windowReady(windowID)
            if let frame = model.layouts.pendingFrames.removeValue(forKey: windowID) {
                window.setFrame(frame, display: true)
            }
        })
        .onAppear { model.windowOpened(windowID) }
        .onDisappear { model.windowClosed(windowID) }
    }

    @ViewBuilder private var detail: some View {
        if let path = config.projectPath {
            switch config.role {
            case .terminals: TerminalArea(windowID: windowID)
            case .dashboard: WithProject(path: path) { DashboardView(project: $0) }
            }
        } else {
            ProjectChooser(recent: Array(model.recentProjects.prefix(5)), running: model.unplacedInstances.count,
                           choose: { model.chooseProject(for: windowID) },
                           open: { model.openProject($0, in: windowID) },
                           bringRunning: { for i in model.unplacedInstances { model.move(i, to: windowID) } })
        }
    }

    private func bring(_ list: [ClaudeInstance]) {
        model.update(windowID) { $0.role = .terminals }     // a dashboard shows no terminals
        for i in list where i.windowID != windowID { model.move(i, to: windowID) }
        if let last = list.last { model.focus(last) }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button { model.update(windowID) { $0.showActivity = !activityShown } } label: { Label("Activity", systemImage: "sidebar.left") }
                .keyboardShortcut("s", modifiers: [.command, .control])
                .disabled(panelsProject == nil)
                .accessibilityLabel(activityShown ? "Hide the Activity panel" : "Show the Activity panel")
                .help("Show or hide the Activity panel: running instances, forecast, timeline, lines changed, token charts, turns, tools, errors, permission prompts, sessions (⌃⌘S)")
        }
        ToolbarItem(placement: .navigation) {
            Menu {
                ForEach(model.recentProjects, id: \.self) { p in
                    Button((p as NSString).abbreviatingWithTildeInPath) { model.openProject(p, in: windowID) }
                }
                Divider()
                Button("Open Project…") { model.chooseProject(for: windowID) }
                if config.projectPath != nil {
                    Button("Close Project") { model.closeProject(in: windowID) }
                }
            } label: {
                Label(config.projectPath.map { ($0 as NSString).lastPathComponent } ?? "Project", systemImage: "folder")
                    .labelStyle(.titleAndIcon)
                    .fontWeight(.semibold)
            }
            .help("Project folder for this window: new instances start there and the panels follow it. Click to switch, open another or close it")
        }
        let hidden = model.unplacedInstances
        let busy = model.system.warning
        let freeWidth = ToolbarFiller.freeWidth(window: windowWidth, title: model.windowTitle(windowID), role: config.role,
                                                       notices: (model.instances.contains(where: \.needsAttention) ? 1 : 0)
                                                           + (hidden.isEmpty ? 0 : 1) + (busy != nil ? 1 : 0),
                                                       labels: toolbarLabels.shown)
        ToolbarFiller(width: freeWidth)
        ToolbarItemGroup(placement: .primaryAction) {
            let waiting = model.instances.filter(\.needsAttention).count
            if waiting > 0 {
                Button { model.focusNextWaiting() } label: {
                    Label("\(waiting) waiting", systemImage: "bell.badge.fill")
                        .labelStyle(.titleAndIcon)
                }
                .tint(.orange)
                .help("Go to the next instance waiting for you (⌘J)")
            }
            if !hidden.isEmpty {
                Menu {
                    ForEach(hidden) { inst in
                        Button("\(inst.name): \(inst.status.label)") { bring([inst]) }
                    }
                    if hidden.count > 1 {
                        Divider()
                        Button("Bring All Here") { bring(hidden) }
                    }
                } label: {
                    Label("\(hidden.count) hidden", systemImage: "eye.slash").labelStyle(.titleAndIcon)
                }
                .help("Terminals still running that no window shows (their window is closed, or shows the dashboard). Choose one to bring it to this window")
            }
            if let busy {
                Button { if panelsProject != nil { model.update(windowID) { $0.showActivity = true } } } label: {
                    Label("Mac busy", systemImage: "exclamationmark.triangle.fill").labelStyle(.titleAndIcon)
                }
                .tint(.orange)
                .help(busy + ": think twice before adding terminals. Click for each one's CPU and RAM in the Activity panel")
            }
            Picker("Window", selection: Binding(get: { config.role }, set: { r in model.update(windowID) { $0.role = r } })) {
                Label("Terminals", systemImage: "terminal").tag(WindowRole.terminals)
                Label("Dashboard", systemImage: "rectangle.3.group").tag(WindowRole.dashboard)
            }
            .pickerStyle(.segmented)
            .help("Terminals: Claude instances side by side. Dashboard: the Code and Activity panels across the whole window (good for a side screen)")

            if config.role == .terminals {
                Picker("Layout", selection: Binding(get: { config.layout }, set: { l in model.update(windowID) { $0.layout = l } })) {
                    Label("Grid", systemImage: "square.grid.2x2").tag(PaneLayout.grid)
                    Label("Tabs", systemImage: "rectangle.stack").tag(PaneLayout.tabs)
                }
                .pickerStyle(.segmented)
                .help("Grid: every instance visible at once. Tabs: one instance at a time, ⌘1…⌘9 to switch")
                Menu {
                    Picker("Columns", selection: Binding(get: { config.columns }, set: { c in model.update(windowID) { $0.columns = c } })) {
                        Text("Automatic").tag(0)
                        ForEach(1..<7) { Text("\($0) column\($0 == 1 ? "" : "s")").tag($0) }
                    }
                    .pickerStyle(.inline)
                } label: { Label("Columns", systemImage: "rectangle.split.3x1") }
                    .disabled(config.layout != .grid)
                    .help("Number of columns in the grid (Automatic fits the window)")
                Button { model.newInstance(in: windowID) } label: {
                    Label("New Terminal", systemImage: "plus")
                }
                .help("New Terminal: start another Claude terminal in this project, beside the others (⌘T)")
                Button { model.closeAllInstances(in: windowID) } label: {
                    Label("Close All", systemImage: "xmark.rectangle")
                }
                .disabled(model.shownInstances(in: windowID).isEmpty)
                .help("Close All Instances: stop every terminal in this window, after asking. The project stays open")
            }
        }
        if config.role == .terminals {
            ToolbarItem(placement: .primaryAction) {
                // The group gives it a capsule of its own; ToolbarSpacer didn't separate it from New Terminal.
                ControlGroup {
                    Button { model.update(windowID) { $0.showInspector.toggle() } } label: {
                        Label("Code", systemImage: "sidebar.right")
                    }
                    .disabled(config.projectPath == nil)
                    .accessibilityLabel(config.showInspector ? "Hide the Code panel" : "Show the Code panel")
                    .help("Show or hide the Code panel: branch, changes with diffs, commit, files changing now, commits, all files")
                }
            }
        }
    }
}

/// Gives access to the hosting NSWindow.
struct WindowAccessor: NSViewRepresentable {
    let onWindow: (NSWindow) -> Void
    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        DispatchQueue.main.async { if let w = v.window { onWindow(w) } }
        return v
    }
    func updateNSView(_ v: NSView, context: Context) {
        DispatchQueue.main.async { if let w = v.window { onWindow(w) } }
    }
}

/// Both panels side by side across the whole window, for a side screen.
struct DashboardView: View {
    let project: ProjectContext
    var body: some View {
        HSplitView {
            CodePanel(project: project).frame(minWidth: 360)
            ActivityPanel(project: project).frame(minWidth: 420)
        }
    }
}

/// Hands its content the project's shared context (git and files). It is fetched outside `body`: the first call
/// for a folder creates it, which starts a git poll and a file watcher.
struct WithProject<Content: View>: View {
    let path: String
    @ViewBuilder let content: (ProjectContext) -> Content
    @Environment(AppModel.self) private var model
    @State private var project: ProjectContext?

    var body: some View {
        Group {
            if let project, project.root == path { content(project) } else { Color.clear }
        }
        .task(id: path) { project = model.project(path) }
    }
}

/// What a window without a project shows: Open Project… and the recent ones, in one centred column.
struct ProjectChooser: View {
    let recent: [String]
    /// Running instances no window shows.
    let running: Int
    let choose: () -> Void
    let open: (String) -> Void
    let bringRunning: () -> Void

    var body: some View {
        VStack(spacing: 20) {
            VStack(spacing: 6) {
                Image(systemName: "folder.badge.plus").font(.system(size: 40)).foregroundStyle(.secondary)
                    .padding(.bottom, 6)
                Text("Choose a project folder").font(.title2.bold())
                Text("Claude terminals start in this folder, and the Code and Activity panels follow it.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            Button("Open Project…", action: choose)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .help("Choose the folder Claude works in (⌘O)")
            if running > 0 {
                Button("Bring \(running) running terminal\(running == 1 ? "" : "s") here", action: bringRunning)
                    .help("Terminals still running whose window is closed: show them in this window")
            }
            if !recent.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Recent").font(.caption.bold()).foregroundStyle(.secondary).padding(.leading, 8)
                    ForEach(recent, id: \.self) { RecentProjectRow(path: $0, open: open) }
                }
                .frame(maxWidth: 420)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct RecentProjectRow: View {
    let path: String
    let open: (String) -> Void
    @State private var hovering = false

    var body: some View {
        Button { open(path) } label: {
            HStack(spacing: 10) {
                Image(systemName: "folder").foregroundStyle(.tint).frame(width: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text((path as NSString).lastPathComponent)
                    Text((path as NSString).abbreviatingWithTildeInPath)
                        .font(.caption).foregroundStyle(.secondary).truncationMode(.middle)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(hovering ? Color.primary.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Open this recent project")
    }
}
