import SwiftUI
import AppKit

/// The usage bar's window: `UsageBarController` (show, hide, size), the floating `UsageBarPanel` and its
/// right-click menu. The content is `UsageBarView` (UsageBar.swift).
@MainActor
final class UsageBarController {
    static let shared = UsageBarController()
    private var panel: NSPanel?
    private var fitTimer: Timer?
    private var defaultsObserver: NSObjectProtocol?
    private static let frameName = "UsageBar"

    /// On by default; remembered across launches.
    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "usageBarVisible") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "usageBarVisible") }
    }

    var isVisible: Bool { panel?.isVisible == true }

    func restore() {
        // "Plan Usage" used to be one switch for both the session and the week.
        let d = UserDefaults.standard
        if let plan = d.object(forKey: "usageBarShowPlan") as? Bool {
            if d.object(forKey: "usageBarShowSession") == nil { d.set(plan, forKey: "usageBarShowSession") }
            if d.object(forKey: "usageBarShowWeek") == nil { d.set(plan, forKey: "usageBarShowWeek") }
            d.removeObject(forKey: "usageBarShowPlan")
        }
        if Self.enabled { show() }
    }
    func toggle() { isVisible ? hide() : show() }

    func show() {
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
        Self.enabled = true
    }

    func hide() {
        panel?.orderOut(nil)
        fitTimer?.invalidate()
        fitTimer = nil
        if let defaultsObserver { NotificationCenter.default.removeObserver(defaultsObserver) }
        defaultsObserver = nil
        Self.enabled = false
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
        // Only report the ideal size (intrinsicContentSize); never let the hosting view resize the window.
        host.sizingOptions = [.intrinsicContentSize]
        p.contentView = host
        let size = host.intrinsicContentSize
        if !p.setFrameUsingName(Self.frameName), let screen = NSScreen.main {
            // First time: centred at the top of the main screen, under the menu bar.
            let v = screen.visibleFrame
            p.setFrame(NSRect(x: v.midX - size.width / 2, y: v.maxY - size.height - 8,
                              width: size.width, height: size.height), display: false)
        }
        p.setFrameAutosaveName(Self.frameName)
        return p
    }

    /// Resizes the panel to the content, keeping its top-left corner in place.
    func refit() {
        guard let content = panel?.contentView else { return }
        content.invalidateIntrinsicContentSize()
        content.layoutSubtreeIfNeeded()
        fit(content.intrinsicContentSize)
    }

    private func fit(_ size: CGSize) {
        guard let panel, panel.isVisible, size.width > 1, size.height > 1 else { return }
        let screen = (panel.screen ?? NSScreen.main)?.visibleFrame
        let d = UserDefaults.standard
        if let screen, size.width > screen.width - 16, !d.bool(forKey: "usageBarTwoRows"),
           !d.bool(forKey: "usageBarRowsChosen") {
            d.set(true, forKey: "usageBarTwoRows")   // too wide for this screen: the view re-lays out in two rows
            return
        }
        let f = panel.frame
        guard abs(f.width - size.width) > 0.5 || abs(f.height - size.height) > 0.5 else { return }
        var x = f.minX
        if let screen { x = min(max(x, screen.minX), max(screen.minX, screen.maxX - size.width)) }
        panel.setFrame(NSRect(x: x, y: f.maxY - size.height, width: size.width, height: size.height), display: true)
    }
}

/// Never takes focus from the app you're working in; a left drag anywhere moves it.
final class UsageBarPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown where event.modifierFlags.contains(.control), .rightMouseDown:
            if let view = contentView { NSMenu.popUpContextMenu(UsageBarMenu.shared.make(), with: event, for: view) }
        case .leftMouseDown:
            performDrag(with: event)
        default:
            super.sendEvent(event)
        }
    }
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

    func make() -> NSMenu {
        let d = UserDefaults.standard
        let menu = NSMenu()
        menu.autoenablesItems = false
        for s in Self.sections {
            let item = NSMenuItem(title: s.title, action: #selector(toggle(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = s.key
            item.state = (d.object(forKey: s.key) as? Bool ?? true) ? .on : .off
            if s.key == "usageBarShowDays" { item.isEnabled = d.object(forKey: "usageBarShowWeek") as? Bool ?? true }
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let rows = NSMenuItem(title: "Two Rows", action: #selector(toggle(_:)), keyEquivalent: "")
        rows.target = self
        rows.representedObject = "usageBarTwoRows"
        rows.state = d.bool(forKey: "usageBarTwoRows") ? .on : .off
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
        for (title, url) in [("Billing and Subscription…", AccountLinks.billing), ("Usage Limits on claude.ai…", AccountLinks.usage)] {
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
        let open = NSMenuItem(title: "Open Maestro", action: #selector(openApp), keyEquivalent: "")
        open.target = self
        menu.addItem(open)
        let hide = NSMenuItem(title: "Hide Usage Bar (⌥⌘U)", action: #selector(hideBar), keyEquivalent: "")
        hide.target = self
        menu.addItem(hide)
        return menu
    }

    @objc private func toggle(_ item: NSMenuItem) {
        guard let key = item.representedObject as? String else { return }
        UserDefaults.standard.set(item.state != .on, forKey: key)
        // Your choice of rows wins over the automatic switch.
        if key == "usageBarTwoRows" { UserDefaults.standard.set(true, forKey: "usageBarRowsChosen") }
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
    @objc private func hideBar() { UsageBarController.shared.hide() }
}
