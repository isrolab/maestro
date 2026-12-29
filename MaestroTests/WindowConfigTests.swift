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

struct InstanceNameTests {
    @Test func lowestFreeNumber() {
        #expect(AppModel.freeName(base: "shop", taken: []) == "shop #1")
        #expect(AppModel.freeName(base: "shop", taken: ["shop #2"]) == "shop #1")
        #expect(AppModel.freeName(base: "shop", taken: ["shop #1", "shop #2", "other #3"]) == "shop #3")
    }
}
