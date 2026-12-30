import Foundation

/// Paths inside a project folder, with one rule everywhere: `/a/bc` is not in `/a/b`, and a trailing slash on the
/// project doesn't matter.
enum ProjectPath {
    nonisolated static func contains(_ project: String, _ path: String) -> Bool {
        relative(path, to: project) != nil
    }

    /// The folder is there: not deleted, and its disk is connected.
    nonisolated static func isFolder(_ path: String) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
    }

    /// The path relative to the project ("" for the project itself), or nil when it is outside.
    nonisolated static func relative(_ path: String, to root: String) -> String? {
        let r = root.hasSuffix("/") && root.count > 1 ? String(root.dropLast()) : root
        if path == r { return "" }
        guard path.hasPrefix(r + "/") else { return nil }
        return String(path.dropFirst(r.count + 1))
    }
}

/// Claude Code's tools that change files (who edited what, files edited, Edit rules).
enum ClaudeTools {
    static let edit: Set<String> = ["Edit", "Write", "MultiEdit", "NotebookEdit"]
}
