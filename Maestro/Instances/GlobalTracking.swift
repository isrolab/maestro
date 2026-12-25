import AppKit

/// Optional: track plan usage from *every* Claude Code session, not only Maestro's instances,
/// by setting Maestro's status line in ~/.claude/settings.json. Your previous status line is
/// saved and still runs (chained); turning tracking off puts it back.
enum GlobalTracking {
    static var settingsURL: URL { AppPaths.claudeHome.appendingPathComponent("settings.json") }

    static var isEnabled: Bool {
        guard let obj = readSettings(), let sl = obj["statusLine"] as? [String: Any],
              let c = sl["command"] as? String else { return false }
        return isOurs(c)
    }

    /// A status line command that runs a script from the app's support folder.
    static func isOurs(_ command: String) -> Bool {
        command.contains(AppPaths.support.path)
    }

    /// The statusLine you had before enabling, if any.
    static var savedOriginal: [String: Any]? { readJSONObject(AppPaths.originalStatusLine) }

    /// The file actually written: settings.json may be a symlink (e.g. into a dotfiles repository), and an atomic
    /// write to the link itself would replace it with a plain file.
    private static var targetURL: URL { settingsURL.resolvingSymlinksInPath() }
    private static var backupURL: URL { settingsURL.deletingLastPathComponent().appendingPathComponent("settings.json.maestro-backup") }
    /// The settings as they were the first time Maestro changed them; never overwritten.
    private static var firstBackupURL: URL { settingsURL.deletingLastPathComponent().appendingPathComponent("settings.json.maestro-backup.orig") }

    /// [:] when the file doesn't exist; nil when it isn't a JSON object (then it is never changed).
    private static func readSettings() -> [String: Any]? {
        guard let data = try? Data(contentsOf: targetURL) else { return [:] }
        return readJSONObject(data)
    }

    /// Copies the current settings to the rolling backup (and, the first time, to the one that is kept).
    private static func backUp() throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: targetURL.path) else { return }
        if !fm.fileExists(atPath: firstBackupURL.path) { try fm.copyItem(at: targetURL, to: firstBackupURL) }
        try? fm.removeItem(at: backupURL)
        try fm.copyItem(at: targetURL, to: backupURL)
    }

    /// Writes atomically to the symlink's target, keeping the file's permissions.
    private static func write(_ obj: [String: Any]) throws {
        let data = try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try data.writeAtomically(to: targetURL, permissions: 0o600)
    }

    static func enable() throws {
        guard var obj = readSettings() else { throw err("~/.claude/settings.json isn't valid JSON; not changing it.") }
        try backUp()
        if let current = obj["statusLine"] as? [String: Any],
           !isOurs(current["command"] as? String ?? "") {
            let data = try JSONSerialization.data(withJSONObject: current)
            try FileManager.default.createDirectory(at: AppPaths.support, withIntermediateDirectories: true)
            try data.write(to: AppPaths.originalStatusLine, options: .atomic)
        }
        obj["statusLine"] = ["type": "command", "command": shellQuote(AppPaths.statusLineScript.path)]
        try write(obj)
        HookSetup.install()
    }

    /// The status line script's path changed: point the tracked status line at the current one.
    static func repointIfChanged() {
        guard isEnabled, var obj = readSettings(), var sl = obj["statusLine"] as? [String: Any] else { return }
        let wanted = shellQuote(AppPaths.statusLineScript.path)
        guard sl["command"] as? String != wanted else { return }
        sl["command"] = wanted
        obj["statusLine"] = sl
        guard (try? backUp()) != nil else { return }
        try? write(obj)
    }

    static func disable() throws {
        guard var obj = readSettings() else { throw err("~/.claude/settings.json isn't valid JSON; not changing it.") }
        if let original = savedOriginal {
            obj["statusLine"] = original
        } else if let c = (obj["statusLine"] as? [String: Any])?["command"] as? String, isOurs(c) {
            // Ours, and you had none before: remove it.
            obj.removeValue(forKey: "statusLine")
        } else {
            // Not ours (you changed it since) and nothing saved: leave your status line alone.
            NSLog("Maestro: tracking off; the statusLine in settings.json isn't Maestro's, left unchanged")
            try? FileManager.default.removeItem(at: AppPaths.originalStatusLine)
            HookSetup.install()
            return
        }
        try backUp()
        try write(obj)
        try? FileManager.default.removeItem(at: AppPaths.originalStatusLine)
        HookSetup.install()
    }

    private static func err(_ msg: String) -> NSError {
        NSError(domain: "Maestro", code: 1, userInfo: [NSLocalizedDescriptionKey: msg])
    }

    /// Asks, then enables or disables. Returns the new state.
    @MainActor @discardableResult
    static func toggleWithConfirmation() -> Bool {
        let enabling = !isEnabled
        let alert = NSAlert()
        if enabling {
            alert.messageText = "Track plan usage from all your Claude Code sessions?"
            alert.informativeText = """
            Maestro will set its status line in ~/.claude/settings.json (a backup is saved as settings.json.maestro-backup). \
            Every Claude Code session — in Maestro or in your other terminals — then reports your session and weekly usage after each reply. \
            \(savedOriginalNote())You can turn this off here at any time; your previous setting is restored.
            """
            alert.addButton(withTitle: "Track All Sessions")
        } else {
            alert.messageText = "Stop tracking your other Claude Code sessions?"
            alert.informativeText = "Your previous status line setting is restored in ~/.claude/settings.json. Maestro's own instances keep reporting."
            alert.addButton(withTitle: "Stop Tracking")
        }
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return isEnabled }
        do {
            try enabling ? enable() : disable()
        } catch {
            NSAlert(error: error).runModal()
        }
        return isEnabled
    }

    private static func savedOriginalNote() -> String {
        guard let obj = readSettings(), obj["statusLine"] != nil else { return "" }
        return "Your current status line keeps showing (Maestro runs it after saving the data). "
    }
}
