import AppKit

/// What `AppModel` touches outside itself: settings, files, Claude, questions to you. The app uses the defaults; tests give
/// it a folder of their own, settings in memory and terminals that start nothing.
@MainActor struct AppWorld {
    var defaults: UserDefaults = .standard
    var paths: SupportPaths = .standard
    /// Terminals run `claude`.
    var startsClaude = true
    /// Whether Claude Code saved this conversation (it does after the first message): else it can't be resumed.
    var conversationExists: @MainActor (String) -> Bool = { UsageStore.transcriptExists(sessionID: $0) }
    /// Asks; true for the alert's first button.
    var confirm: @MainActor (NSAlert) -> Bool = { $0.runModal() == .alertFirstButtonReturn }
    var notifier = Notifier()
}
