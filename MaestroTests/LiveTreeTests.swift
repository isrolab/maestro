import Foundation
import CoreServices
import Testing
@testable import Maestro

struct LiveTreeTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let tree = ProjectFiles.buildTree(["docs/sessions/a.md", "docs/sessions/b.md", "docs/guide.md", "src/main.swift", "README.md"])

    private func change(_ path: String, _ secondsAgo: Double = 5) -> FileChangeEvent {
        FileChangeEvent(path: path, time: now.addingTimeInterval(-secondsAgo), removed: false)
    }
    private func shown(_ folders: TreeFolders, _ live: Set<String>) -> [String] {
        TreeRow.visible(tree) { folders.isOpen($0, live: live) }.map(\.id)
    }

    @Test func aChangeOpensItsFoldersUntilItIsQuiet() {
        let folders = TreeFolders()
        #expect(shown(folders, []) == ["docs/", "src/", "README.md"])
        let live = TreeFolders.live([change("docs/sessions/a.md")], now: now)
        #expect(live == ["docs/", "docs/sessions/"])
        #expect(shown(folders, live) == ["docs/", "docs/sessions/", "docs/sessions/a.md", "docs/sessions/b.md", "docs/guide.md", "src/", "README.md"])
        #expect(TreeFolders.live([change("docs/sessions/a.md", TreeFolders.quiet + 1)], now: now).isEmpty)
    }

    @Test func whatYouOpenOrCloseWins() {
        var folders = TreeFolders()
        let live: Set = ["docs/"]
        folders.toggle("src/", live: live)
        #expect(folders.isOpen("src/", live: []))              // stays open when nothing changes
        folders.toggle("docs/", live: live)
        #expect(!folders.isOpen("docs/", live: live))          // closed though files change in it
        folders.forgetQuiet(live: live)
        #expect(!folders.isOpen("docs/", live: live))
        folders.forgetQuiet(live: [])                          // quiet, then a new change
        #expect(folders.isOpen("docs/", live: live))
        #expect(!folders.isOpen("docs/", live: []))
    }

    @Test func switchingBranchDoesNotOpenEverything() {
        let many = (0..<200).map { change("d\($0)/f.txt") }
        #expect(TreeFolders.live(many, now: now).count == TreeFolders.followed)
    }

    @Test func marksForFilesAndFolders() {
        let marks = TreeMarks([
            GitFileChange(path: "docs/guide.md", code: "M", staged: true, added: 2, removed: 1),
            GitFileChange(path: "docs/guide.md", code: "M", staged: false, added: 3, removed: 0),
            GitFileChange(path: "docs/new/", code: "?", staged: false),
            GitFileChange(path: "src/x.swift", code: "A", staged: true, added: 9, removed: 0),
            GitFileChange(path: "src/y.swift", code: "?", staged: false),
        ])
        #expect(marks.file("docs/guide.md") == .init(code: "M", added: 5, removed: 1))
        #expect(marks.file("docs/new/deep/z.md")?.code == "?")      // git names only the new folder
        #expect(marks.file("README.md") == nil)
        #expect(marks.folders["docs/"] == .init(code: "M", count: 2))
        #expect(marks.folders["docs/new/"] == .init(code: "?", count: 1))
        #expect(marks.folders["src/"] == .init(code: "A", count: 2))
    }

    /// A real folder: written to, its change arrives with the project-relative path (/tmp is a link to /private/tmp).
    @MainActor @Test func changesInATemporaryFolderArrive() async throws {
        let dir = URL(fileURLWithPath: "/tmp/maestro-live-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("docs"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(ProjectFiles.realPath(dir.path) == "/private" + dir.path)
        let files = ProjectFiles(root: dir.path)
        defer { files.stop() }
        try await Task.sleep(for: .milliseconds(300))
        try "x".write(to: dir.appendingPathComponent("docs/new.md"), atomically: false, encoding: .utf8)
        for _ in 0..<100 where !(files.recent.contains { $0.path == "docs/new.md" } && files.fileCount == 1) {
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(files.recent.map(\.path).contains("docs/new.md"))
        #expect(files.allFiles.map(\.id) == ["docs/new.md"])       // the tree was read again
    }

    /// Too many changes at once: macOS names only a folder, sometimes one above the project.
    @MainActor @Test func changesMacOSDidNotListAreLookedFor() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("maestro-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let files = ProjectFiles(root: dir.path)
        files.stop()        // only the events given here
        func count(_ n: Int) async throws { for _ in 0..<100 where files.fileCount != n { try await Task.sleep(for: .milliseconds(30)) } }
        try await Task.sleep(for: .milliseconds(200))
        var asked = 0
        files.onChange = { asked += 1 }
        for i in 0..<5 { try "x".write(to: dir.appendingPathComponent("\(i).txt"), atomically: true, encoding: .utf8) }
        files.handle([(dir.deletingLastPathComponent().path, UInt32(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagUserDropped))])
        try await count(5)
        #expect(files.fileCount == 5 && asked == 1 && files.recent.isEmpty)
        // Asked while reading: read again after it, so the last file is there too.
        files.reloadTree()
        try "x".write(to: dir.appendingPathComponent("last.txt"), atomically: true, encoding: .utf8)
        files.reloadTree()
        try await count(6)
        #expect(files.fileCount == 6)
        #expect(!ProjectFiles.lostDetails(UInt32(kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemIsFile)))
    }

    @Test func filesAndGitShareTheWidth() {
        #expect(CodePanel.filesWidth(50, of: 560) == 180)
        #expect(CodePanel.filesWidth(500, of: 560) == 300)
        #expect(CodePanel.filesWidth(CodePanel.sideBySideFrom * 0.42, of: CodePanel.sideBySideFrom) >= 180)
    }
}
