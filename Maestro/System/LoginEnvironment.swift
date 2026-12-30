import Foundation

/// Variables of your login shell (`$SHELL -l -i`), read once at launch. An app opened from the Finder doesn't
/// get what your .zshrc sets (PATH, CLAUDE_CONFIG_DIR), but the `claude` of every instance does: Maestro must
/// look in the same Claude folder and find the same `claude`.
final class LoginEnvironment: @unchecked Sendable {
    static let shared = LoginEnvironment()

    private let lock = NSLock()
    private var shellValues: [String: String]?
    private let appValues: [String: String]
    private let home: URL

    init(appValues: [String: String] = ProcessInfo.processInfo.environment,
         home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.appValues = appValues
        self.home = home
    }

    /// Runs the login shell (at most `timeout`); until then, and when it fails, the app's own variables are used.
    func load(timeout: TimeInterval = 8) async {
        let shell = appValues["SHELL"] ?? "/bin/zsh"
        let marker = Self.marker
        let values = await Task.detached(priority: .userInitiated) { () -> [String: String]? in
            // The marker separates the variables from whatever the start-up files print.
            let r = Shell.run(executable: shell, args: ["-l", "-i", "-c", "printf '%s\\n' \(marker); /usr/bin/env"],
                              env: nil, timeout: timeout)
            guard !r.timedOut else { return nil }
            return Self.parse(r.out)
        }.value
        if values == nil { Log.processes.notice("Couldn't read the login shell's variables; using the app's") }
        set(values)
    }

    /// Replaces the login shell's values (tests).
    func set(_ values: [String: String]?) { lock.withLock { shellValues = values } }

    static let marker = "__MAESTRO_LOGIN_ENV__"

    /// `env` output after the marker: NAME=value lines (a value with a newline keeps only its first line).
    static func parse(_ output: String) -> [String: String]? {
        guard let r = output.range(of: marker + "\n") else { return nil }
        var values: [String: String] = [:]
        for line in output[r.upperBound...].split(separator: "\n") {
            guard let eq = line.firstIndex(of: "="), eq != line.startIndex else { continue }
            values[String(line[..<eq])] = String(line[line.index(after: eq)...])
        }
        return values
    }

    /// The login shell's value when it has one, else the app's.
    func value(_ name: String) -> String? {
        let fromShell = lock.withLock { shellValues?[name] }
        if let v = fromShell, !v.isEmpty { return v }
        return appValues[name].flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Claude Code's config folder: $CLAUDE_CONFIG_DIR if set (as Claude Code does), else ~/.claude.
    var claudeHome: URL { Self.claudeHome(configDir: value("CLAUDE_CONFIG_DIR"), home: home) }

    /// Claude Code's global config file (account, `oauthAccount`): $CLAUDE_CONFIG_DIR/.claude.json, else ~/.claude.json.
    var claudeGlobalConfig: URL {
        if let dir = value("CLAUDE_CONFIG_DIR") {
            return Self.claudeHome(configDir: dir, home: home).appendingPathComponent(".claude.json")
        }
        return home.appendingPathComponent(".claude.json")
    }

    static func claudeHome(configDir: String?, home: URL) -> URL {
        guard let dir = configDir, !dir.isEmpty else { return home.appendingPathComponent(".claude", isDirectory: true) }
        let expanded = dir.hasPrefix("~") ? home.path + dir.dropFirst() : dir
        return URL(fileURLWithPath: expanded, isDirectory: true)
    }

    /// The app's environment with the login shell's PATH and CLAUDE_CONFIG_DIR, to run `claude` and git directly.
    var environmentForTools: [String: String] {
        var env = appValues
        if let p = value("PATH") { env["PATH"] = p }
        if let d = value("CLAUDE_CONFIG_DIR") { env["CLAUDE_CONFIG_DIR"] = d }
        return env
    }

    /// Absolute path of `name` in the login shell's PATH, if it is there.
    func executable(_ name: String) -> String? { Self.find(name, inPath: value("PATH") ?? "/usr/bin:/bin") }

    static func find(_ name: String, inPath path: String) -> String? {
        for dir in path.split(separator: ":") where !dir.isEmpty {
            let candidate = (String(dir) as NSString).appendingPathComponent(name)
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: candidate, isDirectory: &isDir), !isDir.boolValue,
               FileManager.default.isExecutableFile(atPath: candidate) { return candidate }
        }
        return nil
    }
}
