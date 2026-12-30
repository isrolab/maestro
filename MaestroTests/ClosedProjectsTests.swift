import Foundation
import Testing
@testable import Maestro

@MainActor
struct ClosedProjectsTests {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("closed-\(UUID().uuidString)")
    var url: URL { dir.appendingPathComponent("closed-projects.json") }

    init() throws { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }

    private func terminal(_ n: Int, cwd: String? = nil) -> SavedInstance {
        SavedInstance(id: UUID(), name: "shop #\(n)", cwd: cwd ?? dir.path, windowID: nil, sessionID: "session-\(n)")
    }

    @Test func comesBackOnceWithItsLayoutAfterARelaunch() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        ClosedProjects(url: url).remember(ClosedProject(instances: [terminal(1), terminal(2)], layout: .tabs, columns: 3, selected: 1), for: "/shop")
        let next = ClosedProjects(url: url)
        #expect(next.take("/other", running: []) == nil)
        let back = try #require(next.take("/shop", running: []))
        #expect(back.instances.map(\.name) == ["shop #1", "shop #2"])
        #expect(back.layout == .tabs && back.columns == 3 && back.selected == 1)
        #expect(next.take("/shop", running: []) == nil)
        #expect(ClosedProjects(url: url).take("/shop", running: []) == nil)
    }

    @Test func leavesOutWhatCannotOrMustNotComeBack() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ClosedProjects(url: url)
        var unsafe = terminal(3); unsafe.sessionID = "x; rm -rf ~"
        let all = [terminal(1), terminal(2, cwd: "/no/such/folder"), unsafe, terminal(4)]
        store.remember(ClosedProject(instances: all, layout: .grid, columns: 0, selected: 3), for: "/shop")
        let back = try #require(store.take("/shop", running: ["session-1"]))
        #expect(back.instances.map(\.name) == ["shop #4"])
        #expect(back.selected == 0)
    }

    /// A project on a disk that isn't connected: opening it must not forget its terminals.
    @Test func terminalsOfAMissingFolderAreKeptUntilItIsBack() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        let drive = dir.appendingPathComponent("drive")
        let store = ClosedProjects(url: url)
        store.remember(ClosedProject(instances: [terminal(1, cwd: drive.path), terminal(2), terminal(3, cwd: drive.path)],
                                     layout: .tabs, columns: 2, selected: 0), for: "/shop")
        #expect(store.take("/shop", running: ["session-3"])?.instances.map(\.name) == ["shop #2"])
        #expect(ClosedProjects(url: url).take("/shop", running: []) == nil)      // still missing, after a relaunch too
        try FileManager.default.createDirectory(at: drive, withIntermediateDirectories: true)
        let back = try #require(ClosedProjects(url: url).take("/shop", running: []))
        #expect(back.instances.map(\.name) == ["shop #1"] && back.layout == .tabs && back.columns == 2)
        #expect(ClosedProjects(url: url).take("/shop", running: []) == nil)
    }

    @Test func whatIsSavedForTheNextLaunch() {
        // #2 waits for its disk; #3 waited too, but its conversation was resumed by hand.
        let saved = AppModel.instancesToSave(running: [terminal(1), terminal(3)], waiting: [terminal(2), terminal(3)])
        #expect(saved.map(\.name) == ["shop #1", "shop #3", "shop #2"])
    }

    @Test func aFileOrNothingIsNotAFolder() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("file")
        try Data().write(to: file)
        #expect(ProjectPath.isFolder(dir.path) && !ProjectPath.isFolder(file.path) && !ProjectPath.isFolder("/no/such/folder"))
    }

    @Test func closingAnEmptyWindowKeepsWhatWasRemembered() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ClosedProjects(url: url)
        store.remember(ClosedProject(instances: [terminal(1)], layout: .grid, columns: 0), for: "/shop")
        store.remember(ClosedProject(instances: [], layout: .grid, columns: 0), for: "/shop")
        #expect(store.take("/shop", running: []) != nil)
        store.remember(ClosedProject(instances: [terminal(1)], layout: .grid, columns: 0), for: "/shop")
        store.forget("/shop")
        #expect(store.take("/shop", running: []) == nil)
    }
}

struct GridShapeTests {
    @Test func rows() {
        #expect(GridShape.rows(0, columns: 0) == [])
        #expect(GridShape.rows(1, columns: 0) == [1])
        #expect(GridShape.rows(2, columns: 0) == [2])
        #expect(GridShape.rows(3, columns: 0) == [2, 1])
        #expect(GridShape.rows(4, columns: 0) == [2, 2])
        #expect(GridShape.rows(6, columns: 0) == [3, 3])
        #expect(GridShape.rows(10, columns: 0) == [4, 4, 2])
        #expect(GridShape.rows(6, columns: 4) == [4, 2])
    }

    @Test func labels() {
        func label(_ n: Int, _ columns: Int = 0, _ layout: PaneLayout = .grid) -> String {
            GridShape.label(n, layout: layout, columns: columns)
        }
        #expect([label(1), label(2), label(4), label(6)] == ["1 terminal", "2 side by side", "2 × 2", "3 × 2"])
        #expect([label(2, 1), label(6, 4), label(4, 0, .tabs)] == ["2 stacked", "4 + 2", "4 tabs"])
    }
}
