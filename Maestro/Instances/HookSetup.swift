import Foundation

enum AppPaths {
    static let support: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Maestro", isDirectory: true)
    }()
    static let events = support.appendingPathComponent("events", isDirectory: true)
    static let hookScript = support.appendingPathComponent("maestro-hook.sh")
    static let hookSettings = support.appendingPathComponent("maestro-settings.json")
    static let statusLineScript = support.appendingPathComponent("maestro-statusline.sh")
    /// Your own status line command, if you have one, so it keeps working in Maestro instances.
    static let userStatusLine = support.appendingPathComponent("user-statusline.sh")
    /// Latest status line input from Claude Code sessions outside Maestro.
    static let globalStatus = support.appendingPathComponent("global-status.json")
    static let originalStatusLine = support.appendingPathComponent("original-statusline.json")
    /// Latest status line input of every session, one file per session id (lines changed, context, plan).
    static let sessionStatus = support.appendingPathComponent("sessions", isDirectory: true)
    static let activity = support.appendingPathComponent("activity.json")
    static let planHistory = support.appendingPathComponent("plan-history.json")
    static let savedInstances = support.appendingPathComponent("instances.json")
    static let layouts = support.appendingPathComponent("layouts.json")
    /// Claude Code's config folder: $CLAUDE_CONFIG_DIR if set (as Claude Code does), else ~/.claude.
    static let claudeHome: URL = {
        if let dir = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"], !dir.isEmpty {
            return URL(fileURLWithPath: (dir as NSString).expandingTildeInPath, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude", isDirectory: true)
    }()
    static let claudeProjects = claudeHome.appendingPathComponent("projects", isDirectory: true)
}

/// Writes the hook script and the settings file passed to every instance with
/// `claude --settings`. Your own Claude settings and hooks still apply; these
/// hooks are added on top, and only append events to a file the app reads.
enum HookSetup {
    static let events = ["SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse",
                         "Notification", "PermissionRequest", "Stop", "StopFailure", "SubagentStart", "SessionEnd"]

    /// Writes the scripts and settings. `clearEvents` only at launch: running instances keep reading their
    /// events file from an offset, so clearing it later (e.g. when "Track all sessions" changes) breaks them.
    static func install(clearEvents: Bool = false) {
        let fm = FileManager.default
        try? fm.createDirectory(at: AppPaths.events, withIntermediateDirectories: true)
        try? fm.createDirectory(at: AppPaths.sessionStatus, withIntermediateDirectories: true)
        // Clear events left by a previous run.
        if clearEvents, let old = try? fm.contentsOfDirectory(at: AppPaths.events, includingPropertiesForKeys: nil) {
            old.forEach { try? fm.removeItem(at: $0) }
        }

        let script = """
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
        while ! mkdir "$lock" 2>/dev/null; do
          i=$((i + 1)); [ "$i" -gt 100 ] && break    # a stale lock (killed hook): go on after ~2 s
          sleep 0.02
        done
        printf '%s\\n' "$line" >> "$MAESTRO_EVENTS" 2>/dev/null
        rmdir "$lock" 2>/dev/null
        exit 0

        """
        try? script.write(to: AppPaths.hookScript, atomically: true, encoding: .utf8)
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: AppPaths.hookScript.path)

        // Status line: Claude Code passes it your plan usage (rate_limits). Save the latest payload
        // next to the instance's events, then show your own status line if you have one.
        let statusScript = """
        #!/bin/sh
        input=$(cat)
        if [ -n "$MAESTRO_EVENTS" ]; then
          out="$MAESTRO_EVENTS.status"
        else
          # A Claude Code session outside Maestro (when tracking all sessions is on).
          out=\(shellQuote(AppPaths.globalStatus.path))
        fi
        printf '%s' "$input" > "$out.$$.tmp" 2>/dev/null && mv -f "$out.$$.tmp" "$out"
        sid=$(printf '%s' "$input" | sed -n 's/.*"session_id" *: *"\\([A-Za-z0-9-]*\\)".*/\\1/p' | head -n 1)
        if [ -n "$sid" ]; then
          d=\(shellQuote(AppPaths.sessionStatus.path))
          printf '%s' "$input" > "$d/$sid.json.$$" 2>/dev/null && mv -f "$d/$sid.json.$$" "$d/$sid.json"
        fi
        U=\(shellQuote(AppPaths.userStatusLine.path))
        [ -f "$U" ] && printf '%s' "$input" | /bin/sh "$U"
        exit 0

        """
        try? statusScript.write(to: AppPaths.statusLineScript, atomically: true, encoding: .utf8)
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: AppPaths.statusLineScript.path)
        installUserStatusLine()

        var hooks: [String: Any] = [:]
        for e in events {
            hooks[e] = [["hooks": [["type": "command", "command": shellQuote(AppPaths.hookScript.path), "timeout": 5]]]]
        }
        if let data = try? JSONSerialization.data(withJSONObject: [
            "hooks": hooks,
            "statusLine": ["type": "command", "command": shellQuote(AppPaths.statusLineScript.path)],
        ] as [String: Any], options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: AppPaths.hookSettings, options: .atomic)
        }
    }

    /// Copies the statusLine command from your ~/.claude settings (if any) so it is chained.
    private static func installUserStatusLine() {
        let fm = FileManager.default
        var command: String?
        for name in ["settings.local.json", "settings.json"] {
            let url = AppPaths.claudeHome.appendingPathComponent(name)
            if let obj = readJSONObject(url),
               let sl = obj["statusLine"] as? [String: Any], let c = sl["command"] as? String, !c.isEmpty,
               !GlobalTracking.isOurs(c) {
                command = c
                break
            }
        }
        // While tracking all sessions, your original status line is saved aside.
        if command == nil, let original = GlobalTracking.savedOriginal?["command"] as? String, !original.isEmpty {
            command = original
        }
        if let command {
            try? (command + "\n").write(to: AppPaths.userStatusLine, atomically: true, encoding: .utf8)
        } else {
            try? fm.removeItem(at: AppPaths.userStatusLine)
        }
    }
}
