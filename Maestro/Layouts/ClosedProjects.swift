import Foundation

/// The terminals a window showed when its project was closed, and how they were laid out.
struct ClosedProject: Codable {
    var instances: [SavedInstance]
    var layout: PaneLayout
    var columns: Int
    /// Position in `instances` of the terminal that was selected.
    var selected: Int?
}

/// Terminals of closed projects (closed-projects.json), so that opening the project again brings them back.
@MainActor
final class ClosedProjects {
    private let url: URL
    private var byPath: [String: ClosedProject]

    init(url: URL = AppPaths.closedProjects) {
        self.url = url
        byPath = StoredFile.load([String: ClosedProject].self, from: url) ?? [:]
    }

    /// Replaces what an earlier close kept for this project; a window without terminals changes nothing.
    func remember(_ project: ClosedProject, for path: String) {
        guard !project.instances.isEmpty else { return }
        byPath[path] = project
        StoredFile.save(byPath, to: url)
    }

    /// What to reopen, once: a second window on the project must not resume the same conversations.
    /// Leaves out conversations already `running` in another pane. Those whose folder is missing stay remembered: its
    /// disk may only be disconnected.
    func take(_ path: String, running: Set<String>) -> ClosedProject? {
        guard var project = byPath.removeValue(forKey: path) else { return nil }
        var missing = project
        missing.selected = nil
        missing.instances = project.instances.filter { !ProjectPath.isFolder($0.cwd) && !running.contains($0.sessionID) }
        if !missing.instances.isEmpty { byPath[path] = missing }
        StoredFile.save(byPath, to: url)
        let selectedID = project.selected.flatMap { project.instances.indices.contains($0) ? project.instances[$0].id : nil }
        project.instances.removeAll {
            // The session id ends up in a shell command: only well-formed ones.
            !ClaudeInstance.isValidSessionID($0.sessionID) || running.contains($0.sessionID)
                || !ProjectPath.isFolder($0.cwd)
        }
        project.selected = project.instances.firstIndex { $0.id == selectedID }
        return project.instances.isEmpty ? nil : project
    }

    func forget(_ path: String) {
        guard byPath.removeValue(forKey: path) != nil else { return }
        StoredFile.save(byPath, to: url)
    }
}
