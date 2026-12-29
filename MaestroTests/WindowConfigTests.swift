import Foundation
import Testing
@testable import Maestro

/// The side panel went from four tabs (Git, Files, Activity, Usage) to two (Code, Activity) on 2026-12-25:
/// window settings saved before must still load.
struct WindowConfigTests {
    @Test func oldTabNamesMap() {
        #expect(InspectorTab(name: "Git") == .code)
        #expect(InspectorTab(name: "files") == .code)
        #expect(InspectorTab(name: "Code") == .code)
        #expect(InspectorTab(name: "usage") == .activity)
        #expect(InspectorTab(name: "Activity") == .activity)
        #expect(InspectorTab(name: "nope") == nil)
    }

    @Test func savedConfigWithOldTabDecodes() throws {
        var c = WindowConfig()
        c.projectPath = "/tmp/p"
        c.role = .dashboard
        var json = String(decoding: try JSONEncoder().encode(c), as: UTF8.self)
        json = json.replacingOccurrences(of: "\"inspectorTab\":\"Code\"", with: "\"inspectorTab\":\"Usage\"")
        #expect(json.contains("\"Usage\""))
        let back = try JSONDecoder().decode(WindowConfig.self, from: Data(json.utf8))
        #expect(back.inspectorTab == .activity)
        #expect(back.projectPath == "/tmp/p")
        #expect(back.role == .dashboard)
        // An unknown tab falls back to Code instead of losing the whole window's settings.
        let odd = json.replacingOccurrences(of: "\"Usage\"", with: "\"Something\"")
        #expect(try JSONDecoder().decode(WindowConfig.self, from: Data(odd.utf8)).inspectorTab == .code)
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

    @MainActor @Test func theBarLeavesRoomForTheButtons() {
        func free(_ x: CGFloat, _ width: CGFloat, _ title: String = "shop", waiting: Bool = false, role: WindowRole = .terminals) -> CGFloat {
            UsageBarToolbarItem.freeWidth(detail: CGRect(x: x, y: 0, width: width, height: 500), title: title, role: role, waiting: waiting)
        }
        #expect(free(250, 400) == 0)
        #expect(free(250, 1600) > 1000)
        #expect(free(250, 1600, waiting: true) == free(250, 1600) - 120)
        #expect(free(250, 1600, "a-much-longer-name") < free(250, 1600))
        #expect(free(0, 1600) < free(250, 1600))                       // no sidebar: the window's buttons are in the way
        #expect(free(250, 1600, role: .dashboard) > free(250, 1600))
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

    @Test func closeProjectMessageCountsTerminals() {
        #expect(AppModel.closeProjectMessage(running: 1, working: 0, reopens: false).hasPrefix("This stops the terminal in this window. Conv"))
        #expect(AppModel.closeProjectMessage(running: 1, working: 0, reopens: true).contains("brings it back"))
        let several = AppModel.closeProjectMessage(running: 3, working: 2, reopens: true)
        #expect(several.contains("the 3 terminals") && several.contains("2 are still working.") && several.contains("brings them back"))
    }
}
