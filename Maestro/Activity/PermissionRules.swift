import AppKit

/// Turns a permission request into an allow-list rule, and adds rules to a project's
/// `.claude/settings.local.json` (your personal settings for that project, not committed).
enum PermissionRules {
    /// Commands where the second word matters (`git push` vs `git status`).
    private static let twoWordCommands: Set<String> = [
        "git", "npm", "npx", "pnpm", "yarn", "bun", "swift", "xcodebuild", "xcrun", "docker", "cargo", "go",
        "python", "python3", "pip", "pip3", "make", "kubectl", "brew", "gh", "uv", "poetry", "dotnet", "gradle", "mvn",
    ]

    /// (detail shown to you, rule)
    static func describe(tool: String, input: [String: Any]?) -> (String, String) {
        switch tool {
        case "Bash":
            let cmd = (input?["command"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            // "cd sub && npm test": the rule is for the command that runs, not for the cd before it.
            let segments = cmd.components(separatedBy: "&&").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            let main = segments.first { !$0.hasPrefix("cd ") && $0 != "cd" } ?? cmd
            let words = main.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init)
                .drop { $0.contains("=") && !$0.hasPrefix("-") }     // skip FOO=bar prefixes
            guard let first = words.first else { return (cmd, "Bash") }
            var prefix = first
            if twoWordCommands.contains(first), words.count > 1, !words.dropFirst().first!.hasPrefix("-") {
                prefix += " " + words.dropFirst().first!
            }
            return (String(cmd.prefix(200)), "Bash(\(prefix):*)")
        case "WebFetch":
            let url = input?["url"] as? String ?? ""
            if let host = URL(string: url)?.host { return (url, "WebFetch(domain:\(host))") }
            return (url, "WebFetch")
        case "Edit", "Write", "MultiEdit", "NotebookEdit", "Read":
            let f = input?["file_path"] as? String ?? input?["notebook_path"] as? String ?? ""
            return (f, tool)
        default:
            let d = input.flatMap { try? JSONSerialization.data(withJSONObject: $0) }.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            return (String(d.prefix(200)), tool)
        }
    }

    static func settingsURL(project: String) -> URL {
        URL(fileURLWithPath: project).appendingPathComponent(".claude/settings.local.json")
    }

    static func isAllowed(_ rule: String, project: String) -> Bool {
        guard let data = try? Data(contentsOf: settingsURL(project: project)),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let allow = (obj["permissions"] as? [String: Any])?["allow"] as? [String] else { return false }
        return allow.contains(rule)
    }

    /// Asks, then adds the rule. Returns true if added.
    @MainActor
    static func allowWithConfirmation(_ rule: String, project: String) -> Bool {
        let url = settingsURL(project: project)
        let alert = NSAlert()
        alert.messageText = "Always allow \(rule) in \((project as NSString).lastPathComponent)?"
        alert.informativeText = """
        Claude Code will stop asking before this in the project. The rule is added to \
        .claude/settings.local.json (your personal settings for this project, normally not committed). \
        Instances already running pick it up on their next request. You can remove it there or with /permissions.
        """
        alert.addButton(withTitle: "Always Allow")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return false }
        do {
            var obj: [String: Any] = [:]
            if let data = try? Data(contentsOf: url) {
                guard let o = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    throw NSError(domain: "Maestro", code: 2, userInfo: [NSLocalizedDescriptionKey: "\(url.path) isn't a JSON object; not changing it."])
                }
                obj = o
            }
            var perms = obj["permissions"] as? [String: Any] ?? [:]
            var allow = perms["allow"] as? [String] ?? []
            if !allow.contains(rule) { allow.append(rule) }
            perms["allow"] = allow
            obj["permissions"] = perms
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            NSAlert(error: error).runModal()
            return false
        }
    }
}
