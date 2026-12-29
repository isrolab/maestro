import SwiftUI
import AppKit

/// The usage bar's window: `UsageBarController` (show, hide, size), the floating `UsageBarPanel` and its
/// right-click menu. The content is `UsageBarView` (UsageBar.swift).
@MainActor
final class UsageBarController {
    static let shared = UsageBarController()
    private var panel: NSPanel?
    private var content: NSView?
    private var fitTimer: Timer?
    private var defaultsObserver: NSObjectProtocol?
    /// Each orientation keeps its own place on the screen.
    private static func frameName(vertical: Bool) -> String { vertical ? "UsageBarVertical" : "UsageBar" }
    private static var vertical: Bool { UserDefaults.standard.bool(forKey: "usageBarVertical") }
    /// The orientation the panel is placed for.
    private var placedVertical: Bool?

    /// On by default; remembered across launches.
    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "usageBarVisible") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "usageBarVisible") }
    }

    /// Floating only when you can't see Maestro: while any of its windows shows on a screen, focused or not, the
    /// figures are in it (UsageBarStrip).
    nonisolated static func shouldFloat(enabled: Bool, windowVisible: Bool) -> Bool { enabled && !windowVisible }

    /// Shows or hides the floating bar. Called when a window is covered or uncovered, and by the app's 0.5 s tick for
    /// the rest. Not visible: entirely behind other windows, minimised, hidden (⌘H), on another Space or closed.
    func update() {
        guard started else { return }
        guard Self.enabled else { if panel?.isVisible == true { hidePanel() }; return }
        let visible = WindowCover.isVisible(Array(AppModel.shared.nsWindows.values))
        let float = Self.shouldFloat(enabled: Self.enabled, windowVisible: visible)
        if float != (panel?.isVisible == true) { float ? showPanel() : hidePanel() }
    }
    private var started = false

    func restore() {
        // "Plan Usage" used to be one switch for both the session and the week.
        let d = UserDefaults.standard
        if let plan = d.object(forKey: "usageBarShowPlan") as? Bool {
            if d.object(forKey: "usageBarShowSession") == nil { d.set(plan, forKey: "usageBarShowSession") }
            if d.object(forKey: "usageBarShowWeek") == nil { d.set(plan, forKey: "usageBarShowWeek") }
            d.removeObject(forKey: "usageBarShowPlan")
        }
        started = true
        NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { UsageBarController.shared.update() }
        }
        // First shown by the next tick: the window is up by then, so the floating bar doesn't flash at launch.
    }

    /// Both bars: the one in the windows follows the same default.
    func toggle() {
        Self.enabled.toggle()
        update()
    }

    private func showPanel() {
        if panel == nil { panel = makePanel() }
        // Keep the panel the size of its content: measured every second (counters change width) and right
        // after any setting changes (sections, rows). Measuring from outside SwiftUI's layout avoids the
        // feedback loops of sizingOptions and the missed updates of size preferences. Only while it shows.
        if fitTimer == nil {
            fitTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
                MainActor.assumeIsolated { UsageBarController.shared.refit() }
            }
        }
        if defaultsObserver == nil {
            defaultsObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification,
                                                                      object: nil, queue: .main) { _ in
                DispatchQueue.main.async { MainActor.assumeIsolated { UsageBarController.shared.refit() } }
            }
        }
        panel?.orderFrontRegardless()
        refit()
    }

    private func hidePanel() {
        panel?.orderOut(nil)
        fitTimer?.invalidate()
        fitTimer = nil
        if let defaultsObserver { NotificationCenter.default.removeObserver(defaultsObserver) }
        defaultsObserver = nil
    }

    private func makePanel() -> NSPanel {
        let p = UsageBarPanel(contentRect: NSRect(x: 0, y: 0, width: 900, height: 64),
                              styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isFloatingPanel = true
        p.level = .statusBar                  // above normal windows of every app
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        p.hidesOnDeactivate = false
        p.canHide = false                     // stays when Maestro is hidden (⌘H)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.isReleasedWhenClosed = false
        // The panel follows the content's size (see `refit`). Letting the hosting view size the window
        // itself (sizingOptions) loops between SwiftUI and AppKit layout and overflows the stack.
        let host = NSHostingView(rootView: UsageBarView().environment(AppModel.shared))
        p.embed(host)
        content = host
        place(p, size: host.intrinsicContentSize)
        return p
    }

    /// Where the panel was last left in this orientation. First time: centred at the top of the screen under the menu
    /// bar, or at its right edge when vertical.
    private func place(_ p: NSPanel, size: CGSize) {
        let vertical = Self.vertical, name = Self.frameName(vertical: vertical)
        p.setFrameAutosaveName("")      // or the move below would be saved as the other orientation's place
        if !p.setFrameUsingName(name), let v = (placedVertical == nil ? NSScreen.main : p.screen ?? NSScreen.main)?.visibleFrame {
            p.setFrame(NSRect(x: vertical ? v.maxX - size.width - 8 : v.midX - size.width / 2, y: v.maxY - size.height - 8,
                              width: size.width, height: size.height), display: false)
        }
        p.setFrameAutosaveName(name)
        placedVertical = vertical
    }

    /// Resizes the panel to the content, keeping its top-left corner in place.
    func refit() {
        guard let panel, let content else { return }
        content.invalidateIntrinsicContentSize()
        content.layoutSubtreeIfNeeded()
        if placedVertical != Self.vertical { place(panel, size: content.intrinsicContentSize) }
        fit(content.intrinsicContentSize)
    }

    private func fit(_ size: CGSize) {
        guard let panel, panel.isVisible, size.width > 1, size.height > 1 else { return }
        let screen = (panel.screen ?? NSScreen.main)?.visibleFrame
        let d = UserDefaults.standard
        if Self.vertical {
            if let screen, size.height > screen.height - 16, !d.bool(forKey: "usageBarTwoColumns"),
               !d.bool(forKey: "usageBarColumnsChosen") {
                d.set(true, forKey: "usageBarTwoColumns")   // taller than this screen
                return
            }
        } else if let screen, size.width > screen.width - 16, !d.bool(forKey: "usageBarTwoRows"),
           !d.bool(forKey: "usageBarRowsChosen") {
            d.set(true, forKey: "usageBarTwoRows")   // too wide for this screen: the view re-lays out in two rows
            return
        }
        let f = panel.frame
        guard abs(f.width - size.width) > 0.5 || abs(f.height - size.height) > 0.5 else { return }
        // A column on the right half of the screen keeps its right edge (it is usually parked against it).
        var x = Self.vertical && screen.map({ f.midX > $0.midX }) == true ? f.maxX - size.width : f.minX
        if let screen { x = min(max(x, screen.minX), max(screen.minX, screen.maxX - size.width)) }
        var y = f.maxY - size.height
        if let screen { y = max(screen.minY, min(y, screen.maxY - size.height)) }
        panel.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
    }
}

/// Never takes focus from the app you're working in; a left drag anywhere moves it.
final class UsageBarPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Inside a plain view: as the content view itself, a hosting view resizes the window to its content on its own.
    func embed(_ host: NSHostingView<some View>) {
        host.sizingOptions = [.intrinsicContentSize]    // only reports its ideal size
        let container = NSView(frame: NSRect(origin: .zero, size: frame.size))
        host.frame = container.bounds
        host.autoresizingMask = [.width, .height]
        container.addSubview(host)
        contentView = container
    }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown where event.modifierFlags.contains(.control), .rightMouseDown:
            if let view = contentView { NSMenu.popUpContextMenu(UsageBarMenu.shared.make(docked: false), with: event, for: view) }
        case .leftMouseDown:
            performDrag(with: event)
        default:
            super.sendEvent(event)
        }
    }
}

/// The mouse on the bar in Maestro's windows (and on the toolbar's free space): a drag moves the window and a right-click opens the menu, as on the floating bar. Hovering
/// still reaches the figures below (their tooltips).
struct UsageBarMouse: NSViewRepresentable {
    var hasMenu = true

    final class Catcher: NSView {
        var hasMenu = true
        override func hitTest(_ point: NSPoint) -> NSView? {
            switch NSApp.currentEvent?.type {
            case .leftMouseDown, .rightMouseDown: super.hitTest(point)
            default: nil
            }
        }
        override func menu(for event: NSEvent) -> NSMenu? { hasMenu ? UsageBarMenu.shared.make(docked: true) : nil }
        override func mouseDown(with event: NSEvent) {
            if event.modifierFlags.contains(.control), let menu = menu(for: event) { NSMenu.popUpContextMenu(menu, with: event, for: self) }
            else { window?.performDrag(with: event) }
        }
    }
    func makeNSView(context: Context) -> Catcher { Catcher() }
    func updateNSView(_ view: Catcher, context: Context) { view.hasMenu = hasMenu }
}

/// The right-click menu. Reads and writes the same defaults as the view's @AppStorage, so it updates live.
@MainActor
final class UsageBarMenu: NSObject {
    static let shared = UsageBarMenu()
    static let sections: [(title: String, key: String)] = [
        ("Account", "usageBarShowAccount"), ("This Session", "usageBarShowSession"),
        ("This Week", "usageBarShowWeek"), ("Share per Day", "usageBarShowDays"),
        ("Claude Worked / Waited", "usageBarShowActivity"), ("Tokens", "usageBarShowTokens"),
        ("Top Models and Projects", "usageBarShowTop"), ("CPU, RAM and Disk", "usageBarShowSystem"),
        ("Computers", "usageBarShowComputers"),
    ]

    /// `docked`: for the bar in a window.
    func make(docked: Bool) -> NSMenu {
        let d = UserDefaults.standard
        let vertical = !docked && d.bool(forKey: "usageBarVertical")
        let menu = NSMenu()
        menu.autoenablesItems = false
        for s in Self.sections {
            let item = NSMenuItem(title: s.title, action: #selector(toggle(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = s.key
            item.state = (d.object(forKey: s.key) as? Bool ?? true) ? .on : .off
            if s.key == "usageBarShowComputers", vertical { item.isEnabled = false }    // no room in the slim column
            if s.key == "usageBarShowDays" { item.isEnabled = d.object(forKey: "usageBarShowWeek") as? Bool ?? true }
            menu.addItem(item)
        }
        if !docked {
            menu.addItem(.separator())
            addFloatingOptions(to: menu, vertical: vertical)
        }
        menu.addItem(.separator())
        let account = NSMenuItem(title: "Account", action: nil, keyEquivalent: "")
        let accountMenu = NSMenu()
        if let i = AppModel.shared.account.info, i.loggedIn {
            let who = NSMenuItem(title: [i.email, AppModel.shared.account.planLabel].filter { !$0.isEmpty }.joined(separator: " · "),
                                 action: nil, keyEquivalent: "")
            who.isEnabled = false
            accountMenu.addItem(who)
            accountMenu.addItem(.separator())
        }
        for (title, url) in [("Billing and Subscription…", ClaudeLinks.billing), ("Usage Limits on claude.ai…", ClaudeLinks.usage)] {
            let item = NSMenuItem(title: title, action: #selector(openLink(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = url
            accountMenu.addItem(item)
        }
        let details = NSMenuItem(title: "Account Details, Sign Out, Switch Account…", action: #selector(openAccount), keyEquivalent: "")
        details.target = self
        accountMenu.addItem(details)
        account.submenu = accountMenu
        menu.addItem(account)
        if !docked {
            let open = NSMenuItem(title: "Open Maestro", action: #selector(openApp), keyEquivalent: "")
            open.target = self
            menu.addItem(open)
        }
        let hide = NSMenuItem(title: "Hide Usage Bar (⌥⌘U)", action: #selector(hideBar), keyEquivalent: "")
        hide.target = self
        menu.addItem(hide)
        return menu
    }

    /// Rows or columns and opacity: the bar in the windows has neither.
    private func addFloatingOptions(to menu: NSMenu, vertical: Bool) {
        let d = UserDefaults.standard
        let rows = NSMenuItem(title: vertical ? "Two Columns" : "Two Rows", action: #selector(toggle(_:)), keyEquivalent: "")
        rows.target = self
        let rowsKey = vertical ? "usageBarTwoColumns" : "usageBarTwoRows"
        rows.representedObject = rowsKey
        rows.state = d.bool(forKey: rowsKey) ? .on : .off
        menu.addItem(rows)
        let current = d.object(forKey: "usageBarOpacity") as? Double ?? 0.5
        let opacity = NSMenuItem(title: "Background Opacity", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for (title, value) in [("30%", 0.3), ("50%", 0.5), ("70%", 0.7), ("90%", 0.9)] {
            let item = NSMenuItem(title: title, action: #selector(setOpacity(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = value
            item.state = abs(current - value) < 0.01 ? .on : .off
            sub.addItem(item)
        }
        opacity.submenu = sub
        menu.addItem(opacity)
    }

    @objc private func toggle(_ item: NSMenuItem) {
        guard let key = item.representedObject as? String else { return }
        UserDefaults.standard.set(item.state != .on, forKey: key)
        // Your choice of rows wins over the automatic switch.
        if key == "usageBarTwoRows" { UserDefaults.standard.set(true, forKey: "usageBarRowsChosen") }
        if key == "usageBarTwoColumns" { UserDefaults.standard.set(true, forKey: "usageBarColumnsChosen") }
    }
    @objc private func setOpacity(_ item: NSMenuItem) {
        if let v = item.representedObject as? Double { UserDefaults.standard.set(v, forKey: "usageBarOpacity") }
    }
    @objc private func openLink(_ item: NSMenuItem) {
        if let url = item.representedObject as? URL { NSWorkspace.shared.open(url) }
    }
    @objc private func openAccount() {
        UserDefaults.standard.set(SettingsTab.account.rawValue, forKey: "settingsTab")
        NSApp.activate()
        NotificationCenter.default.post(name: .maestroOpenSettings, object: nil)
    }
    @objc private func openApp() { NSApp.activate() }
    @objc private func hideBar() { if UsageBarController.enabled { UsageBarController.shared.toggle() } }
}
