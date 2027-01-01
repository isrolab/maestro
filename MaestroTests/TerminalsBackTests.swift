import AppKit
import Testing
@testable import Maestro

/// Terminals coming back: after a relaunch, and when a closed project is opened again. The real `AppModel`, on a folder of
/// its own; its terminals start no program.
@MainActor struct TerminalsBackTests {
    /// One Mac: what stays between two launches of the app.
    @MainActor final class Mac {
        let temp: TempFolder
        let defaults = MemoryDefaults()
        /// Conversations Claude Code has saved.
        var conversations: Set<String> = []
        /// What was asked, and the answer given.
        var asked: [String] = []
        var answer = true

        init() throws { temp = try TempFolder("back") }

        func folder(_ name: String) throws -> String {
            let url = temp.url.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return url.path
        }

        /// Starts the app: `windows` are those macOS brings back.
        func launch(windows: [UUID], withProject: Bool = false, ready: Bool = true) -> AppModel {
            let m = AppModel(world: AppWorld(
                defaults: defaults, paths: SupportPaths(root: temp.url.appendingPathComponent("support")), startsClaude: false,
                conversationExists: { self.conversations.contains($0) },
                confirm: { self.asked.append($0.messageText); return self.answer }, notifier: Notifier(isOn: { false })))
            m.readSavedInstances(resuming: !withProject)
            windows.forEach(m.windowOpened)
            if ready { m.bringTerminalsBack() }
            return m
        }

        /// A terminal in which something was said.
        @discardableResult func talk(_ m: AppModel, in window: UUID) throws -> ClaudeInstance {
            let i = try #require(m.newInstance(in: window))
            conversations.insert(i.currentSessionID)
            return i
        }
    }

    private let w = UUID(), v = UUID()

    private func names(_ m: AppModel, in window: UUID? = nil) -> [String] {
        (window.map(m.instances(in:)) ?? m.instances).map(\.name)
    }

    // MARK: Relaunch

    @Test func aRelaunchBringsEverythingBack() throws {
        let mac = try Mac(), shop = try mac.folder("shop"), blog = try mac.folder("blog")
        var m = mac.launch(windows: [w, v])
        m.openProject(shop, in: w); m.openProject(blog, in: v)
        let a = try mac.talk(m, in: w), b = try mac.talk(m, in: w), c = try mac.talk(m, in: v)
        b.name = "tests"
        m.update(w) { $0.layout = .tabs; $0.columns = 3; $0.selectedInstanceID = a.id }
        m.shutdown()

        m = mac.launch(windows: [w, v])
        #expect(names(m, in: w) == ["shop #1", "tests"] && names(m, in: v) == ["blog #1"])
        #expect(m.instances.map(\.currentSessionID) == [a, b, c].map(\.currentSessionID))
        #expect(m.config(w).projectPath == shop && m.config(w).layout == .tabs && m.config(w).columns == 3)
        #expect(m.config(v).projectPath == blog && mac.asked.isEmpty)
    }

    /// The tab you were on, or the zoomed terminal: also in a new window, and when nothing was said in it.
    @Test func theSelectedTerminalIsStillTheOne() throws {
        for (talked, window) in [(true, w), (true, UUID()), (false, w)] {
            let mac = try Mac(), shop = try mac.folder("shop")
            var m = mac.launch(windows: [w])
            m.openProject(shop, in: w)
            let a = try #require(m.newInstance(in: w))
            if talked { mac.conversations.insert(a.currentSessionID) }
            try mac.talk(m, in: w); try mac.talk(m, in: w)
            m.update(w) { $0.selectedInstanceID = a.id; $0.zoomed = true }
            m.shutdown()
            m = mac.launch(windows: [window])
            #expect(names(m, in: window).count == 3 && m.config(window).zoomed)
            #expect(m.config(window).selectedInstanceID == m.instances[0].id)
        }
    }

    /// The app is killed, or the Mac restarts: nothing is written at the end.
    @Test func withoutAProperQuit() throws {
        let mac = try Mac(), shop = try mac.folder("shop")
        var m = mac.launch(windows: [w])
        m.openProject(shop, in: w)
        try mac.talk(m, in: w)
        let b = try mac.talk(m, in: w)
        m.close(try mac.talk(m, in: w))
        m = mac.launch(windows: [w])
        #expect(names(m) == ["shop #1", "shop #2"] && m.instances.last?.currentSessionID == b.currentSessionID)
    }

    /// The app is killed a moment after launch, before the terminals are back.
    @Test func quittingBeforeTheyAreBackLosesNone() throws {
        let mac = try Mac(), shop = try mac.folder("shop")
        var m = mac.launch(windows: [w])
        m.openProject(shop, in: w)
        let a = try mac.talk(m, in: w)
        m.shutdown()
        m = mac.launch(windows: [w], ready: false)
        #expect(m.instances.isEmpty)
        m.shutdown()
        m = mac.launch(windows: [w])
        #expect(m.instances.map(\.currentSessionID) == [a.currentSessionID] && m.config(w).projectPath == shop)
    }

    /// macOS usually doesn't bring the windows back: one new, empty window opens.
    @Test func theyGoToTheNewWindowWithTheirLayout() throws {
        let mac = try Mac(), shop = try mac.folder("shop"), new = UUID()
        var m = mac.launch(windows: [w])
        m.openProject(shop, in: w)
        try mac.talk(m, in: w); try mac.talk(m, in: w)
        m.update(w) { $0.layout = .tabs }
        m.shutdown()
        m = mac.launch(windows: [new])
        #expect(names(m, in: new) == ["shop #1", "shop #2"])
        #expect(m.config(new).projectPath == shop && m.config(new).layout == .tabs && m.unplacedInstances.isEmpty)
    }

    @Test func twoWindowsButOnlyOneComesBack() throws {
        let mac = try Mac(), shop = try mac.folder("shop"), blog = try mac.folder("blog"), new = UUID()
        var m = mac.launch(windows: [w, v])
        m.openProject(shop, in: w); m.openProject(blog, in: v)
        try mac.talk(m, in: w); try mac.talk(m, in: v)
        m.shutdown()
        m = mac.launch(windows: [new])
        // The first takes the window; the other runs, counted in "1 hidden", never mixed into another project's window.
        #expect(names(m, in: new) == ["shop #1"] && m.config(new).projectPath == shop)
        #expect(m.unplacedInstances.map(\.name) == ["blog #1"])
        // And none is lost at the next launch.
        m.shutdown()
        #expect(names(mac.launch(windows: [new])) == ["shop #1", "blog #1"])
    }

    /// Nothing said yet: there is no conversation to resume, but the terminal and its name come back.
    @Test func aTerminalWhereNothingWasSaid() throws {
        let mac = try Mac(), shop = try mac.folder("shop")
        var m = mac.launch(windows: [w])
        m.openProject(shop, in: w)
        let a = try #require(m.newInstance(in: w))
        a.name = "review"
        m.shutdown()
        m = mac.launch(windows: [w])
        #expect(names(m) == ["review"] && m.instances[0].currentSessionID != a.currentSessionID)
    }

    /// After /clear, the terminal comes back to its new conversation.
    @Test func theConversationAfterClear() throws {
        let mac = try Mac(), shop = try mac.folder("shop")
        var m = mac.launch(windows: [w])
        m.openProject(shop, in: w)
        let a = try mac.talk(m, in: w), first = a.currentSessionID
        for e in [["hook_event_name": "SessionStart", "session_id": first], ["hook_event_name": "SessionEnd", "session_id": first],
                  ["hook_event_name": "SessionStart", "session_id": "after-clear"]] {
            a.handle(try #require(HookEvent.parse(JSONSerialization.data(withJSONObject: e))))
        }
        mac.conversations.insert("after-clear")
        #expect(a.currentSessionID == "after-clear")
        m = mac.launch(windows: [w])        // no proper quit either
        #expect(m.instances.map(\.currentSessionID) == ["after-clear"])
    }

    @Test func aMissingFolderWaitsForItsDisk() throws {
        let mac = try Mac(), shop = try mac.folder("shop"), drive = try mac.folder("drive")
        var m = mac.launch(windows: [w, v])
        m.openProject(shop, in: w); m.openProject(drive, in: v)
        try mac.talk(m, in: w)
        let b = try mac.talk(m, in: v)
        m.shutdown()
        try FileManager.default.removeItem(atPath: drive)
        for _ in 0..<2 {        // two launches without the disk
            m = mac.launch(windows: [w, v])
            #expect(names(m) == ["shop #1"] && m.config(v).projectPath == nil)
            m.shutdown()
        }
        _ = try mac.folder("drive")
        m = mac.launch(windows: [w, v])
        #expect(names(m).sorted() == ["drive #1", "shop #1"])
        #expect(m.instances.contains { $0.currentSessionID == b.currentSessionID && $0.cwd == drive })
    }

    /// `--project`: the earlier terminals stay out of it, for the next normal launch.
    @Test func aLaunchOnAnotherProjectKeepsThem() throws {
        let mac = try Mac(), shop = try mac.folder("shop"), blog = try mac.folder("blog")
        var m = mac.launch(windows: [w])
        m.openProject(shop, in: w)
        try mac.talk(m, in: w)
        m.shutdown()
        m = mac.launch(windows: [v], withProject: true)
        m.setProject(blog, for: v)
        try mac.talk(m, in: v)
        #expect(names(m) == ["blog #1"])
        m.shutdown()
        #expect(names(mac.launch(windows: [w, v])).sorted() == ["blog #1", "shop #1"])
    }

    @Test func aDamagedListIsKeptAside() throws {
        let mac = try Mac(), file = mac.temp.url.appendingPathComponent("support/instances.json")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("[{".utf8).write(to: file)
        let m = mac.launch(windows: [w])
        m.shutdown()
        #expect(m.instances.isEmpty)
        #expect(try Data(contentsOf: file.appendingPathExtension("bad")) == Data("[{".utf8))
    }

    @Test func turnedOffInSettings() throws {
        let mac = try Mac(), shop = try mac.folder("shop")
        mac.defaults.set(false, forKey: "restoreInstances")
        var m = mac.launch(windows: [w])
        m.openProject(shop, in: w)
        try mac.talk(m, in: w)
        m.shutdown()
        m = mac.launch(windows: [w])
        #expect(m.instances.isEmpty && m.config(w).projectPath == nil)
    }

    // MARK: Closing and opening a project

    @Test func openingAClosedProjectBringsItsTerminalsBack() throws {
        let mac = try Mac(), shop = try mac.folder("shop"), blog = try mac.folder("blog")
        let m = mac.launch(windows: [w])
        m.openProject(shop, in: w)
        let a = try mac.talk(m, in: w), b = try mac.talk(m, in: w)
        m.update(w) { $0.layout = .tabs; $0.columns = 2; $0.selectedInstanceID = a.id }
        m.closeProject(in: w)
        #expect(mac.asked == ["Close shop?"] && m.instances.isEmpty && m.config(w).projectPath == nil)
        m.openProject(blog, in: w)
        #expect(m.instances.isEmpty)
        m.closeProject(in: w)
        m.openProject(shop, in: w)
        #expect(names(m, in: w) == ["shop #1", "shop #2"] && m.instances.map(\.currentSessionID) == [a, b].map(\.currentSessionID))
        #expect(m.config(w).layout == .tabs && m.config(w).columns == 2 && m.config(w).selectedInstanceID == m.instances[0].id)
        // Another window on the project starts empty: one conversation, one terminal.
        m.windowOpened(v)
        m.openProject(shop, in: v)
        #expect(names(m, in: v).isEmpty && m.instances.count == 2)
    }

    @Test func alsoAfterARelaunch() throws {
        let mac = try Mac(), shop = try mac.folder("shop")
        var m = mac.launch(windows: [w])
        m.openProject(shop, in: w)
        let a = try mac.talk(m, in: w)
        m.closeProject(in: w)
        m.shutdown()
        // Opened before the app is ready: they come a moment later, once.
        m = mac.launch(windows: [w], ready: false)
        m.openProject(shop, in: w)
        #expect(m.instances.isEmpty)
        m.bringTerminalsBack()
        #expect(m.instances.map(\.currentSessionID) == [a.currentSessionID])
    }

    @Test func cancelClosesNothing() throws {
        let mac = try Mac(), shop = try mac.folder("shop")
        let m = mac.launch(windows: [w])
        m.openProject(shop, in: w)
        try mac.talk(m, in: w)
        mac.answer = false
        m.closeProject(in: w); m.closeAllInstances(in: w)
        #expect(m.restart(m.instances[0]) == nil)
        #expect(mac.asked.count == 3 && names(m) == ["shop #1"] && m.config(w).projectPath == shop)
    }

    /// The user's rule: only closing the project remembers them.
    @Test func terminalsClosedOneByOneStayClosed() throws {
        let mac = try Mac(), shop = try mac.folder("shop")
        let m = mac.launch(windows: [w])
        m.openProject(shop, in: w)
        m.close(try mac.talk(m, in: w))
        try mac.talk(m, in: w)
        m.closeAllInstances(in: w)
        #expect(m.config(w).projectPath == shop)
        m.closeProject(in: w)
        m.openProject(shop, in: w)
        #expect(m.instances.isEmpty)
    }

    /// Another window still has a "shop #1".
    @Test func aNameTakenMeanwhile() throws {
        let mac = try Mac(), shop = try mac.folder("shop")
        let m = mac.launch(windows: [w, v])
        m.openProject(shop, in: w)
        let a = try mac.talk(m, in: w)
        m.closeProject(in: w)
        m.setProject(shop, for: v)
        try mac.talk(m, in: v)
        m.openProject(shop, in: w)
        #expect(names(m, in: v) == ["shop #1"] && names(m, in: w) == ["shop #2"])
        #expect(m.instances(in: w)[0].currentSessionID == a.currentSessionID)
    }

    @Test func aFolderThatIsGoneSaysSoAndForgetsNothing() throws {
        let mac = try Mac(), shop = try mac.folder("shop")
        let m = mac.launch(windows: [w])
        m.openProject(shop, in: w)
        try mac.talk(m, in: w)
        m.closeProject(in: w)
        try FileManager.default.removeItem(atPath: shop)
        m.openProject(shop, in: w)
        #expect(mac.asked.last == "The folder shop isn't there" && m.config(w).projectPath == nil)
        _ = try mac.folder("shop")
        m.openProject(shop, in: w)
        #expect(names(m, in: w) == ["shop #1"])
    }

    // MARK: A branch open in another folder

    @Test func aBranchOpenInAnotherFolderOpensThatFolder() throws {
        let mac = try Mac(), shop = try mac.folder("shop"), other = try mac.folder("shop-main")
        let m = mac.launch(windows: [w])
        var opened: [UUID] = []
        m.openWindow = { opened.append($0); m.windowOpened($0) }
        m.openProject(shop, in: w)
        try mac.talk(m, in: w)
        mac.answer = false
        m.openWorktree(other, branch: "work/main")
        #expect(mac.asked == ["work/main is open in shop-main"] && opened.isEmpty)
        mac.answer = true
        m.openWorktree(other, branch: "work/main")
        let new = try #require(opened.first)
        #expect(m.config(new).projectPath == other && m.config(new).role == .terminals)
        #expect(m.config(w).projectPath == shop && names(m, in: w) == ["shop #1"])
        m.openWorktree(other, branch: "work/main")      // already open: no second window
        #expect(opened.count == 1)
        // Closed, then opened this way again: its terminals come back, in the window left on the project list.
        let a = try mac.talk(m, in: new)
        m.closeProject(in: new)
        m.openWorktree(other, branch: "work/main")
        #expect(opened.count == 1 && m.instances(in: new).map(\.currentSessionID) == [a.currentSessionID])
        // Deleted without telling git.
        m.closeProject(in: new)
        try FileManager.default.removeItem(atPath: other)
        m.openWorktree(other, branch: "work/main")
        #expect(mac.asked.last == "work/main belongs to a folder that isn't there" && m.config(new).projectPath == nil)
    }

    // MARK: Restart

    @Test func restartKeepsThePlaceTheNameAndTheConversation() throws {
        let mac = try Mac(), shop = try mac.folder("shop")
        let m = mac.launch(windows: [w])
        m.openProject(shop, in: w)
        let a = try mac.talk(m, in: w)
        try mac.talk(m, in: w)
        a.name = "api"
        let again = try #require(m.restart(a))
        #expect(names(m) == ["api", "shop #2"] && again.currentSessionID == a.currentSessionID && again.id != a.id)
        #expect(names(mac.launch(windows: [w])) == ["api", "shop #2"])
    }
}
