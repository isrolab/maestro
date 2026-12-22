import AppKit

/// Command-line options, e.g.
///   open -a "Maestro" --args --project ~/Code/app --instances 4
/// --project <path>     project folder for the first window
/// --instances <n>      start n Claude instances there
/// --panel git|files|usage, --role terminals|dashboard
/// MAESTRO_SNAPSHOT_DIR=<dir> (env) writes a PNG of each window every few seconds (for debugging).
enum LaunchOptions {
    static func value(_ name: String) -> String? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    @MainActor static func apply(to window: UUID, model: AppModel) {
        guard let raw = value("--project") else { return }
        let path = (raw as NSString).expandingTildeInPath
        model.setProject(path, for: window)
        if let p = value("--panel"), let tab = InspectorTab.allCases.first(where: { $0.rawValue.lowercased() == p.lowercased() }) {
            model.update(window) { $0.inspectorTab = tab; $0.showInspector = true }
        }
        if let r = value("--role"), let role = WindowRole(rawValue: r) { model.update(window) { $0.role = role } }
        let n = Int(value("--instances") ?? "0") ?? 0
        for _ in 0..<n { model.newInstance(in: window) }
    }

    @MainActor static func startSnapshots(model: AppModel) {
        guard let dir = ProcessInfo.processInfo.environment["MAESTRO_SNAPSHOT_DIR"] else { return }
        Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { _ in
            MainActor.assumeIsolated {
                for (i, w) in NSApp.windows.enumerated() where w.isVisible {
                    guard let view = w.contentView?.superview ?? w.contentView,
                          let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
                    view.cacheDisplay(in: view.bounds, to: rep)
                    let url = URL(fileURLWithPath: dir).appendingPathComponent("window-\(i).png")
                    try? rep.representation(using: .png, properties: [:])?.write(to: url)
                }
            }
        }
    }
}
