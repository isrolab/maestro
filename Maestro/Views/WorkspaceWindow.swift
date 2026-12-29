import SwiftUI

struct WorkspaceWindow: View {
    let windowID: UUID
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    private var config: WindowConfig { model.config(windowID) }

    var body: some View {
        NavigationSplitView {
            SidebarView(windowID: windowID)
                .navigationSplitViewColumnWidth(min: 210, ideal: 250, max: 360)
        } detail: {
            detail
                .inspector(isPresented: Binding(
                    get: { config.role == .terminals && config.showInspector },
                    set: { v in model.update(windowID) { $0.showInspector = v } })) {
                    InspectorView(windowID: windowID)
                        .inspectorColumnWidth(min: 300, ideal: 440, max: 900)
                }
        }
        .navigationTitle(model.windowTitle(windowID))
        .toolbar { toolbar }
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
            ContentUnavailableView {
                Label("Choose a project folder", systemImage: "folder.badge.plus")
            } description: {
                Text("Claude instances start in this folder, and the Code and Activity panels follow it.")
            } actions: {
                Button("Open Project…") { model.chooseProject(for: windowID) }
                    .buttonStyle(.borderedProminent)
                    .help("Choose the folder Claude works in (⌘O)")
                ForEach(model.recentProjects.prefix(5), id: \.self) { p in
                    Button((p as NSString).abbreviatingWithTildeInPath) { model.setProject(p, for: windowID) }
                        .buttonStyle(.link)
                        .help("Open this recent project")
                }
            }
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Menu {
                ForEach(model.recentProjects, id: \.self) { p in
                    Button((p as NSString).abbreviatingWithTildeInPath) { model.setProject(p, for: windowID) }
                }
                Divider()
                Button("Open Project…") { model.chooseProject(for: windowID) }
                if config.projectPath != nil {
                    Button("Close Project") { model.closeProject(in: windowID) }
                }
            } label: {
                Label(config.projectPath.map { ($0 as NSString).lastPathComponent } ?? "Project", systemImage: "folder")
            }
            .help("Project folder for this window: new instances start there and the panels follow it. Click to switch, open another or close it")
        }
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
                        .labelStyle(.titleAndIcon)   // a bare + didn't say how to get a second terminal
                }
                .help("Start another Claude terminal in this project, beside the others (⌘T)")
                Button { model.update(windowID) { $0.showInspector.toggle() } } label: {
                    Label("Panels", systemImage: "sidebar.right")
                }
                .accessibilityLabel(config.showInspector ? "Hide the side panel" : "Show the side panel")
                .help("Show or hide the side panel: Code (git and files) and Activity (instances, timeline, charts, sessions)")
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

struct InspectorView: View {
    let windowID: UUID
    @Environment(AppModel.self) private var model

    var body: some View {
        let config = model.config(windowID)
        VStack(spacing: 0) {
            Picker("", selection: Binding(get: { config.inspectorTab }, set: { t in model.update(windowID) { $0.inspectorTab = t } })) {
                ForEach(InspectorTab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .help("Code: branch, changes with diffs, commit, files changing now, commits, all files. Activity: running instances, forecast, timeline, lines changed, token charts, turns, tools, errors, permission prompts, sessions")
            .padding(8)
            Divider()
            if let path = config.projectPath {
                WithProject(path: path) { project in
                    switch config.inspectorTab {
                    case .code: CodePanel(project: project)
                    case .activity: ActivityPanel(project: project)
                    }
                }
            }
        }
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
