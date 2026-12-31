import AppKit

/// Turns a permission request into an allow-list rule, and adds rules to a project's
/// `.claude/settings.local.json` (your personal settings for that project, not committed).
enum PermissionRules {
    /// Commands where the second word matters (`git push` vs `git status`).
    private static let twoWordCommands: Set<String> = [
        "git", "npm", "npx", "pnpm", "yarn", "bun", "swift", "xcodebuild", "xcrun", "docker", "cargo", "go",
        "python", "python3", "pip", "pip3", "make", "kubectl", "brew", "gh", "uv", "poetry", "dotnet", "gradle", "mvn",
        "terraform", "tofu", "pulumi", "helm", "bundle", "gem", "rake", "rails", "composer", "pod", "flutter", "dart", "mix", "sbt",
        "bazel", "nx", "turbo", "just", "task", "rye", "hatch", "pipenv", "conda", "podman", "vagrant", "heroku", "vercel", "netlify",
        "wrangler", "firebase", "supabase", "fly", "flyctl", "cdk", "svn", "hg", "jj", "port", "rustup", "wp", "pixi", "tuist", "fastlane",
    ]

    /// Programs that run other programs or code: a prefix rule for them (`Bash(sh:*)`, `Bash(env:*)`) would allow
    /// anything, so their rule is the exact command.
    static let interpreters: Set<String> = [
        "sh", "bash", "zsh", "fish", "dash", "ksh", "env", "xargs", "sudo", "doas", "su", "python", "python3", "node", "deno",
        "bun", "ruby", "perl", "php", "osascript", "eval", "exec", "nohup", "time", "watch", "ssh", "command", "nice",
        "timeout", "find", "awk", "npx", "pnpx", "bunx", "uvx", "source", ".", "builtin", "caffeinate", "arch",
        "sandbox-exec", "open", "script", "tmux", "screen", "expect", "parallel", "stdbuf", "ionice", "chroot",
        "runuser", "flock", "unbuffer", "lldb", "gdb",
        "csh", "tcsh", "pwsh", "busybox", "tsx", "ts-node", "lua", "luajit", "rscript", "julia", "java", "groovy", "scala", "elixir", "iex",
        "erl", "ghci", "runghc", "tclsh", "pipx", "gawk", "mawk", "nawk", "gtimeout", "setsid", "entr", "direnv", "dotenv", "mise", "asdf",
        "nix", "nix-shell", "sqlite", "psql", "mysql", "vim", "vi", "nvim", "emacs", "ed", "ex", "trap", "sed", "tar", "rsync",
    ]

    /// Programs that destroy, send or reach far with a word more (`rm:*` allows `rm -rf ~`): the rule is the exact command.
    static let farReaching: Set<String> = [
        "rm", "rmdir", "unlink", "shred", "srm", "trash", "mv", "cp", "ln", "dd", "tee", "truncate", "install", "chmod", "chown", "chgrp", "chflags",
        "xattr", "kill", "killall", "pkill", "curl", "wget", "nc", "ncat", "netcat", "socat", "telnet", "ftp", "sftp", "scp", "launchctl",
        "crontab", "at", "defaults", "security", "diskutil", "hdiutil", "tmutil", "dscl", "networksetup", "systemsetup", "pmset",
        "shutdown", "reboot", "halt", "mkfs", "mount", "umount", "aws", "gcloud", "gsutil", "az", "doctl", "redis-cli", "mongosh",
    ]

    /// Second words that run arbitrary code (`npm exec`, `uv run`, `docker run`): the rule is the exact command.
    static let runSubcommands: Set<String> = ["run", "exec", "dlx", "x", "eval", "shell", "debug", "console", "runner"]

    /// Second words that destroy or publish (`terraform destroy`, `kubectl delete`), or that reach any command through an
    /// option or a setting (`git config`, `git rebase --exec`): the exact command too.
    static let farReachingSubcommands: Set<String> = [
        "apply", "destroy", "delete", "rm", "remove", "uninstall", "prune", "purge", "publish", "deploy", "release", "clean", "reset",
        "config", "rebase", "bisect", "submodule", "filter-branch", "api", "ssh", "alias",
    ]

    /// "python3.12" → "python", "ruby-3.2" → "ruby": the version says nothing about what it can do.
    static func withoutVersion(_ program: String) -> String {
        let name = program.lowercased()
        let end = name.lastIndex { !($0.isNumber || $0 == "." || $0 == "-") }
        return end.map { String(name[...$0]) } ?? name
    }

    private static func isIn(_ set: Set<String>, _ program: String) -> Bool {
        set.contains(program.lowercased()) || set.contains(withoutVersion(program))
    }
    /// Shell syntax that chains, pipes, backgrounds, substitutes or redirects: the rule is then the exact command.
    static func hasShellOperators(_ cmd: String) -> Bool {
        if cmd.contains("\n") || cmd.contains("`") || cmd.contains("$(") || cmd.contains("<(") || cmd.contains(">(") { return true }
        // `&&` is handled (the cd before it is dropped); any other `&`, `|`, `;`, `<` or `>` is not.
        let rest = cmd.replacingOccurrences(of: "&&", with: "")
        return rest.contains { ";|&<>".contains($0) }
    }

    /// Whether Maestro may offer to add this rule. Claude Code reads a `*` anywhere in a rule as "any text" and has no
    /// way to escape it, so the "exact" rule of a command with a `*` (`python3 -c "print(2*3)"`) would allow others.
    /// Only the `*` Maestro writes itself is fine: the end of a prefix rule (`:*`) and the whole project (`/**`).
    static func canOffer(_ rule: String) -> Bool {
        guard let open = rule.firstIndex(of: "("), rule.hasSuffix(")") else { return false }
        let tool = String(rule[..<open]), body = String(rule[rule.index(after: open)...].dropLast())
        guard !tool.isEmpty, !body.isEmpty else { return false }
        if tool != "Bash" { return body == "/**" || !body.contains("*") }
        guard body.contains("*") else { return true }
        // A command that itself ends in ":*" looks like a prefix rule: it is one only if its start gives that rule.
        guard body.hasSuffix(":*") else { return false }
        let prefix = String(body.dropLast(2))
        return !prefix.contains("*") && describe(tool: "Bash", input: ["command": prefix]).1 == rule
    }

    /// (detail shown to you, rule). `project`: the instance's folder; file rules are limited to it.
    static func describe(tool: String, input: [String: Any]?, project: String? = nil) -> (String, String) {
        switch tool {
        case "Bash":
            let cmd = (input?["command"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            // Never offer a rule for every command.
            guard !cmd.isEmpty else { return ("", "") }
            let exact = (String(cmd.prefix(200)), "Bash(\(cmd))")
            if hasShellOperators(cmd) { return exact }
            // "cd sub && npm test": the rule is for the command that runs, not for the cd before it.
            let segments = cmd.components(separatedBy: "&&").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            let mains = segments.filter { !$0.hasPrefix("cd ") && $0 != "cd" && !$0.isEmpty }
            // Several commands chained: one prefix rule wouldn't cover them all.
            guard mains.count == 1, let main = mains.first else { return exact }
            let words = main.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
                .drop { $0.contains("=") && !$0.hasPrefix("-") }     // skip FOO=bar prefixes
            guard let first = words.first else { return exact }
            let program = (first as NSString).lastPathComponent
            // Quotes or backslashes in the program name ('bash', \sh) hide what really runs.
            if isIn(interpreters, program) || isIn(farReaching, program) || first.contains(where: { "$'\"\\".contains($0) }) { return exact }
            var prefix = first
            if isIn(twoWordCommands, program) {
                // No second word, or a flag there (`git -c x=y fetch`, `npm --prefix p install`): a prefix rule
                // would cover every subcommand.
                guard words.count > 1, let second = words.dropFirst().first, !second.hasPrefix("-"),
                      !runSubcommands.contains(second), !farReachingSubcommands.contains(second) else { return exact }
                prefix += " " + second
            }
            return (String(cmd.prefix(200)), "Bash(\(prefix):*)")
        case "WebFetch":
            let url = input?["url"] as? String ?? ""
            if let host = URL(string: url)?.host { return (url, "WebFetch(domain:\(host))") }
            return (url, "WebFetch")
        case "Edit", "Write", "MultiEdit", "NotebookEdit", "Read":
            let f = input?["file_path"] as? String ?? input?["notebook_path"] as? String ?? ""
            if f.isEmpty { return ("", "") }
            // Edit rules cover every tool that changes files. `/…` is relative to the project (where its
            // settings.local.json is), `//…` is an absolute path.
            let kind = tool == "Read" ? "Read" : "Edit"
            if let project, !project.isEmpty {
                let root = project.hasSuffix("/") ? String(project.dropLast()) : project
                if f.isEmpty || f == root || f.hasPrefix(root + "/") || !f.hasPrefix("/") { return (f, "\(kind)(/**)") }
            }
            if f.hasPrefix("/") { return (f, "\(kind)(/\(f))") }
            return (f, "\(kind)(\(f))")
        default:
            let d = input.flatMap { try? JSONSerialization.data(withJSONObject: $0) }.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            return (String(d.prefix(200)), tool)
        }
    }

    static func settingsURL(project: String) -> URL {
        URL(fileURLWithPath: project).appendingPathComponent(".claude/settings.local.json")
    }

    /// The file itself, behind any link (dotfiles kept elsewhere): a rename onto the link would replace the link.
    static func target(of url: URL) -> URL { URL(fileURLWithPath: ProjectFiles.realPath(url.path)) }

    private static func failure(_ text: String) -> NSError {
        NSError(domain: "Maestro", code: 2, userInfo: [NSLocalizedDescriptionKey: text])
    }

    /// Adds the rule and keeps everything else. A file it can't read or doesn't understand is left as it is, and says so.
    static func add(_ rule: String, to url: URL) throws {
        let fm = FileManager.default
        var obj: [String: Any] = [:]
        // lstat, not fileExists: a link to a file that isn't there is something too.
        let exists = (try? fm.attributesOfItem(atPath: url.path)) != nil
        let file = target(of: url)
        if exists {
            guard let data = try? Data(contentsOf: file) else { throw failure("\(url.path) can't be read; not changing it.") }
            if !data.isEmpty {
                guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                    throw failure("\(url.path) isn't a JSON object; not changing it.")
                }
                obj = o
            }
        }
        guard let perms = (obj["permissions"] ?? [String: Any]()) as? [String: Any],
              var allow = (perms["allow"] ?? [String]()) as? [String] else {
            throw failure("The permissions in \(url.path) aren't written as expected; not changing it.")
        }
        if allow.contains(rule) { return }
        allow.append(rule)
        obj["permissions"] = perms.merging(["allow": allow]) { _, new in new }
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            .writeAtomically(to: file)
    }

    /// Asks, then adds the rule. Returns true if added.
    @MainActor
    static func allowWithConfirmation(_ rule: String, project: String) -> Bool {
        guard canOffer(rule) else { return false }
        let url = settingsURL(project: project)
        let alert = NSAlert()
        alert.messageText = "Always allow \(rule) in \((project as NSString).lastPathComponent)?"
        let scope = rule.hasSuffix("(/**)")
            ? "This covers EVERY file in the project, including .claude/settings.local.json, .git/hooks and .env files. "
            : rule.hasPrefix("Bash(") && !rule.hasSuffix(":*)") ? "This covers this exact command only. "
            : rule.hasSuffix(":*)") ? "This covers every command that starts with these words. " : ""
        // A link may lead to settings that count elsewhere too.
        let file = target(of: url).path
        let link = ProjectPath.contains(ProjectFiles.realPath(project), file) ? ""
            : "\n\nThat file is a link: the rule goes into \((file as NSString).abbreviatingWithTildeInPath), for every project that uses it."
        alert.informativeText = scope + """
        Claude Code will stop asking before this in the project. The rule is added to \
        .claude/settings.local.json (your personal settings for this project, normally not committed). \
        Instances already running pick it up on their next request. You can remove it there or with /permissions.
        """ + link
        alert.addButton(withTitle: "Always Allow")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return false }
        do {
            try add(rule, to: url)
            return true
        } catch {
            NSAlert(error: error).runModal()
            return false
        }
    }
}
