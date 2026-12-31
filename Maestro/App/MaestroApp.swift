import SwiftUI
import UserNotifications

/// Entry point. Under unit tests (the app hosts MaestroTests) nothing of Maestro starts: no windows, no hooks
/// setup, no instances restored, no files written. The test host has the real app's bundle id, so it shares its
/// settings and support folder (see CLAUDE.md).
@main
enum MaestroMain {
    static func main() {
        if LaunchOptions.isRunningTests {
            TestHost.run()
        } else {
            MaestroApp.main()
        }
    }
}

/// A bare application for the test bundle to run in.
@MainActor
private final class TestHost: NSObject, NSApplicationDelegate {
    private static let delegate = TestHost()

    nonisolated static func run() {
        MainActor.assumeIsolated {
            let app = NSApplication.shared
            app.setActivationPolicy(.accessory)      // no Dock icon, but it still answers "quit" when the tests end
            app.delegate = delegate
            app.run()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply { .terminateNow }
    func application(_ app: NSApplication, shouldSaveSecureApplicationState coder: NSCoder) -> Bool { false }
    func application(_ app: NSApplication, shouldRestoreSecureApplicationState coder: NSCoder) -> Bool { false }
}

struct MaestroApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel.shared

    var body: some Scene {
        WindowGroup("Maestro", id: "workspace", for: UUID.self) { $windowID in
            WindowIDResolver(windowID: $windowID)
                .environment(model)
        }
        .defaultSize(width: 1500, height: 950)
        .commands { MaestroCommands(model: model) }

        Settings {
            SettingsView().environment(model)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        MainActor.assumeIsolated { AppModel.shared.start() }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated {
            let running = AppModel.shared.instances.filter { $0.status != .exited }
            guard !running.isEmpty else { return .terminateNow }
            let working = running.filter { $0.status == .working }.count
            let alert = NSAlert()
            alert.messageText = "Quit and stop \(running.count) Claude instance\(running.count == 1 ? "" : "s")?"
            alert.informativeText = (working > 0 ? "\(working) \(working == 1 ? "is" : "are") still working. " : "")
                + (AppModel.shared.restoreInstances
                   ? "Their conversations will be resumed the next time you open Maestro."
                   : "Resuming on launch is off in Settings.")
            alert.addButton(withTitle: "Quit")
            alert.addButton(withTitle: "Cancel")
            return alert.runModal() == .alertFirstButtonReturn ? .terminateNow : .terminateCancel
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { AppModel.shared.shutdown() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    // Clicking a notification focuses the instance.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler done: @escaping () -> Void) {
        let id = response.notification.request.content.userInfo["instance"] as? String
        nonisolated(unsafe) let done = done        // called once, on the main queue
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                if let id, let inst = AppModel.shared.instances.first(where: { $0.id.uuidString == id }) {
                    AppModel.shared.focus(inst)
                }
            }
            done()
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done([.banner, .sound])
    }
}

/// The window that has keyboard focus, so menu commands act on it.
struct FocusedWindowKey: FocusedValueKey { typealias Value = UUID }
extension FocusedValues {
    var maestroWindow: UUID? {
        get { self[FocusedWindowKey.self] }
        set { self[FocusedWindowKey.self] = newValue }
    }
}

struct MaestroCommands: Commands {
    let model: AppModel
    @FocusedValue(\.maestroWindow) private var window
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About Maestro") { AboutPanel.show() }
        }
        CommandGroup(after: .newItem) {
            Button("New Claude Instance") {
                if let window { model.newInstance(in: window) }
            }
            .keyboardShortcut("t", modifiers: .command)
            .disabled(window.map { model.config($0).role == .dashboard } ?? true)     // it would start out of sight

            Button("New Dashboard Window") {
                let id = UUID()
                model.windowConfigs[id] = WindowConfig(role: .dashboard,
                                                       projectPath: window.flatMap { model.config($0).projectPath },
                                                       showInspector: false)
                model.update(id) { _ in }
                openWindow(value: id)
            }
            .keyboardShortcut("n", modifiers: [.command, .option])

            Button("Open Project…") { if let window { model.chooseProject(for: window) } }
                .keyboardShortcut("o", modifiers: .command)
                .disabled(window == nil)

            Button("Close Project") { if let window { model.closeProject(in: window) } }
                .keyboardShortcut("w", modifiers: [.command, .shift])
                .disabled(window.map { model.config($0).projectPath == nil } ?? true)
        }

        CommandMenu("Instances") {
            Button("Go to Next Waiting Instance") { model.focusNextWaiting() }
                .keyboardShortcut("j", modifiers: .command)
            Button("Close All Instances…") { if let window { model.closeAllInstances(in: window) } }
                .disabled(window.map { model.shownInstances(in: $0).isEmpty } ?? true)
            Divider()
            ForEach(1..<10) { n in
                Button("Focus Pane \(n)") {
                    if let window {
                        let list = model.shownInstances(in: window)
                        if n <= list.count { model.focus(list[n - 1]) }
                    }
                }
                .keyboardShortcut(KeyEquivalent(Character("\(n)")), modifiers: .command)
            }
            Divider()
            Button("Bigger Text") { model.fontSize = min(model.fontSize + 1, 28); model.applyFontSize() }
                .keyboardShortcut("+", modifiers: .command)
            Button("Smaller Text") { model.fontSize = max(model.fontSize - 1, 8); model.applyFontSize() }
                .keyboardShortcut("-", modifiers: .command)
        }

        CommandGroup(before: .windowList) {
            Button("Show or Hide Usage Bar") { UsageBarController.shared.toggle() }
                .keyboardShortcut("u", modifiers: [.command, .option])
            Divider()
        }

        CommandMenu("Layout") {
            Button("Even Out Terminal Sizes") {
                if let window { model.update(window) { $0.arrange(columns: $0.columns) } }
            }
            .keyboardShortcut("e", modifiers: [.command, .option])
            .disabled(window.map { model.shownInstances(in: $0).isEmpty } ?? true)
            Divider()
            Button("Spread Windows Over All Screens") {
                model.layouts.spreadOverScreens(model: model) { openWindow(value: $0) }
            }
            .keyboardShortcut("l", modifiers: [.command, .option])
            Button("Save Current Arrangement…") { promptSaveLayout() }
            Divider()
            ForEach(model.layouts.presets) { p in
                Menu(p.name) {
                    Button("Open with Instances") { model.layouts.apply(p, model: model, openWindow: { openWindow(value: $0) }, spawnInstances: true) }
                    Button("Open Windows Only") { model.layouts.apply(p, model: model, openWindow: { openWindow(value: $0) }, spawnInstances: false) }
                    Divider()
                    Button("Delete") { model.layouts.delete(p) }
                }
            }
        }
    }

    private func promptSaveLayout() {
        let alert = NSAlert()
        alert.messageText = "Save the current window arrangement"
        alert.informativeText = "Saves each window's screen, size, role and number of instances."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.placeholderString = NSScreen.screens.count > 1 ? "\(NSScreen.screens.count) screens" : "MacBook"
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn {
            let name = field.stringValue.isEmpty ? field.placeholderString ?? "Layout" : field.stringValue
            model.layouts.saveCurrent(name: name, model: model)
        }
    }
}

/// Gives each window a stable id: the restored/opened value, or a new one stored back into
/// the scene so macOS restores it next launch.
struct WindowIDResolver: View {
    @Binding var windowID: UUID?
    @State private var fallback = UUID()
    var body: some View {
        WorkspaceWindow(windowID: windowID ?? fallback)
            .onAppear { if windowID == nil { windowID = fallback } }
    }
}
