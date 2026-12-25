import AppKit

struct LayoutWindow: Codable, Hashable {
    var frame: CGRect
    var screenName: String
    var config: WindowConfig
    var instanceCount: Int
}

struct LayoutPreset: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var windows: [LayoutWindow]
}


/// Named arrangements of windows across screens, e.g. "Office — 3 screens" or "MacBook".
@MainActor @Observable
final class LayoutStore {
    private(set) var presets: [LayoutPreset] = []
    /// Windows that should take a frame from a preset once they appear.
    @ObservationIgnored var pendingFrames: [UUID: CGRect] = [:]

    init() {
        if let data = try? Data(contentsOf: AppPaths.layouts),
           let p = try? JSONDecoder().decode([LayoutPreset].self, from: data) { presets = p }
    }

    private func persist() {
        try? FileManager.default.createDirectory(at: AppPaths.support, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(presets) { try? data.write(to: AppPaths.layouts, options: .atomic) }
    }

    /// Captures every open Maestro window: its screen, frame, settings and number of instances.
    func saveCurrent(name: String, model: AppModel) {
        let windows: [LayoutWindow] = model.openWindows.compactMap { id in
            guard let w = model.nsWindows[id] else { return nil }
            return LayoutWindow(frame: w.frame, screenName: w.screen?.localizedName ?? "",
                                config: model.config(id), instanceCount: model.instances(in: id).count)
        }.sorted { $0.frame.minX < $1.frame.minX }
        presets.removeAll { $0.name == name }
        presets.append(LayoutPreset(name: name, windows: windows))
        persist()
    }

    func delete(_ p: LayoutPreset) {
        presets.removeAll { $0.id == p.id }
        persist()
    }

    /// Opens the preset's windows (new ones) on their screens and starts its instances.
    /// `spawnInstances: false` only arranges windows.
    func apply(_ p: LayoutPreset, model: AppModel, openWindow: (UUID) -> Void, spawnInstances: Bool) {
        let screens = NSScreen.screens
        for lw in p.windows {
            let id = UUID()
            var frame = lw.frame
            // If the saved screen is missing (e.g. MacBook alone), fit the window on the main screen.
            if !screens.contains(where: { $0.frame.intersects(lw.frame) }), let main = NSScreen.main {
                frame = main.visibleFrame
            }
            model.windowConfigs[id] = lw.config
            model.update(id) { _ in }
            pendingFrames[id] = frame
            openWindow(id)
            if spawnInstances, lw.config.projectPath != nil {
                for _ in 0..<lw.instanceCount { model.newInstance(in: id) }
            }
        }
    }

    /// Spreads the open windows over all screens, one per screen, each filling it.
    /// With 3 screens or more, the last one becomes a dashboard.
    func spreadOverScreens(model: AppModel, openWindow: (UUID) -> Void) {
        let screens = NSScreen.screens.sorted { $0.frame.minX < $1.frame.minX }
        var windows = model.openWindows.sorted { (model.nsWindows[$0]?.frame.minX ?? 0) < (model.nsWindows[$1]?.frame.minX ?? 0) }
        let project = windows.first.flatMap { model.config($0).projectPath } ?? model.recentProjects.first
        for (i, screen) in screens.enumerated() {
            let id: UUID
            if i < windows.count {
                id = windows[i]
            } else {
                id = UUID()
                model.windowConfigs[id] = WindowConfig(projectPath: project)
                model.update(id) { _ in }
                windows.append(id)
                pendingFrames[id] = screen.visibleFrame
                openWindow(id)
            }
            if screens.count >= 3 && i == screens.count - 1 {
                model.update(id) { $0.role = .dashboard; $0.showInspector = false }
            }
            model.nsWindows[id]?.setFrame(screen.visibleFrame, display: true, animate: true)
        }
    }
}
