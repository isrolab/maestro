import AppKit

/// Where a terminal shows. One rule for everything that takes you to one: a notification, ⌘J, "waiting", a row of the
/// Activity panel, Resume.
enum InstancePlace: Equatable {
    /// In this open window; the instance moves there when it isn't its own.
    case window(UUID)
    /// No open window suits: open the one with this id.
    case newWindow(UUID)

    /// Its own window while it is open; else one that shows the same project's terminals; else one with no project yet;
    /// else one on the project's Dashboard, which goes back to its terminals; else its own window again, or a new one. Never in another project's window, where nobody would look for it.
    /// `open`: the windows on screen, the one in use first.
    static func find(project: String, own: UUID?, open: [(id: UUID, config: WindowConfig)]) -> InstancePlace {
        if let own, open.contains(where: { $0.id == own }) { return .window(own) }
        if let same = open.first(where: { $0.config.role == .terminals && $0.config.projectPath == project }) { return .window(same.id) }
        if let free = open.first(where: { $0.config.projectPath == nil }) { return .window(free.id) }
        if let dashboard = open.first(where: { $0.config.projectPath == project }) { return .window(dashboard.id) }
        return .newWindow(own ?? UUID())
    }
}

extension AppModel {
    /// The open windows, the one in use first.
    private var openConfigs: [(id: UUID, config: WindowConfig)] {
        let order = NSApp.orderedWindows
        func rank(_ id: UUID) -> Int { nsWindows[id].flatMap { order.firstIndex(of: $0) } ?? .max }
        return openWindows.sorted { (rank($0), $0.uuidString) < (rank($1), $1.uuidString) }.map { ($0, config($0)) }
    }

    /// The window where this project's terminal can be seen, opened if needed.
    private func windowToShow(project: String, own: UUID?) -> UUID {
        switch InstancePlace.find(project: project, own: own, open: openConfigs) {
        case .window(let id): return id
        case .newWindow(let id):
            update(id) {
                $0.role = .terminals
                if $0.projectPath == nil { $0.projectPath = project }
            }
            openWindow?(id)
            return id
        }
    }

    /// Maestro's front window, brought back from the Dock if needed; with none left, the closed window of a terminal still
    /// running, or a new one.
    func showMaestro() {
        NSApp.activate()
        let windows = openConfigs.compactMap { nsWindows[$0.id] }
        if let window = windows.first(where: { !$0.isMiniaturized }) ?? windows.first {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        } else if let inst = instances.first { focus(inst) }
        else { openWindow?(UUID()) }
    }

    /// Shows the instance and gives it the keyboard, wherever it is: its window may be closed, minimised or on the Dashboard.
    func focus(_ inst: ClaudeInstance) {
        let id = windowToShow(project: inst.cwd, own: inst.windowID)
        if inst.windowID != id { move(inst, to: id) }
        if config(id).projectPath == nil { setProject(inst.cwd, for: id) }      // it shows the project list
        update(id) { $0.show(inst.id) }
        NSApp.activate()
        if let window = nsWindows[id] {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        }
        giveKeyboard(to: inst, tries: 40)
    }

    /// A branch chosen in the Code panel is open in another folder (git worktree), and git allows it in one at a time: offers
    /// to go to that folder, in a window of its own. The window you are in stays as it is.
    func openWorktree(_ folder: String, branch: String) {
        let name = (folder as NSString).lastPathComponent, short = (folder as NSString).abbreviatingWithTildeInPath
        let alert = NSAlert()
        guard ProjectPath.isFolder(folder) else {
            alert.messageText = "\(branch) belongs to a folder that isn't there"
            alert.informativeText = "\(short)\n\nGit keeps the branch for that folder. If you deleted it, run \"git worktree prune\" in this "
                + "project, then choose the branch again. If it is on a disk, connect the disk."
            _ = world.confirm(alert)
            return
        }
        alert.messageText = "\(branch) is open in \(name)"
        alert.informativeText = "\(short)\n\nGit allows a branch in one folder at a time, so this folder can't switch to it. "
            + "You can open \(name) in another window; this one stays as it is."
        alert.addButton(withTitle: "Open \(name)")
        alert.addButton(withTitle: "Cancel")
        guard world.confirm(alert) else { return }
        // Git gives the real path; the project may be known under another one (a link, /tmp).
        let real = ProjectFiles.realPath(folder)
        let path = (openConfigs.compactMap(\.config.projectPath) + recentProjects).first { ProjectFiles.realPath($0) == real } ?? folder
        let isOpen = openConfigs.contains { $0.config.projectPath == path }
        let id = windowToShow(project: path, own: nil)
        if !isOpen { openProject(path, in: id) }        // with the terminals it had when it was closed
        if let window = nsWindows[id] {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        }
    }

    /// Continues a conversation from the Activity panel's list, in a window where you see it. One that a terminal already
    /// has isn't started twice (both would write to it): you go to that terminal, started again if Claude ended in it.
    func resumeSession(_ id: String, name: String, project: String) {
        if let open = instances.first(where: { $0.currentSessionID == id }) {
            if Self.claudeRuns(open.status) { focus(open) }
            else if let again = restart(open) { focus(again) }
            return
        }
        guard folderIsThere(project) else { return }
        let window = windowToShow(project: project, own: nil)
        if config(window).projectPath == nil { setProject(project, for: window) }
        let saved = SavedInstance(id: UUID(), name: name, cwd: project, windowID: window, sessionID: id)
        guard let inst = newInstance(in: window, resume: saved) else { return }
        focus(inst)
    }

    nonisolated static func claudeRuns(_ status: InstanceStatus) -> Bool { status != .shell && status != .exited }

    /// The terminal may not be in its window yet: a tab, a view or a window that just opened shows it a moment later.
    private func giveKeyboard(to inst: ClaudeInstance, tries: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + (tries == 40 ? 0 : 0.05)) { [weak self, weak inst] in
            guard let self, let inst, inst.windowID != nil, self.instances.contains(where: { $0.id == inst.id }) else { return }
            if let window = inst.terminal.window { window.makeFirstResponder(inst.terminal) }
            else if tries > 0 { self.giveKeyboard(to: inst, tries: tries - 1) }
        }
    }
}
