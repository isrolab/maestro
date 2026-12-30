import AppKit

/// Command-line options, e.g.
///   open -a "Maestro" --args --project ~/Code/app --instances 4
/// --project <path>     project folder for the first window
/// --instances <n>      start n Claude instances there
/// --panel code|activity (git and files also mean code, usage means activity), --role terminals|dashboard, --layout grid|tabs
/// --open-settings [general|account|devices]   open the Settings window too, on that tab (documentation screenshots)
/// --claude-args "<args>" extra `claude` arguments for those instances only (shell syntax), e.g. for tests:
///                      --claude-args "--model haiku --permission-mode default 'Create hello.txt'"
/// MAESTRO_SNAPSHOT_DIR=<dir> (env) writes a PNG of each window every few seconds (for debugging).
enum LaunchOptions {
    /// The argument after `name`, e.g. `--project <path>` (it may start with "--": `--claude-args "--model haiku"`).
    static func value(_ name: String, in args: [String] = CommandLine.arguments) -> String? {
        guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    /// The app was launched to host the unit tests (MaestroTests): start nothing.
    static var isRunningTests: Bool {
        isRunningTests(environment: ProcessInfo.processInfo.environment)
    }

    static func isRunningTests(environment env: [String: String]) -> Bool {
        env["XCTestConfigurationFilePath"] != nil || env["XCTestBundlePath"] != nil || env["XCTestSessionIdentifier"] != nil
    }

    @MainActor static func apply(to window: UUID, model: AppModel) {
        guard let raw = value("--project") else { return }
        let path = (raw as NSString).expandingTildeInPath
        model.setProject(path, for: window)
        if let p = value("--panel"), let panel = SidePanel(name: p) {
            model.update(window) { $0.showActivity = panel == .activity; $0.showInspector = panel == .code }
        }
        if let r = value("--role"), let role = WindowRole(rawValue: r) { model.update(window) { $0.role = role } }
        if let l = value("--layout"), let layout = PaneLayout(rawValue: l) { model.update(window) { $0.layout = layout } }

        let n = Int(value("--instances") ?? "0") ?? 0
        let claudeArgs = value("--claude-args") ?? ""
        for _ in 0..<n { guard model.newInstance(in: window, launchArgs: claudeArgs) != nil else { break } }
    }

    /// `cacheDisplay` doesn't capture the terminal's background (SwiftTerm draws it outside `draw(_:)`),
    /// so those areas come out transparent and image viewers show them white. Lay the capture over the
    /// terminal background colour so snapshots look like the screen.
    @MainActor private static func opaque(_ rep: NSBitmapImageRep) -> NSBitmapImageRep {
        guard let out = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: rep.pixelsWide, pixelsHigh: rep.pixelsHigh,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let ctx = NSGraphicsContext(bitmapImageRep: out) else { return rep }
        let rect = NSRect(x: 0, y: 0, width: rep.pixelsWide, height: rep.pixelsHigh)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        TerminalTheme.background.setFill()
        rect.fill()
        rep.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
        NSGraphicsContext.restoreGraphicsState()
        return out
    }

    /// `--open-settings`: true once, for the first window that asks (it opens Settings with `openSettings`;
    /// the old `showSettingsWindow:` action does nothing since macOS 14).
    @MainActor private static var openSettingsPending = CommandLine.arguments.contains("--open-settings")
    @MainActor static func takeOpenSettings() -> Bool {
        defer { openSettingsPending = false }
        if openSettingsPending, let t = value("--open-settings"), SettingsTab(rawValue: t) != nil {
            UserDefaults.standard.set(t, forKey: "settingsTab")
        }
        return openSettingsPending
    }

    /// True while writing debug snapshots (MAESTRO_SNAPSHOT_DIR).
    static let isSnapshotting = ProcessInfo.processInfo.environment["MAESTRO_SNAPSHOT_DIR"] != nil

    @MainActor static func startSnapshots(model: AppModel) {
        guard let dir = ProcessInfo.processInfo.environment["MAESTRO_SNAPSHOT_DIR"] else { return }
        // Window pictures can show code and prompts: a folder only you can read.
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { _ in
            MainActor.assumeIsolated {
                for (i, w) in NSApp.windows.enumerated() where w.isVisible {
                    guard let view = w.contentView?.superview ?? w.contentView,
                          let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
                    view.cacheDisplay(in: view.bounds, to: rep)
                    let url = URL(fileURLWithPath: dir).appendingPathComponent("window-\(i).png")
                    try? opaque(rep).representation(using: .png, properties: [:])?.write(to: url)
                }
            }
        }
    }
}
