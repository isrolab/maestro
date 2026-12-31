import Foundation

/// Which folders of the files tree are open: the ones you opened, and the ones where files are changing now, which open by
/// themselves and close when it has been quiet for `quiet` (the user's request, 2026-12-30). A folder you close stays
/// closed until then. Folder ids end with "/", like `FileNode`'s.
struct TreeFolders: Equatable {
    private(set) var opened: Set<String> = []
    private(set) var closed: Set<String> = []

    /// How long a change keeps its folders open: as long as its dot shows.
    static let quiet: TimeInterval = 600
    /// Only the latest changes open folders: switching branch can touch hundreds of files.
    static let followed = 30

    func isOpen(_ id: String, live: Set<String>) -> Bool {
        opened.contains(id) || (live.contains(id) && !closed.contains(id))
    }

    mutating func toggle(_ id: String, live: Set<String>) {
        if isOpen(id, live: live) {
            opened.remove(id)
            if live.contains(id) { closed.insert(id) }
        } else {
            closed.remove(id)
            opened.insert(id)
        }
    }

    /// A folder that went quiet opens again at its next change, even if you had closed it.
    mutating func forgetQuiet(live: Set<String>) {
        if !closed.isSubset(of: live) { closed.formIntersection(live) }
    }

    /// The folders above the files changing now.
    static func live(_ recent: [FileChangeEvent], now: Date) -> Set<String> {
        var s = Set<String>()
        for e in recent.prefix(followed) where now.timeIntervalSince(e.time) < quiet { s.formUnion(above(e.path)) }
        return s
    }

    /// "a/b/c.txt" → "a/", "a/b/".
    static func above(_ path: String) -> [String] {
        var out: [String] = [], prefix = ""
        for part in path.split(separator: "/").dropLast() {
            prefix += part + "/"
            out.append(prefix)
        }
        return out
    }
}

/// One visible line of the tree.
struct TreeRow: Identifiable, Equatable {
    let node: FileNode
    let depth: Int
    var id: String { node.id }

    /// A folder's id ends with "/", as `FileNode`'s.
    static func isFolder(_ id: String) -> Bool { id.hasSuffix("/") }

    static func visible(_ tree: [FileNode], isOpen: (String) -> Bool) -> [TreeRow] {
        var out: [TreeRow] = []
        func add(_ nodes: [FileNode], _ depth: Int) {
            for n in nodes {
                out.append(TreeRow(node: n, depth: depth))
                if let inside = n.children, isOpen(n.id) { add(inside, depth + 1) }
            }
        }
        add(tree, 0)
        return out
    }
}

/// Git's word on each file and folder of the tree.
struct TreeMarks {
    struct File: Equatable {
        var code: String
        var added: Int?
        var removed: Int?
    }
    struct Folder: Equatable {
        var code: String
        var count: Int
    }
    private var files: [String: File] = [:]
    /// Changed files in the folder, at any depth.
    private(set) var folders: [String: Folder] = [:]
    /// Git gives a folder with nothing tracked in it as one entry, "docs/new/".
    private var newFolders: Set<String> = []

    init(_ changes: [GitFileChange]) {
        for c in changes {
            // Staged, then edited again: two entries for one file.
            if var f = files[c.path] {
                f.added = f.added.map { $0 + (c.added ?? 0) } ?? c.added
                f.removed = f.removed.map { $0 + (c.removed ?? 0) } ?? c.removed
                files[c.path] = f
                continue
            }
            files[c.path] = File(code: c.code, added: c.added, removed: c.removed)
            var above = TreeFolders.above(c.path)
            if c.path.hasSuffix("/") { newFolders.insert(c.path); above.append(c.path) }
            for d in above {
                let before = folders[d]
                folders[d] = Folder(code: Self.together(before?.code, c.code), count: (before?.count ?? 0) + 1)
            }
        }
    }

    func file(_ path: String) -> File? {
        if let f = files[path] { return f }
        if !newFolders.isEmpty, TreeFolders.above(path).contains(where: newFolders.contains) { return File(code: "?") }
        return nil
    }

    /// A folder with only new files is new; a conflict in it matters most; anything else is a modified folder.
    private static func together(_ a: String?, _ b: String) -> String {
        guard let a else { return b }
        if a == "U" || b == "U" { return "U" }
        let new = ["A", "?"]
        if a == b || (new.contains(a) && new.contains(b)) { return a }
        return "M"
    }
}
