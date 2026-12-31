import Foundation

/// The files Maestro keeps in a support folder (~/Library/Application Support/Maestro; a temporary one in tests).
struct SupportPaths: Sendable {
    let root: URL
    var events: URL { root.appendingPathComponent("events", isDirectory: true) }
    var hookScript: URL { root.appendingPathComponent("maestro-hook.sh") }
    var hookSettings: URL { root.appendingPathComponent("maestro-settings.json") }
    var statusLineScript: URL { root.appendingPathComponent("maestro-statusline.sh") }
    /// Your own status line command, if you have one, so it keeps working in Maestro instances.
    var userStatusLine: URL { root.appendingPathComponent("user-statusline.sh") }
    /// Latest status line input from Claude Code sessions outside Maestro.
    var globalStatus: URL { root.appendingPathComponent("global-status.json") }
    var originalStatusLine: URL { root.appendingPathComponent("original-statusline.json") }
    /// Latest status line input of every session, one file per session id (lines changed, context, plan).
    var sessionStatus: URL { root.appendingPathComponent("sessions", isDirectory: true) }

    var activity: URL { root.appendingPathComponent("activity.json") }
    var planHistory: URL { root.appendingPathComponent("plan-history.json") }
    var savedInstances: URL { root.appendingPathComponent("instances.json") }
    var closedProjects: URL { root.appendingPathComponent("closed-projects.json") }
    var layouts: URL { root.appendingPathComponent("layouts.json") }

    static let standard: SupportPaths = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return SupportPaths(root: base.appendingPathComponent("Maestro", isDirectory: true))
    }()
}

enum AppPaths {
    static var support: URL { SupportPaths.standard.root }
    static var events: URL { SupportPaths.standard.events }
    static var hookScript: URL { SupportPaths.standard.hookScript }
    static var hookSettings: URL { SupportPaths.standard.hookSettings }
    static var statusLineScript: URL { SupportPaths.standard.statusLineScript }
    static var userStatusLine: URL { SupportPaths.standard.userStatusLine }
    static var globalStatus: URL { SupportPaths.standard.globalStatus }
    static var originalStatusLine: URL { SupportPaths.standard.originalStatusLine }
    static var sessionStatus: URL { SupportPaths.standard.sessionStatus }
    static var activity: URL { SupportPaths.standard.activity }
    static var planHistory: URL { SupportPaths.standard.planHistory }
    static var closedProjects: URL { SupportPaths.standard.closedProjects }
    static var layouts: URL { SupportPaths.standard.layouts }
    /// Claude Code's config folder: $CLAUDE_CONFIG_DIR if set (in your login shell, as `claude` sees it, or in
    /// the app's environment), else ~/.claude.
    static var claudeHome: URL { LoginEnvironment.shared.claudeHome }
    /// Claude Code's global config file (~/.claude.json, or $CLAUDE_CONFIG_DIR/.claude.json).
    static var claudeGlobalConfig: URL { LoginEnvironment.shared.claudeGlobalConfig }
    static var claudeProjects: URL { claudeHome.appendingPathComponent("projects", isDirectory: true) }
}

/// Writes the hook script and the settings file passed to every instance with
/// `claude --settings`. Your own Claude settings and hooks still apply; these
/// hooks are added on top, and only append events to a file the app reads.
enum HookSetup {
    static let events = ["SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse",
                         "Notification", "PermissionRequest", "Stop", "StopFailure", "SubagentStart", "SessionEnd"]

    /// Writes the scripts and settings. `clearEvents` only at launch: running instances keep reading their
    /// events file from an offset, so clearing it later (e.g. when "Track all sessions" changes) breaks them.
    /// `claudeHome`: where your own status line is read from.
    static func install(clearEvents: Bool = false, paths: SupportPaths = .standard, claudeHome: URL = AppPaths.claudeHome) {
        let fm = FileManager.default
        for dir in [paths.events, paths.sessionStatus] {
            do { try fm.createDirectory(at: dir, withIntermediateDirectories: true) }
            catch { Log.files.error("Can't create \(dir.path, privacy: .public): \(error.localizedDescription, privacy: .public)") }
        }
        // Clear events left by a previous run.
        if clearEvents, let old = try? fm.contentsOfDirectory(at: paths.events, includingPropertiesForKeys: nil) {
            old.forEach { try? fm.removeItem(at: $0) }
        }
        writeScript(hookScript(), to: paths.hookScript)
        writeScript(statusLineScript(paths: paths), to: paths.statusLineScript)
        installUserStatusLine(paths: paths, claudeHome: claudeHome)
        do { try settingsJSON(paths: paths).writeAtomically(to: paths.hookSettings) }
        catch { Log.files.error("Can't write the hook settings: \(error.localizedDescription, privacy: .public)") }
    }

    private static func writeScript(_ text: String, to url: URL) {
        do { try Data(text.utf8).writeAtomically(to: url, permissions: 0o755, keepExisting: false) }
        catch { Log.files.error("Can't write \(url.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)") }
    }

    /// The hook every instance runs: appends the event (stdin) as one line to $MAESTRO_EVENTS.
    static func hookScript() -> String {
        """
        #!/bin/sh
        # Maestro: report a Claude Code hook event to the app. Never blocks Claude.
        [ -n "$MAESTRO_EVENTS" ] || { cat >/dev/null; exit 0; }
        # One line per event. The tool's output (tool_response: file contents, command output…) is dropped: the
        # app only reads the event name, session id, tool name and input, and notification text. Inside JSON
        # strings quotes are escaped, so `,"tool_response":` only matches the key itself (written after tool_input).
        line=$(tr -d '\\n' | sed 's/,"tool_response":.*$/}/')
        [ -n "$line" ] || exit 0
        # Parallel hooks of one instance append to the same file: one at a time, so lines never interleave.
        lock="$MAESTRO_EVENTS.lock"
        i=0
        got=0
        while :; do
          if mkdir "$lock" 2>/dev/null; then got=1; break; fi
          i=$((i + 1))
          if [ "$i" -gt 100 ]; then
            # ~2 s. A lock older than 10 s was left by a killed hook (hooks time out after 5 s): take it over.
            # A younger one belongs to a hook still writing: write anyway, but leave its lock to it.
            if [ -n "$(find "$lock" -maxdepth 0 -mtime +10s 2>/dev/null)" ] && rmdir "$lock" 2>/dev/null \\
               && mkdir "$lock" 2>/dev/null; then got=1; fi
            break
          fi
          sleep 0.02
        done
        printf '%s\\n' "$line" >> "$MAESTRO_EVENTS" 2>/dev/null
        [ "$got" = 1 ] && rmdir "$lock" 2>/dev/null
        exit 0

        """
    }

    /// Status line: Claude Code passes it your plan usage (rate_limits). Saves the latest payload next to the
    /// instance's events (or to `globalStatus` for a session outside Maestro) and per session id, then runs your
    /// own status line if you have one.
    static func statusLineScript(paths: SupportPaths) -> String {
        """
        #!/bin/sh
        input=$(cat)
        if [ -n "$MAESTRO_EVENTS" ]; then
          out="$MAESTRO_EVENTS.status"
        else
          # A Claude Code session outside Maestro (when tracking all sessions is on).
          out=\(shellQuote(paths.globalStatus.path))
        fi
        printf '%s' "$input" > "$out.$$.tmp" 2>/dev/null && mv -f "$out.$$.tmp" "$out"
        # Only letters, digits and dashes: the id becomes a file name.
        sid=$(printf '%s' "$input" | sed -n 's/.*"session_id" *: *"\\([A-Za-z0-9-]*\\)".*/\\1/p' | head -n 1)
        if [ -n "$sid" ]; then
          d=\(shellQuote(paths.sessionStatus.path))
          printf '%s' "$input" > "$d/$sid.json.$$" 2>/dev/null && mv -f "$d/$sid.json.$$" "$d/$sid.json"
        fi
        U=\(shellQuote(paths.userStatusLine.path))
        [ -f "$U" ] && printf '%s' "$input" | /bin/sh "$U"
        exit 0

        """
    }

    /// The settings passed with `claude --settings`: every hook event runs the hook script; the status line.
    static func settingsJSON(paths: SupportPaths) throws -> Data {
        var hooks: [String: Any] = [:]
        for e in events {
            hooks[e] = [["hooks": [["type": "command", "command": shellQuote(paths.hookScript.path), "timeout": 5]]]]
        }
        return try JSONSerialization.data(withJSONObject: [
            "hooks": hooks,
            "statusLine": ["type": "command", "command": shellQuote(paths.statusLineScript.path)],
        ] as [String: Any], options: [.prettyPrinted, .sortedKeys])
    }

    /// Copies the statusLine command from your Claude settings (if any) so it is chained.
    private static func installUserStatusLine(paths: SupportPaths, claudeHome: URL) {
        let tracking = GlobalTracking(claudeHome: claudeHome, paths: paths)
        var command: String?
        for name in ["settings.local.json", "settings.json"] {
            let url = claudeHome.appendingPathComponent(name)
            if let obj = readJSONObject(url),
               let sl = obj["statusLine"] as? [String: Any], let c = sl["command"] as? String, !c.isEmpty,
               !tracking.isOurs(c) {
                command = c
                break
            }
        }
        // While tracking all sessions, your original status line is saved aside.
        if command == nil, let original = tracking.savedOriginal?["command"] as? String, !original.isEmpty {
            command = original
        }
        if let command {
            do { try Data((command + "\n").utf8).writeAtomically(to: paths.userStatusLine) }
            catch { Log.files.error("Can't copy your status line: \(error.localizedDescription, privacy: .public)") }
        } else {
            try? FileManager.default.removeItem(at: paths.userStatusLine)
        }
    }
}
