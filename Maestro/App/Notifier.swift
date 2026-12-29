import AppKit
import UserNotifications

/// Posts the app's notifications (a turn finished, a session ended, a shared file, Claude stopped / works again),
/// when they are on in Settings.
@MainActor
final class Notifier {
    /// Whether notifications are on (Settings › Notifications); replaced in tests.
    private let isOn: () -> Bool

    init(isOn: @escaping () -> Bool = { UserDefaults.standard.object(forKey: "notifications") as? Bool ?? true }) {
        self.isOn = isOn
    }

    func requestAuthorization() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    /// `instance`: clicking the notification shows that instance.
    func notify(title: String, body: String, instance: UUID?) {
        guard isOn() else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        if let instance { content.userInfo = ["instance": instance.uuidString] }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    /// A turn finished or Claude asks for something: not when you are looking at that instance.
    func notifyTurnFinished(_ inst: ClaudeInstance, message: String?) {
        guard isOn() else { return }
        guard !(NSApp.isActive && inst.terminal.isFocused) else { return }
        notify(title: inst.name, body: message ?? "Finished — waiting for you", instance: inst.id)
        if !NSApp.isActive { NSApp.requestUserAttention(.informationalRequest) }
    }
}
