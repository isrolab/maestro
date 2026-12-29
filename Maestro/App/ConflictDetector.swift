import Foundation

/// A file changed by two or more instances within `ConflictDetector.window`.
struct FileConflict: Identifiable {
    var file: String
    var instances: [(name: String, id: UUID, time: Date)]
    var id: String { file }
}

/// Finds files that several instances changed recently, and notifies once per file and set of instances.
@MainActor @Observable
final class ConflictDetector {
    /// What one instance edited: absolute path → time of its last edit.
    struct Edits {
        var name: String
        var id: UUID
        var files: [String: Date]
    }
    typealias Notify = @MainActor (String, String, UUID?) -> Void

    static let window: TimeInterval = 600

    private(set) var conflicts: [FileConflict] = []
    @ObservationIgnored private var notified: Set<String> = []
    @ObservationIgnored private let notify: Notify

    init(notify: @escaping Notify) {
        self.notify = notify
    }

    func check(_ edits: [Edits], now: Date = Date()) {
        let cutoff = now.addingTimeInterval(-Self.window)
        var byFile: [String: [(name: String, id: UUID, time: Date)]] = [:]
        for e in edits {
            for (f, t) in e.files where t >= cutoff { byFile[f, default: []].append((e.name, e.id, t)) }
        }
        let found = byFile.filter { $0.value.count > 1 }
            .map { FileConflict(file: $0.key, instances: $0.value.sorted { $0.time < $1.time }) }
            .sorted { $0.file < $1.file }
        // Only assign when it changed: views that read `conflicts` redraw on every assignment.
        if found.map(\.id) != conflicts.map(\.id)
            || found.map({ $0.instances.map(\.id) }) != conflicts.map({ $0.instances.map(\.id) }) {
            conflicts = found
        }
        for c in found {
            let key = c.file + "|" + c.instances.map(\.id.uuidString).sorted().joined()
            guard notified.insert(key).inserted else { continue }
            notify("Same file changed by \(c.instances.count) instances",
                   "\((c.file as NSString).lastPathComponent): " + c.instances.map(\.name).joined(separator: " and "),
                   c.instances.last?.id)
        }
    }

    func conflicts(for instance: UUID) -> [FileConflict] {
        conflicts.filter { $0.instances.contains { $0.id == instance } }
    }
}
