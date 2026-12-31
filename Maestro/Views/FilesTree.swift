import SwiftUI

/// The project's files, live: a folder opens when a file inside changes, the list follows the change, the line lights up
/// for a moment, and each changed file and folder says what git says of it.
struct FilesTree: View {
    let project: ProjectContext
    let filter: String
    let editors: [String: UsageStore.Editor]
    let conflicts: [String: String]
    let now: Date
    let open: (String) -> Void
    let menu: (String) -> AnyView
    @State private var folders = TreeFolders()
    @State private var selected: String?
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let recent = project.files.recent
        let live = TreeFolders.live(recent, now: now)
        let times = Dictionary(recent.map { ($0.path, $0.time) }, uniquingKeysWith: { a, _ in a })
        let marks = TreeMarks(project.git.changes)
        let rows = filter.isEmpty
            ? TreeRow.visible(project.files.tree) { folders.isOpen($0, live: live) }
            : project.files.allFiles.lazy.filter { $0.id.localizedCaseInsensitiveContains(filter) }.prefix(300).map { TreeRow(node: $0, depth: 0) }
        // The latest change that has a line: a new file gets it with the next reading of the folder, and the temporary file
        // an editor writes first never does.
        let shown = Set(rows.map(\.id))
        let latest = recent.first { shown.contains($0.path) }
        ScrollViewReader { scroll in
            List(selection: $selected) {
                ForEach(rows) { row in
                    line(row, live: live, changed: times[row.id], marks: marks)
                        .listRowSeparator(.hidden)
                }
            }
            .listStyle(.inset)
            // Files: their menu, and a double-click opens them. Folders open at the first click (`folder`).
            .contextMenu(forSelectionType: String.self) { ids in
                if let id = ids.first, !TreeRow.isFolder(id) { menu(id) }
            } primaryAction: { ids in
                if let id = ids.first, !TreeRow.isFolder(id) { open(id) }
            }
            .onKeyPress(keys: [.return, .space, .rightArrow, .leftArrow]) { press($0.key, live: live) }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: rows.map(\.id))
            .onHover { hovering = $0 }
            .onChange(of: latest) { _, change in
                // Not under the pointer: you may be about to click.
                guard let change, !hovering, filter.isEmpty else { return }
                Task {
                    try? await Task.sleep(for: .milliseconds(250))      // after the folders opened
                    withAnimation(reduceMotion ? nil : .default) { scroll.scrollTo(change.path) }
                }
            }
        }
        .onChange(of: live) { _, live in folders.forgetQuiet(live: live) }
        .onChange(of: project.root) { folders = TreeFolders() }
    }

    /// ↑ and ↓ are the list's own. As in Finder: → opens a folder, ← closes it, or goes to the folder above. Return opens.
    private func press(_ key: KeyEquivalent, live: Set<String>) -> KeyPress.Result {
        guard let id = selected else { return .ignored }
        let folder = TreeRow.isFolder(id), isOpen = folder && folders.isOpen(id, live: live)
        switch key {
        case .return where !folder: open(id)
        case .return, .space:
            guard folder else { return .ignored }
            folders.toggle(id, live: live)
        case .rightArrow where folder && !isOpen, .leftArrow where isOpen: folders.toggle(id, live: live)
        case .leftArrow:
            guard filter.isEmpty, let above = TreeFolders.above(id).last else { return .ignored }
            selected = above
        default: return .ignored
        }
        return .handled
    }

    @ViewBuilder private func line(_ row: TreeRow, live: Set<String>, changed: Date?, marks: TreeMarks) -> some View {
        if row.node.children != nil {
            folder(row, open: folders.isOpen(row.id, live: live), live: live, mark: marks.folders[row.id])
        } else {
            file(row, changed: changed.flatMap { now.timeIntervalSince($0) < TreeFolders.quiet ? $0 : nil }, mark: marks.file(row.id))
        }
    }

    private func folder(_ row: TreeRow, open: Bool, live: Set<String>, mark: TreeMarks.Folder?) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "chevron.right").font(.system(size: 8, weight: .semibold)).foregroundStyle(.secondary)
                .rotationEffect(.degrees(open ? 90 : 0)).frame(width: 10)
            Image(systemName: live.contains(row.id) ? "folder.fill" : "folder").foregroundStyle(Color.accentColor).font(.panelDetail)
            Text(row.node.name).lineLimit(1).truncationMode(.middle)
                .foregroundStyle(mark.map { CodePanel.color(for: $0.code) } ?? .primary)
            Spacer(minLength: 4)
            if let mark {
                Text("\(mark.count)").font(.panelDetail.monospacedDigit()).foregroundStyle(CodePanel.color(for: mark.code))
                    .help("\(mark.count) uncommitted change\(mark.count == 1 ? "" : "s") in this folder")
            }
        }
        .padding(.leading, CGFloat(row.depth) * 12)
        .contentShape(Rectangle())
        .onTapGesture { selected = row.id; folders.toggle(row.id, live: live) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(open ? "Open" : "Closed")
        .accessibilityAction { folders.toggle(row.id, live: live) }
    }

    private func file(_ row: TreeRow, changed: Date?, mark: TreeMarks.File?) -> some View {
        let tint = mark.map { CodePanel.color(for: $0.code) }
        return HStack(spacing: 5) {
            Image(systemName: "doc").foregroundStyle(tint ?? .secondary).font(.panelDetail)
            Text(filter.isEmpty ? row.node.name : row.id).lineLimit(1).truncationMode(.middle)
                .strikethrough(mark?.code == "D")
                .foregroundStyle(tint ?? .primary)
                .layoutPriority(1)
            if let changed {
                Circle().fill(CodePanel.freshness(changed, now: now)).frame(width: 6, height: 6)
                    .help("Changed \(Fmt.since(changed, now: now))")
            }
            Spacer(minLength: 4)
            if let both = conflicts[row.id] {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.panelDetail)
                    .help("Changed by \(both) in the last 10 minutes")
            }
            if let who = editors[row.id], mark != nil || changed != nil {
                Text(who.name).font(.panelDetail).foregroundStyle(.secondary).lineLimit(1)
                    .help("Last edited by this Claude instance or session")
            }
            if let mark {
                if let a = mark.added, a > 0 { Text("+\(a)").foregroundStyle(.green).font(.panelDetail.monospacedDigit()).fixedSize() }
                if let r = mark.removed, r > 0 { Text("−\(r)").foregroundStyle(.red).font(.panelDetail.monospacedDigit()).fixedSize() }
                Image(systemName: CodePanel.icon(for: mark.code)).foregroundStyle(tint ?? .orange)
                    .help(CodePanel.meaning(of: mark.code)).accessibilityLabel(CodePanel.meaning(of: mark.code))
            } else if let changed, project.git.isRepo, let read = project.git.lastRefresh, read.timeIntervalSince(changed) > 0.8 {
                // Changed a moment ago and git, asked since, has nothing to say.
                Image(systemName: "checkmark").foregroundStyle(.green).font(.panelDetail)
                    .help("Changed \(Fmt.since(changed, now: now)) and already committed (or back to what it was)")
                    .accessibilityLabel("Committed")
            }
        }
        .padding(.leading, CGFloat(row.depth) * 12 + (filter.isEmpty ? 15 : 0))
        .background { LiveFlash(time: changed, color: tint ?? .orange).padding(.horizontal, -4).padding(.vertical, -2) }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { open(row.id) }
    }
}

/// Lights a line up when its file changes, then fades.
private struct LiveFlash: View {
    let time: Date?
    let color: Color
    private static let length: TimeInterval = 3
    @State private var opacity = 0.0

    var body: some View {
        RoundedRectangle(cornerRadius: 4).fill(color).opacity(opacity)
            .task(id: time) {
                // What is left of it, for a line that comes into view later.
                guard let time, case let left = Self.length - Date().timeIntervalSince(time), left > 0 else { return }
                opacity = 0.4 * left / Self.length
                try? await Task.sleep(for: .milliseconds(80))
                withAnimation(.easeOut(duration: left)) { opacity = 0 }
            }
    }
}
