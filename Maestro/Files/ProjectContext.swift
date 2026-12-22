import Foundation

/// Everything the panels show for one project folder: git state and files.
@MainActor @Observable
final class ProjectContext {
    let root: String
    let git: GitModel
    let files: ProjectFiles
    @ObservationIgnored private var gitRefreshScheduled = false
    @ObservationIgnored private var timer: Timer?

    init(root: String) {
        self.root = root
        git = GitModel(root: root)
        files = ProjectFiles(root: root)
        git.refresh()
        files.onChange = { [weak self] in self?.scheduleGitRefresh() }
        // Also poll, for changes FSEvents doesn't see (e.g. remote refs after a fetch elsewhere).
        timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.git.refresh() }
        }
    }

    private func scheduleGitRefresh() {
        guard !gitRefreshScheduled else { return }
        gitRefreshScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            self?.gitRefreshScheduled = false
            self?.git.refresh()
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        files.stop()
    }

    var name: String { (root as NSString).lastPathComponent }
}
