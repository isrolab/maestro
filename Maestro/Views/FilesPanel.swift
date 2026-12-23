import SwiftUI

struct FilesPanel: View {
    let project: ProjectContext
    @Environment(AppModel.self) private var model
    @State private var filter = ""
    @State private var diffFor: GitFileChange?
    @State private var diffText = ""

    var body: some View {
        let files = project.files
        let editors = model.usage.editors(projectRoot: project.root, instances: model.instances)
        let gitCodes = Dictionary(project.git.changes.map { ($0.path, $0.code) }, uniquingKeysWith: { a, _ in a })
        let prefix = project.root + "/"
        let conflicts = Dictionary(model.conflicts.filter { $0.file.hasPrefix(prefix) }
            .map { (String($0.file.dropFirst(prefix.count)), $0.instances.map(\.name).joined(separator: " and ")) },
            uniquingKeysWith: { a, _ in a })
        // TimelineView refreshes the "x s ago" labels and the fading highlight.
        TimelineView(.periodic(from: .now, by: 5)) { ctx in
            VSplitView {
                VStack(spacing: 0) {
                    HStack {
                        Text("Recent changes").font(.caption.bold())
                        Spacer()
                        Text("\(files.fileCount) files").font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 8).padding(.vertical, 6)
                    List {
                        if files.recent.isEmpty {
                            Text("Changes in the project folder appear here as they happen.").foregroundStyle(.secondary)
                        }
                        ForEach(files.recent.prefix(60)) { ev in
                            HStack(spacing: 6) {
                                Circle().fill(Self.freshness(ev.time, now: ctx.date)).frame(width: 7, height: 7)
                                Text((ev.path as NSString).lastPathComponent)
                                    .strikethrough(ev.removed)
                                    .lineLimit(1)
                                Text((ev.path as NSString).deletingLastPathComponent)
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                                Spacer(minLength: 4)
                                if let both = conflicts[ev.path] {
                                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                                        .help("Changed by \(both) in the last 10 minutes")
                                }
                                if let who = editors[ev.path] {
                                    Text(who.name).font(.caption).padding(.horizontal, 5)
                                        .background(.blue.opacity(0.15), in: Capsule())
                                        .help("Last edited by this Claude instance/session")
                                }
                                Text(Fmt.since(ev.time, now: ctx.date)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            }
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2) { open(ev.path) }
                            .contextMenu { fileMenu(ev.path, gitCode: gitCodes[ev.path]) }
                        }
                    }
                    .listStyle(.inset)
                }
                .frame(minHeight: 120)

                VStack(spacing: 0) {
                    TextField("Filter files", text: $filter)
                        .textFieldStyle(.roundedBorder)
                        .help("Type part of a file name to find it")
                        .padding(8)
                    if filter.isEmpty {
                        List(files.tree, children: \.children) { node in
                            row(node, editors: editors, gitCodes: gitCodes, conflicts: conflicts, now: ctx.date)
                        }
                        .listStyle(.inset)
                    } else {
                        let matches = Self.flatten(files.tree).filter { $0.children == nil && $0.id.localizedCaseInsensitiveContains(filter) }
                        List(matches.prefix(500)) { node in
                            row(node, editors: editors, gitCodes: gitCodes, conflicts: conflicts, now: ctx.date, showPath: true)
                        }
                        .listStyle(.inset)
                    }
                }
                .frame(minHeight: 160)

                if diffFor != nil {
                    DiffView(text: diffText, onClose: { diffFor = nil }).frame(minHeight: 120)
                }
            }
        }
    }

    private func row(_ node: FileNode, editors: [String: UsageStore.Editor], gitCodes: [String: String], conflicts: [String: String], now: Date, showPath: Bool = false) -> some View {
        let isDir = node.children != nil
        let changed = project.files.changeTime(of: node.id)
        return HStack(spacing: 6) {
            Image(systemName: isDir ? "folder" : "doc")
                .foregroundStyle(isDir ? Color.accentColor : Color.secondary)
                .font(.caption)
            Text(showPath ? node.id : node.name).lineLimit(1).truncationMode(.middle)
            if let changed, now.timeIntervalSince(changed) < 600 {
                Circle().fill(Self.freshness(changed, now: now)).frame(width: 6, height: 6)
            }
            Spacer(minLength: 4)
            if !isDir, let both = conflicts[node.id] {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.caption)
                    .help("Changed by \(both) in the last 10 minutes")
            }
            if !isDir, let who = editors[node.id] {
                Text(who.name).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            if !isDir, let code = gitCodes[node.id] {
                Text(code).font(.caption.monospaced().bold()).foregroundStyle(GitPanel.color(for: code))
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { if !isDir { open(node.id) } }
        .contextMenu { if !isDir { fileMenu(node.id, gitCode: gitCodes[node.id]) } }
    }

    @ViewBuilder private func fileMenu(_ rel: String, gitCode: String?) -> some View {
        Button("Open") { open(rel) }
        Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url(rel)]) }
        Button("Copy Path") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(url(rel).path, forType: .string) }
        if let change = project.git.changes.first(where: { $0.path == rel }) {
            Button("Show Diff") {
                diffFor = change
                Task { diffText = await project.git.diff(for: change) }
            }
        }
    }

    private func url(_ rel: String) -> URL { URL(fileURLWithPath: project.root).appendingPathComponent(rel) }
    private func open(_ rel: String) { NSWorkspace.shared.open(url(rel)) }

    /// Bright for a change seconds ago, fading over 10 minutes.
    static func freshness(_ t: Date, now: Date) -> Color {
        let age = now.timeIntervalSince(t)
        let strength = max(0.15, 1 - age / 600)
        return Color.orange.opacity(strength)
    }

    static func flatten(_ nodes: [FileNode]) -> [FileNode] {
        nodes.flatMap { [$0] + flatten($0.children ?? []) }
    }
}
