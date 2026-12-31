import Foundation
import CoreServices

struct FileChangeEvent: Identifiable, Hashable {
    var id: String { path }
    var path: String          // relative to project root
    var time: Date
    var removed: Bool
}

/// Built off the main thread, then only read: safe to hand over.
final class FileNode: Identifiable, Hashable, @unchecked Sendable {
    let id: String            // relative path
    let name: String
    var children: [FileNode]?
    init(id: String, name: String, children: [FileNode]?) { self.id = id; self.name = name; self.children = children }
    static func == (a: FileNode, b: FileNode) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }
}

/// Watches a project folder (FSEvents) and keeps the file tree and recent changes.
@MainActor @Observable
final class ProjectFiles {
    let root: String
    private(set) var tree: [FileNode] = []
    /// Every file of `tree` (no folders), flattened once per reload for the file filter.
    private(set) var allFiles: [FileNode] = []
    private(set) var fileCount = 0
    private(set) var recent: [FileChangeEvent] = []
    /// Only touched on the main thread (start, stop, deinit of a main-actor object).
    @ObservationIgnored nonisolated(unsafe) private var stream: FSEventStreamRef?
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private var treeReloadScheduled = false
    @ObservationIgnored private var reloading = false
    @ObservationIgnored private var reloadAgain = false
    /// `root` with symlinks resolved: FSEvents reports real paths (/private/var/…, a linked folder's target).
    @ObservationIgnored private let realRoot: String

    nonisolated static let ignored: Set<String> = [".git", "node_modules", ".build", "build", "DerivedData", ".DS_Store",
                                               ".next", "dist", "Pods", ".venv", "venv", "__pycache__", ".idea", ".gradle", "target"]

    init(root: String) {
        self.root = root
        self.realRoot = Self.realPath(root)
        reloadTree()
        startWatching()
    }

    /// `resolvingSymlinksInPath` leaves "/private" out of /private/tmp and /private/var, FSEvents doesn't.
    nonisolated static func realPath(_ path: String) -> String {
        guard let real = realpath(path, nil) else { return path }
        defer { free(real) }
        return String(cString: real)
    }

    func stop() { Self.release(stream); stream = nil }

    nonisolated private static func release(_ s: FSEventStreamRef?) {
        if let s { FSEventStreamStop(s); FSEventStreamInvalidate(s); FSEventStreamRelease(s) }
    }

    // The stream holds an unretained pointer to self: it must be stopped before self goes away.
    deinit { Self.release(stream) }

    /// The path relative to the project, or nil when it is outside it (`/a/bc` is not in `/a/b`).
    nonisolated static func relative(_ path: String, to root: String) -> String? {
        ProjectPath.relative(path, to: root)
    }

    // MARK: Tree

    /// One reading at a time: a slow, older one can't replace a newer tree. Asked again meanwhile, it reads once more.
    func reloadTree() {
        if reloading { reloadAgain = true; return }
        reloading = true
        let root = self.root
        Task.detached(priority: .utility) {
            let paths = ProjectFiles.listFiles(root: root)
            let tree = ProjectFiles.buildTree(paths)
            let files = ProjectFiles.flatten(tree).filter { $0.children == nil }
            await MainActor.run {
                self.tree = tree
                self.allFiles = files
                self.fileCount = paths.count
                self.reloading = false
                if self.reloadAgain { self.reloadAgain = false; self.reloadTree() }
            }
        }
    }

    nonisolated static func listFiles(root: String) -> [String] {
        // Inside a git repo, use git's view (respects .gitignore). `-z`: names with newlines or quotes come as they are.
        if Git.isAvailable {
            let r = Git.runSync(["ls-files", "-z", "-co", "--exclude-standard"], in: root)
            if r.code == 0 {
                // A file in a merge conflict comes once per version.
                var seen = Set<Substring>()
                return Git.records(r.out).filter { !$0.isEmpty && seen.insert($0).inserted }.prefix(20000).map(String.init)
            }
        }
        var out: [String] = []
        let base = URL(fileURLWithPath: root), real = realPath(root)
        guard let e = FileManager.default.enumerator(at: base, includingPropertiesForKeys: [.isDirectoryKey]) else { return [] }
        for case let url as URL in e {
            if ignored.contains(url.lastPathComponent) { e.skipDescendants(); continue }
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true { continue }
            guard let rel = relative(url.path, to: real) ?? relative(url.path, to: root), !rel.isEmpty else { continue }
            out.append(rel)
            if out.count >= 20000 { break }
        }
        return out
    }

    nonisolated static func buildTree(_ paths: [String]) -> [FileNode] {
        final class Dir { var dirs: [String: Dir] = [:]; var files: [String] = [] }
        let top = Dir()
        for p in paths {
            var d = top
            let parts = p.split(separator: "/").map(String.init)
            for comp in parts.dropLast() {
                if d.dirs[comp] == nil { d.dirs[comp] = Dir() }
                d = d.dirs[comp]!
            }
            if let last = parts.last { d.files.append(last) }
        }
        func nodes(_ d: Dir, prefix: String) -> [FileNode] {
            let dirs = d.dirs.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map { name in
                FileNode(id: prefix + name + "/", name: name, children: nodes(d.dirs[name]!, prefix: prefix + name + "/"))
            }
            let files = d.files.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map {
                FileNode(id: prefix + $0, name: $0, children: nil)
            }
            return dirs + files
        }
        return nodes(top, prefix: "")
    }

    nonisolated static func flatten(_ nodes: [FileNode]) -> [FileNode] {
        nodes.flatMap { [$0] + flatten($0.children ?? []) }
    }

    // MARK: Watching

    private func startWatching() {
        var ctx = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                       retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            guard let info else { return }
            let me = Unmanaged<ProjectFiles>.fromOpaque(info).takeUnretainedValue()
            let list = unsafeBitCast(paths, to: NSArray.self) as? [String] ?? []
            var events: [(String, FSEventStreamEventFlags)] = []
            for i in 0..<count where i < list.count { events.append((list[i], flags[i])) }
            MainActor.assumeIsolated { me.handle(events) }
        }
        let flags = UInt32(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer)
        guard let s = FSEventStreamCreate(nil, callback, &ctx, [realRoot] as CFArray,
                                          FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.3, flags) else { return }
        FSEventStreamSetDispatchQueue(s, .main)
        FSEventStreamStart(s)
        stream = s
    }

    /// macOS gave up listing the changes (too many at once: a branch switch, an unpacked archive) and only says "look again
    /// in this folder", which may be one above the project.
    nonisolated static func lostDetails(_ flags: FSEventStreamEventFlags) -> Bool {
        flags & UInt32(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagUserDropped | kFSEventStreamEventFlagKernelDropped) != 0
    }

    func handle(_ events: [(String, FSEventStreamEventFlags)]) {
        var gitInternal = false
        var structural = false
        var relevant = false     // a change outside .git and the ignored folders (build/, node_modules…)
        let now = Date()
        for (path, flag) in events {
            if Self.lostDetails(flag) {
                structural = true
                relevant = true
                continue
            }
            guard let rel = Self.relative(path, to: realRoot) ?? Self.relative(path, to: root) else { continue }
            let comps = rel.split(separator: "/")
            if comps.first == ".git" {
                // HEAD, refs and index changes matter for the git panel.
                if rel.hasSuffix("HEAD") || rel.contains("refs/") || rel.hasSuffix("index") { gitInternal = true }
                continue
            }
            if comps.contains(where: { Self.ignored.contains(String($0)) }) { continue }
            relevant = true
            if (flag & UInt32(kFSEventStreamEventFlagItemIsDir)) != 0 { structural = true; continue }
            let removed = (flag & UInt32(kFSEventStreamEventFlagItemRemoved)) != 0 && !FileManager.default.fileExists(atPath: path)
            if (flag & UInt32(kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemRemoved | kFSEventStreamEventFlagItemRenamed)) != 0 {
                structural = true
            }
            if rel.isEmpty || rel.hasSuffix("~") || rel.hasSuffix(".swp") { continue }
            recent.removeAll { $0.path == rel }
            recent.insert(FileChangeEvent(path: rel, time: now, removed: removed), at: 0)
        }
        if recent.count > 200 { recent = Array(recent.prefix(200)) }
        if structural && !treeReloadScheduled {
            treeReloadScheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                self?.treeReloadScheduled = false
                self?.reloadTree()
            }
        }
        // A build writing to build/ or node_modules must not refresh git every 0.3 s.
        if relevant || gitInternal { onChange?() }
    }

    func changeTime(of rel: String) -> Date? { recent.first { $0.path == rel }?.time }
}
