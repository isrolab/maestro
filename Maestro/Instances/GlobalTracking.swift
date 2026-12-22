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
    static var savedOriginal: [String: Any]? {
        guard let data = try? Data(contentsOf: AppPaths.originalStatusLine) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    private static func readSettings() -> [String: Any]? {
        guard let data = try? Data(contentsOf: settingsURL) else { return [:] }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    private static func write(_ obj: [String: Any]) throws {
        let data = try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try data.write(to: settingsURL, options: .atomic)
    }

    static func enable() throws {
        guard var obj = readSettings() else { throw err("~/.claude/settings.json isn't valid JSON; not changing it.") }
        // Backup once per change.
        let fm = FileManager.default
        if fm.fileExists(atPath: settingsURL.path) {
            let backup = settingsURL.deletingLastPathComponent().appendingPathComponent("settings.json.maestro-backup")
            try? fm.removeItem(at: backup)
            try fm.copyItem(at: settingsURL, to: backup)
        }
        if let current = obj["statusLine"] as? [String: Any],
           !isOurs(current["command"] as? String ?? "") {
            let data = try JSONSerialization.data(withJSONObject: current)
            try data.write(to: AppPaths.originalStatusLine)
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
        let backup = settingsURL.deletingLastPathComponent().appendingPathComponent("settings.json.maestro-backup")
        try? FileManager.default.removeItem(at: backup)
        try? FileManager.default.copyItem(at: settingsURL, to: backup)
        try? write(obj)
    }

    static func disable() throws {
        guard var obj = readSettings() else { throw err("~/.claude/settings.json isn't valid JSON; not changing it.") }
        if let original = savedOriginal { obj["statusLine"] = original } else { obj.removeValue(forKey: "statusLine") }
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
        guard let obj = try? JSONSerialization.jsonObject(with: (try? Data(contentsOf: settingsURL)) ?? Data()) as? [String: Any],
              obj["statusLine"] != nil else { return "" }
        return "Your current status line keeps showing (Maestro runs it after saving the data). "
    }
}
