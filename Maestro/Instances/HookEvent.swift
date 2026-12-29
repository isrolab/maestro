import Foundation

/// One line of an instance's events file: a Claude Code hook event (see `HookSetup`), or the line the pane's
/// shell writes when `claude` exits (`HookEvent.claudeExited`). Only the keys the app uses.
struct HookEvent {
    var name: String
    var sessionID: String?
    var toolName: String?
    var toolInput: [String: Any]?
    var notificationType: String?
    var message: String?
    /// StopFailure: Claude Code's error type (rate_limit, billing_error…).
    var error: String?
    /// StopFailure: the message shown in the session (`last_assistant_message`, else `error_details`).
    var errorText: String?
    /// `claudeExited`: claude's exit status.
    var exitCode: Int?

    /// Written by the pane's shell after `claude` exits (any reason, including "command not found").
    static let claudeExited = "MaestroClaudeExited"

    /// Lines longer than this (a Write of a big file: its content is in `tool_input`) are not fully parsed: only
    /// the keys above are picked out, so the main thread never decodes megabytes of JSON.
    static let largeLine = 256 * 1024

    init(name: String, sessionID: String? = nil, toolName: String? = nil, toolInput: [String: Any]? = nil,
         notificationType: String? = nil, message: String? = nil, error: String? = nil, errorText: String? = nil,
         exitCode: Int? = nil) {
        self.name = name
        self.sessionID = sessionID
        self.toolName = toolName
        self.toolInput = toolInput
        self.notificationType = notificationType
        self.message = message
        self.error = error
        self.errorText = errorText
        self.exitCode = exitCode
    }

    static func parse(_ line: Data) -> HookEvent? {
        if line.count > largeLine { return parseLarge(line) }
        guard let obj = readJSONObject(line), let name = obj["hook_event_name"] as? String else { return nil }
        return HookEvent(name: name, sessionID: obj["session_id"] as? String, toolName: obj["tool_name"] as? String,
                         toolInput: obj["tool_input"] as? [String: Any],
                         notificationType: obj["notification_type"] as? String, message: obj["message"] as? String,
                         error: obj["error"] as? String,
                         errorText: obj["last_assistant_message"] as? String ?? obj["error_details"] as? String,
                         exitCode: (obj["exit_code"] as? NSNumber)?.intValue)
    }

    /// The keys of a long line, found without decoding it. Inside JSON strings quotes are escaped, so `"key"`
    /// followed by `:` can only be a key; the first one is taken (top-level keys come before `tool_input`'s).
    static func parseLarge(_ line: Data) -> HookEvent? {
        func str(_ key: String) -> String? { stringValue(forKey: key, in: line) }
        guard let name = str("hook_event_name") else { return nil }
        var input: [String: Any] = [:]
        for k in ["file_path", "notebook_path", "command", "url"] { if let v = str(k) { input[k] = v } }
        return HookEvent(name: name, sessionID: str("session_id"), toolName: str("tool_name"),
                         toolInput: input.isEmpty ? nil : input, notificationType: str("notification_type"),
                         message: str("message"), error: str("error"),
                         errorText: str("last_assistant_message") ?? str("error_details"))
    }

    /// The string value of the first `"key": "…"` in `data`, unescaped; nil when absent or not a string.
    static func stringValue(forKey key: String, in data: Data) -> String? {
        let pattern = Array("\"\(key)\"".utf8)
        return data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> String? in
            guard let base = raw.baseAddress else { return nil }
            let n = raw.count
            var from = 0
            while from < n, let hit = memmem(base + from, n - from, pattern, pattern.count) {
                var i = UnsafeRawPointer(hit) - base + pattern.count
                from = i
                func skipSpaces() { while i < n, [0x20, 0x09, 0x0A, 0x0D].contains(raw[i]) { i += 1 } }
                skipSpaces()
                guard i < n, raw[i] == UInt8(ascii: ":") else { continue }   // a value equal to the key, not the key
                i += 1
                skipSpaces()
                guard i < n, raw[i] == UInt8(ascii: "\"") else { return nil }
                let start = i
                i += 1
                while i < n, raw[i] != UInt8(ascii: "\"") { i += raw[i] == UInt8(ascii: "\\") ? 2 : 1 }
                guard i < n else { return nil }
                let literal = Data(bytes: base + start, count: i - start + 1)
                return (try? JSONSerialization.jsonObject(with: literal, options: .fragmentsAllowed)) as? String
            }
            return nil
        }
    }
}
