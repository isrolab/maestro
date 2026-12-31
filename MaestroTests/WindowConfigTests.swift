import AppKit
import SwiftUI
import Testing
@testable import Maestro

/// Window settings saved by earlier versions (four panels, then two tabs in one panel) must still load.
struct WindowConfigTests {
    @Test func panelNames() {
        #expect(SidePanel(name: "Git") == .code && SidePanel(name: "files") == .code && SidePanel(name: "Code") == .code)
        #expect(SidePanel(name: "usage") == .activity && SidePanel(name: "Activity") == .activity)
        #expect(SidePanel(name: "nope") == nil)
    }

    @Test func configSavedWithTabsDecodes() throws {
        let old = #"{"role":"dashboard","layout":"tabs","columns":2,"projectPath":"/tmp/p","showInspector":false,"inspectorTab":"Usage","zoomed":false}"#
        let back = try JSONDecoder().decode(WindowConfig.self, from: Data(old.utf8))
        #expect(back.projectPath == "/tmp/p" && back.role == .dashboard && back.layout == .tabs && back.columns == 2)
        #expect(!back.showInspector && back.showActivity == nil)
        var c = back; c.showActivity = false
        #expect(try JSONDecoder().decode(WindowConfig.self, from: JSONEncoder().encode(c)).showActivity == false)
    }
}

/// Where you are taken to see a terminal: from a notification, ⌘J, "waiting", Resume.
struct InstancePlaceTests {
    private let a = UUID(), b = UUID(), c = UUID()
    private func terminals(_ path: String?) -> WindowConfig { WindowConfig(projectPath: path) }
    private func dashboard(_ path: String?) -> WindowConfig { WindowConfig(role: .dashboard, projectPath: path) }

    @Test func itsOwnWindowFirstEvenOnTheDashboard() {
        #expect(InstancePlace.find(project: "/p", own: b, open: [(a, terminals("/p")), (b, dashboard("/p"))]) == .window(b))
    }

    @Test func closedWindow() {
        // Same project, then a window with no project, then the project's dashboard; the one in use (first) wins.
        #expect(InstancePlace.find(project: "/p", own: c, open: [(a, terminals(nil)), (b, terminals("/p"))]) == .window(b))
        #expect(InstancePlace.find(project: "/p", own: c, open: [(a, dashboard("/p")), (b, terminals(nil))]) == .window(b))
        #expect(InstancePlace.find(project: "/p", own: c, open: [(a, terminals("/q")), (b, dashboard("/p"))]) == .window(b))
        #expect(InstancePlace.find(project: "/p", own: nil, open: [(a, terminals("/p")), (b, terminals("/p"))]) == .window(a))
        // Never another project's window: its own again.
        #expect(InstancePlace.find(project: "/p", own: c, open: [(a, terminals("/q")), (b, dashboard("/q"))]) == .newWindow(c))
        #expect(InstancePlace.find(project: "/p", own: c, open: []) == .newWindow(c))
    }

    @Test func showingATerminalLeavesTheDashboard() {
        var w = dashboard("/p")
        w.zoomed = true
        w.show(a)
        #expect(w.role == .terminals && w.selectedInstanceID == a && w.zoomed && w.projectPath == "/p")
    }
}

struct RestartTests {
    @Test func saysWhatStopsAndWhatComesBack() {
        #expect(AppModel.restartMessage(status: .working, resumes: true)
                == "Claude is still working: this stops it. The conversation continues in a new terminal, in the same place.")
        #expect(AppModel.restartMessage(status: .waiting, resumes: true) == "The conversation continues in a new terminal, in the same place.")
        #expect(AppModel.restartMessage(status: .shell, resumes: false)
                == "This stops the shell and anything running in it. A new conversation starts, in the same place.")
    }
}

struct ResumeTests {
    /// Resuming a conversation a terminal has: only a terminal where Claude ended starts it again.
    @Test func whereClaudeStillRuns() {
        #expect([InstanceStatus.starting, .working, .waiting, .idle].allSatisfy(AppModel.claudeRuns))
        #expect(!AppModel.claudeRuns(.shell) && !AppModel.claudeRuns(.exited))
    }
}

struct WindowConfigCleanupTests {
    @Test func keepsOpenWindowsAndThoseTerminalsComeBackTo() {
        let open = UUID(), waiting = UUID(), closed = UUID()
        let all = [open: WindowConfig(), waiting: WindowConfig(projectPath: "/p"), closed: WindowConfig(projectPath: "/q")]
        let saved = [SavedInstance(id: UUID(), name: "p #1", cwd: "/p", windowID: waiting, sessionID: "s"),
                     SavedInstance(id: UUID(), name: "p #2", cwd: "/p", windowID: nil, sessionID: "t")]
        #expect(Set(AppModel.configsToKeep(all, open: [open], saved: saved).keys) == [open, waiting])
        #expect(AppModel.configsToKeep(all, open: [], saved: []).isEmpty)
    }
}

struct UsageBarPlacementTests {
    @Test func floatsOnlyWhenNoMaestroWindowIsVisible() {
        #expect(!UsageBarController.shouldFloat(enabled: true, windowVisible: true))
        #expect(UsageBarController.shouldFloat(enabled: true, windowVisible: false))
        #expect(!UsageBarController.shouldFloat(enabled: false, windowVisible: false))
    }
}

struct UsageBarCompactTests {
    @Test func aNarrowWindowKeepsWhatMattersMost() {
        let all: [UsageBarSection] = [.outage, .account, .week, .top, .system, .computers]
        #expect(UsageBarCompact.keep(6, of: all) == all)
        #expect(UsageBarCompact.keep(5, of: all) == [.outage, .account, .week, .top, .system])
        #expect(UsageBarCompact.keep(2, of: all) == [.outage, .week])
        #expect(UsageBarCompact.keep(1, of: all) == [.outage])
        #expect(UsageBarCompact.keep(0, of: all) == [])
        #expect(UsageBarCompact.keep(1, of: [.session, .week, .tokens]) == [.week])
    }

    @Test func theBiggestFormIsTriedFirst() {
        let forms = UsageBarCompact.forms(sections: 3)
        #expect(forms == [.full(scale: 1.125, dense: false), .full(scale: 1.1, dense: false), .full(scale: 1.05, dense: false),
                          .full(scale: 1, dense: false), .full(scale: 1, dense: true),
                          .short(count: 3, roomy: true, days: true), .short(count: 3, roomy: false, days: true),
                          .short(count: 2, roomy: false, days: true), .short(count: 1, roomy: false, days: true),
                          .short(count: 1, roomy: false, days: false), .short(count: 0, roomy: false, days: true)])
        #expect(Set(forms).count == forms.count)        // ForEach identifies them by value
        #expect(UsageBarCompact.forms(sections: 0).first == .short(count: 0, roomy: true, days: true))   // "Right-click to choose…"
    }

    /// The form shown is picked by measuring copies that stand still: they must be as wide as the live one.
    @MainActor @Test func stillCopiesAreAsWideAsTheLiveBar() {
        func size(_ view: some View, measuring: Bool = false) -> CGSize {
            NSHostingController(rootView: view.environment(\.usageBarMeasuring, measuring)).sizeThatFits(in: CGSize(width: 1000, height: 1000))
        }
        let clock = UsageBarClock { now in Text(Fmt.hoursCountdown(Date(timeIntervalSince1970: 4e9).timeIntervalSince(now))).barFont(20, .semibold, mono: true).fixedSize() }
        #expect(size(clock).width > 20 && size(clock) == size(clock, measuring: true))
        #expect(size(UsageBarRing(fraction: 0, label: "CPU")) == size(UsageBarRing(fraction: 1, label: "CPU")))
    }

    @MainActor @Test func theTightBarRoundsAndShrinks() {
        #expect(Fmt.diskBytes(494_384_795_648, whole: true) == "494 GB")
        #expect(Fmt.diskBytes(0, whole: true) == "—")
        #expect(Fmt.diskBytes(2_000_000_000_000, whole: true) == Fmt.diskBytes(2_000_000_000_000))
        #expect(UsageBarPace.gaugeWidth("under pace · 61% of week gone", dense: false) == 170)
        #expect(UsageBarPace.gaugeWidth("under pace · 61% of week gone", dense: true) < 150)
    }

    @MainActor @Test func theToolbarLeavesRoomForTheButtons() {
        func space(_ width: CGFloat, _ name: String? = "shop", notices: Int = 0, role: WindowRole = .terminals) -> ToolbarSpace {
            ToolbarSpace(window: width, config: WindowConfig(role: role, projectPath: name.map { "/tmp/" + $0 }), notices: notices)
        }
        func free(_ s: ToolbarSpace) -> CGFloat { s.before + s.after }
        #expect(free(space(500)) == 2 * ToolbarSpace.narrowest)
        #expect(!space(500).switchIcons && space(1200).switchIcons)
        #expect(free(space(1800)) > 900)
        #expect(free(space(1800, notices: 1)) == free(space(1800)) - 120)
        #expect(free(space(1800, "a-much-longer-name")) < free(space(1800)))
        // The switch stays in the middle whatever the folder and the notices, as long as there is room.
        #expect(space(1800).before == space(1800, notices: 2).before)
        #expect(space(1800, "a-much-longer-name").before < space(1800).before)
        // Changing view moves no button, with or without a project.
        #expect(space(1800, role: .dashboard) == space(1800))
        #expect(space(1800, nil, role: .dashboard) == space(1800, nil))
        #expect(space(1800, nil) == space(1800, "Project"))
        #expect(space(900, notices: 1).after == ToolbarSpace.narrowest)
    }
}

struct WindowCoverTests {
    let left = CGRect(x: 0, y: 0, width: 1920, height: 1080), right = CGRect(x: 1920, y: 0, width: 1920, height: 1080)
    let maestro = CGRect(x: 1920, y: 30, width: 1920, height: 1050)

    private func seen(_ window: CGRect, _ above: [CGRect]) -> Double {
        WindowCover.visibleFraction(of: window, above: above, screens: [left, right])
    }

    @Test func coveredOnlyWhenNothingIsLeftToSee() {
        #expect(seen(maestro, []) == 1)
        #expect(seen(maestro, [left]) == 1)                       // a window on the other screen
        #expect(seen(maestro, [maestro]) == 0)                    // same size, exactly over it
        let halves = [CGRect(x: 1920, y: 30, width: 960, height: 1050), CGRect(x: 2880, y: 30, width: 960, height: 1050)]
        #expect(seen(maestro, halves) == 0)                       // two side by side
        #expect(abs(seen(maestro, [halves[0]]) - 0.5) < 0.01)
    }

    @Test func partsOffScreenDoNotCount() {
        #expect(seen(CGRect(x: 5000, y: 0, width: 800, height: 600), []) == 0)
        // Half off the right edge, and the half on screen is covered.
        #expect(seen(CGRect(x: 2880, y: 0, width: 1920, height: 1080), [right]) == 0)
    }
}

struct InstanceNameTests {
    @Test func lowestFreeNumber() {
        #expect(AppModel.freeName(base: "shop", taken: []) == "shop #1")
        #expect(AppModel.freeName(base: "shop", taken: ["shop #2"]) == "shop #1")
        #expect(AppModel.freeName(base: "shop", taken: ["shop #1", "shop #2", "other #3"]) == "shop #3")
    }

    @Test func aClosedProjectStaysClosedWhenSaved() throws {
        let data = try JSONEncoder().encode(WindowConfig(projectPath: nil))
        #expect(try JSONDecoder().decode(WindowConfig.self, from: data).projectPath == nil)
    }

    @Test func onlyWindowsWithTerminalsToResumeKeepTheirProjectAtLaunch() {
        let idle = UUID(), resuming = UUID(), dashboard = UUID()
        let at = AppModel.configsAtLaunch([idle: WindowConfig(layout: .tabs, projectPath: "/p"),
                                           resuming: WindowConfig(projectPath: "/q"),
                                           dashboard: WindowConfig(role: .dashboard, projectPath: "/r")], resuming: [resuming])
        #expect(at[idle]?.projectPath == nil && at[idle]?.layout == .tabs)
        #expect(at[resuming]?.projectPath == "/q")
        #expect(at[dashboard]?.projectPath == "/r")
    }

    @Test func theLeftPanelIsClosedAtLaunchAndTheRightOneAsLeft() {
        let id = UUID()
        var open = WindowConfig(projectPath: "/p")
        #expect(open.showActivity == nil && open.showInspector)
        open.showActivity = true
        open.showInspector = false
        let at = AppModel.configsAtLaunch([id: open], resuming: [id])
        #expect(at[id]?.showActivity == nil && at[id]?.showInspector == false)
    }

    @Test func closingTheZoomedPaneEndsTheZoom() {
        let id = UUID()
        var c = WindowConfig(selectedInstanceID: id, zoomed: true)
        c.instanceClosed(UUID())
        #expect(c.zoomed && c.selectedInstanceID == id)          // another pane closed
        c.instanceClosed(id)
        #expect(!c.zoomed && c.selectedInstanceID == nil)
    }

    @Test func closingAsksOnlyWhenSomethingWouldBeLost() {
        #expect(!AppModel.asksBeforeClosing(status: .idle, hasConversation: false))
        #expect(!AppModel.asksBeforeClosing(status: .exited, hasConversation: true))
        for s in [InstanceStatus.starting, .waiting, .idle] { #expect(AppModel.asksBeforeClosing(status: s, hasConversation: true)) }
        for s in [InstanceStatus.working, .shell] { #expect(AppModel.asksBeforeClosing(status: s, hasConversation: false)) }
    }

    @Test func closeAllMessageCountsTerminals() {
        let one = AppModel.closeAllMessage(running: 1, working: 0)
        #expect(one.hasPrefix("This stops the terminal in this window") && !one.contains("working"))
        let several = AppModel.closeAllMessage(running: 5, working: 1)
        #expect(several.contains("the 5 terminals") && several.contains("1 is still working.") && several.contains("project stays open"))
    }

    @Test func closeProjectMessageCountsTerminals() {
        #expect(AppModel.closeProjectMessage(running: 1, working: 0, reopens: false).hasPrefix("This stops the terminal in this window. Conv"))
        #expect(AppModel.closeProjectMessage(running: 1, working: 0, reopens: true).contains("brings it back"))
        let several = AppModel.closeProjectMessage(running: 3, working: 2, reopens: true)
        #expect(several.contains("the 3 terminals") && several.contains("2 are still working.") && several.contains("brings them back"))
    }
}
