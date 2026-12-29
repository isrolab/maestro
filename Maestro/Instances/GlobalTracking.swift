import AppKit

/// Optional: track plan usage from *every* Claude Code session, not only Maestro's instances,
/// by setting Maestro's status line in ~/.claude/settings.json. Your previous status line is
/// saved and still runs (chained); turning tracking off puts it back.
/// An instance works on one Claude config folder and one support folder (temporary ones in tests); the static
/// API uses the app's (`standard`).
struct GlobalTracking {
    /// Claude Code's config folder (where settings.json is).
    let claudeHome: URL
    let paths: SupportPaths

    static var standard: GlobalTracking { GlobalTracking(claudeHome: AppPaths.claudeHome, paths: .standard) }
    static var isEnabled: Bool { standard.isEnabled }
    static func isOurs(_ command: String) -> Bool { standard.isOurs(command) }
    static var savedOriginal: [String: Any]? { standard.savedOriginal }
    static func repointIfChanged() { standard.repointIfChanged() }

    var settingsURL: URL { claudeHome.appendingPathComponent("settings.json") }

    var isEnabled: Bool {
        guard let obj = readSettings(), let sl = obj["statusLine"] as? [String: Any],
              let c = sl["command"] as? String else { return false }
        return isOurs(c)
    }

    /// A status line command that runs a script from the app's support folder.
    func isOurs(_ command: String) -> Bool {
        command.contains(paths.root.path)
    }

    /// The statusLine you had before enabling, if any.
    var savedOriginal: [String: Any]? { readJSONObject(paths.originalStatusLine) }

    /// The file actually written: settings.json may be a symlink (e.g. into a dotfiles repository), and an atomic
    /// write to the link itself would replace it with a plain file.
    private var targetURL: URL { settingsURL.resolvingSymlinksInPath() }
    var backupURL: URL { claudeHome.appendingPathComponent("settings.json.maestro-backup") }
    /// The settings as they were the first time Maestro changed them; never overwritten.
    var firstBackupURL: URL { claudeHome.appendingPathComponent("settings.json.maestro-backup.orig") }

    /// [:] when the file doesn't exist; nil when it isn't a JSON object (then it is never changed).
    private func readSettings() -> [String: Any]? {
        guard let data = try? Data(contentsOf: targetURL) else { return [:] }
        return readJSONObject(data)
    }

    /// Copies the current settings to the rolling backup (and, the first time, to the one that is kept).
    private func backUp() throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: targetURL.path) else { return }
        if !fm.fileExists(atPath: firstBackupURL.path) { try fm.copyItem(at: targetURL, to: firstBackupURL) }
        try? fm.removeItem(at: backupURL)
        try fm.copyItem(at: targetURL, to: backupURL)
    }

    /// Writes atomically to the symlink's target, keeping the file's permissions.
    private func write(_ obj: [String: Any]) throws {
        let data = try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try data.writeAtomically(to: targetURL, permissions: 0o600)
    }

    private func reinstallHooks() { HookSetup.install(paths: paths, claudeHome: claudeHome) }

    func enable() throws {
        guard var obj = readSettings() else { throw Self.invalidJSON }
        try backUp()
        if let current = obj["statusLine"] as? [String: Any] {
            if !isOurs(current["command"] as? String ?? "") {
                let data = try JSONSerialization.data(withJSONObject: current)
                try FileManager.default.createDirectory(at: paths.root, withIntermediateDirectories: true)
                try data.writeAtomically(to: paths.originalStatusLine)
            }
        } else {
            // You have no status line: an original saved earlier (since removed by hand) must not come back.
            try? FileManager.default.removeItem(at: paths.originalStatusLine)
        }
        obj["statusLine"] = ["type": "command", "command": shellQuote(paths.statusLineScript.path)]
        try write(obj)
        reinstallHooks()
    }

    /// The status line script's path changed: point the tracked status line at the current one.
    func repointIfChanged() {
        guard isEnabled, var obj = readSettings(), var sl = obj["statusLine"] as? [String: Any] else { return }
        let wanted = shellQuote(paths.statusLineScript.path)
        guard sl["command"] as? String != wanted else { return }
        sl["command"] = wanted
        obj["statusLine"] = sl
        do {
            try backUp()
            try write(obj)
        } catch {
            Log.files.error("Can't repoint the tracked status line: \(error.localizedDescription, privacy: .public)")
        }
    }

    func disable() throws {
        guard var obj = readSettings() else { throw Self.invalidJSON }
        let current = (obj["statusLine"] as? [String: Any])?["command"] as? String
        guard let current, isOurs(current) else {
            // Not ours (you changed it since): leave your status line alone.
            Log.files.notice("Tracking off; the statusLine in settings.json isn't Maestro's, left unchanged")
            try? FileManager.default.removeItem(at: paths.originalStatusLine)
            reinstallHooks()
            return
        }
        if let original = savedOriginal { obj["statusLine"] = original }
        else { obj.removeValue(forKey: "statusLine") }      // ours, and you had none before
        try backUp()
        try write(obj)
        try? FileManager.default.removeItem(at: paths.originalStatusLine)
        reinstallHooks()
    }

    private static var invalidJSON: NSError {
        NSError(domain: "Maestro", code: 1,
                userInfo: [NSLocalizedDescriptionKey: "~/.claude/settings.json isn't valid JSON; not changing it."])
    }

    /// Asks, then enables or disables. Returns the new state.
    @MainActor @discardableResult
    static func toggleWithConfirmation() -> Bool {
        let tracking = standard
        let enabling = !tracking.isEnabled
        let alert = NSAlert()
        if enabling {
            alert.messageText = "Track plan usage from all your Claude Code sessions?"
            alert.informativeText = """
            Maestro will set its status line in ~/.claude/settings.json (a backup is saved as settings.json.maestro-backup). \
            Every Claude Code session — in Maestro or in your other terminals — then reports your session and weekly usage after each reply. \
            \(tracking.savedOriginalNote())You can turn this off here at any time; your previous setting is restored.
            """
            alert.addButton(withTitle: "Track All Sessions")
        } else {
            alert.messageText = "Stop tracking your other Claude Code sessions?"
            alert.informativeText = "Your previous status line setting is restored in ~/.claude/settings.json. Maestro's own instances keep reporting."
            alert.addButton(withTitle: "Stop Tracking")
        }
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return tracking.isEnabled }
        do {
            try enabling ? tracking.enable() : tracking.disable()
        } catch {
            NSAlert(error: error).runModal()
        }
        return tracking.isEnabled
    }

    private func savedOriginalNote() -> String {
        guard let obj = readSettings(), obj["statusLine"] != nil else { return "" }
        return "Your current status line keeps showing (Maestro runs it after saving the data). "
    }
}
