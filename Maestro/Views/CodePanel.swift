import SwiftUI

/// The project's code. On the left, a read-only, live explorer of its files; on the right (below in a narrow panel), git in one list: branch and remote, changes
/// (with who edited each file, live highlights and shared-file warnings), the commit box, files changing right now and
/// recent commits.
struct CodePanel: View {
    let project: ProjectContext
    @Environment(AppModel.self) private var model
    @State private var selection: DiffSource?
    @State private var diffText = ""
    /// The hash of the unfolded one: its other figures ("5 minutes ago") change.
    @State private var expandedCommit: String?
    @State private var commitFiles: [GitCommitFile] = []
    @State private var filter = ""
    @AppStorage("codeShowLive") private var showLive = true
    @AppStorage("codeShowCommits") private var showCommits = true
    @AppStorage("codeShowExplorer") private var showFiles = true

    enum DiffSource: Hashable {
        case change(GitFileChange)
        case commitFile(String, String)      // the commit's hash, the file
    }

    /// The files' part of the width, beside git.
    @AppStorage("codeFilesShare") private var filesShare = 0.42
    @State private var shareAtDragStart: CGFloat?
    @State private var width: CGFloat = 0

    /// Files and git side by side from this width (the user's request, 2026-12-30), one above the other below it.
    nonisolated static let sideBySideFrom: CGFloat = 480
    private var sideBySide: Bool { showFiles && width >= Self.sideBySideFrom }
    private var filesWidth: CGFloat { Self.filesWidth(width * filesShare, of: width) }
    nonisolated static func filesWidth(_ wanted: CGFloat, of width: CGFloat) -> CGFloat { min(max(wanted, 180), width - 260).rounded() }

    private var git: GitModel { project.git }

    var body: some View {
        let editors = model.usage.editors(projectRoot: project.root, instances: model.instances)
        let conflicts = sharedFiles
        // Refreshes the "x s ago" labels and the fading highlights.
        TimelineView(.periodic(from: .now, by: 5)) { ctx in
            VStack(spacing: 0) {
                if !sideBySide { filesHeader; Divider() }
                VSplitView {
                    if sideBySide {
                        HStack(spacing: 0) {
                            VStack(spacing: 0) {
                                filesHeader
                                Divider()
                                filesList(editors: editors, conflicts: conflicts, now: ctx.date)
                            }
                            .frame(width: filesWidth)
                            ResizeHandle(vertical: true, moved: { distance in
                                let start = shareAtDragStart ?? filesWidth
                                shareAtDragStart = start
                                filesShare = Self.filesWidth(start + distance, of: width) / width
                            }, ended: { shareAtDragStart = nil })
                            .zIndex(1)
                            gitColumn(editors: editors, conflicts: conflicts, now: ctx.date)
                        }
                        .frame(minHeight: 220)
                    } else {
                        if showFiles {
                            filesList(editors: editors, conflicts: conflicts, now: ctx.date)
                                .frame(minHeight: 120, idealHeight: 320)
                        }
                        gitColumn(editors: editors, conflicts: conflicts, now: ctx.date)
                            .frame(minHeight: 220)
                    }
                    if selection != nil {
                        DiffView(text: diffText, onClose: { selection = nil })
                            .frame(minHeight: 140)
                    }
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        // One load per selection: a slow, older diff can't replace the one you picked last.
        .task(id: selection) { await loadDiff() }
        .onChange(of: git.lastRefresh) { if case .change = selection { Task { await loadDiff() } } }
        .task(id: expandedCommit) {
            commitFiles = []
            guard let c = expandedCommit else { return }
            let files = await git.files(of: c)
            if !Task.isCancelled, c == expandedCommit { commitFiles = files }      // not a slow, older list
        }
        .sheet(item: Binding(get: { git.actionOutput.map { OutputText(text: $0) } }, set: { _ in git.actionOutput = nil })) { o in
            VStack(alignment: .leading) {
                ScrollView { Text(o.text).font(.system(.body, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                HStack { Spacer(); Button("OK") { git.actionOutput = nil }.keyboardShortcut(.defaultAction) }
            }
            .padding()
            .frame(minWidth: 480, minHeight: 200)
        }
    }

    /// Files changed by more than one instance in the last 10 minutes, by project-relative path.
    private var sharedFiles: [String: String] {
        let prefix = project.root + "/"
        return Dictionary(model.conflicts.filter { $0.file.hasPrefix(prefix) }
            .map { (String($0.file.dropFirst(prefix.count)), $0.instances.map(\.name).joined(separator: " and ")) },
            uniquingKeysWith: { a, _ in a })
    }

    private func gitColumn(editors: [String: UsageStore.Editor], conflicts: [String: String], now: Date) -> some View {
        VStack(spacing: 0) {
            if git.isRepo { header; Divider() }
            List(selection: $selection) {
                if git.isRepo {
                    changesSection(editors: editors, conflicts: conflicts, now: now)
                } else {
                    Text(git.problem ?? "Not a git repository: no changes or commits to show.")
                        .font(.panelDetail).foregroundStyle(.secondary)
                }
                liveSection(editors: editors, conflicts: conflicts, now: now)
                if git.isRepo { commitsSection }
            }
            .listStyle(.inset)
            .modifier(PanelList())
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Menu {
                    ForEach(git.branches) { b in
                        Button {
                            if let folder = b.worktree { model.openWorktree(git.project(inWorktree: folder), branch: b.name) }
                            else { git.checkout(b) }
                        } label: {
                            Text((b.isCurrent ? "✓ " : "") + b.name
                                 + (b.worktree.map { " (open in \(($0 as NSString).lastPathComponent))" } ?? "") + (b.track.isEmpty ? "" : " " + b.track) + " · " + b.date)
                        }
                        .disabled(b.isCurrent)
                    }
                } label: {
                    Label(git.branch.isEmpty ? "—" : git.branch, systemImage: "arrow.triangle.branch")
                }
                .fixedSize()
                .disabled(git.isBusy)
                .help("Current branch — choose another to switch")
                if git.ahead > 0 { Text("↑\(git.ahead)").help("Commits not pushed yet") }
                if git.behind > 0 { Text("↓\(git.behind)").foregroundStyle(.orange).help("Commits to pull") }
                if git.upstream.isEmpty { Text("no upstream").font(.panelDetail).foregroundStyle(.secondary).lineLimit(1).fixedSize().help("This branch has no remote branch to push to or pull from") }
                Spacer()
                if git.isBusy { ProgressView().controlSize(.small) }
                Group {
                    Button { git.fetch() } label: { Image(systemName: "arrow.clockwise") }.help("Fetch: download the remote's new commits without changing your files")
                        .accessibilityLabel("Fetch")
                    Button { git.pull() } label: { Image(systemName: "arrow.down") }.help("Pull: bring in the remote's commits (fast-forward only, never merges)")
                        .accessibilityLabel("Pull")
                    Button { git.push() } label: { Image(systemName: "arrow.up") }.help("Push: send your commits to the remote")
                        .accessibilityLabel("Push")
                }
                .disabled(git.isBusy)
            }
            .buttonStyle(.borderless)
            HStack(spacing: 10) {
                Text("\(git.changes.count) changed").foregroundStyle(.secondary)
                Text("+\(git.totalAdded)").foregroundStyle(.green)
                Text("−\(git.totalRemoved)").foregroundStyle(.red)
                Text("\(git.branches.count) branches").foregroundStyle(.secondary)
                Spacer()
                if let t = git.lastRefresh { Text(Fmt.since(t)).foregroundStyle(.tertiary) }
            }
            .font(.panelDetail.monospacedDigit())
            if let problem = git.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.panelDetail).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.panelText).controlSize(.small)
        .padding(8)
    }

    // MARK: Changes

    @ViewBuilder private func changesSection(editors: [String: UsageStore.Editor], conflicts: [String: String], now: Date) -> some View {
        let staged = git.changes.filter(\.staged)
        let unstaged = git.changes.filter { !$0.staged }
        Section {
            if git.changes.isEmpty { Text("Working tree clean").foregroundStyle(.secondary) }
            ForEach(staged + unstaged) { c in
                changeRow(c, editor: editors[c.path], shared: conflicts[c.path], now: now).tag(DiffSource.change(c))
            }
            if !git.changes.isEmpty {
                HStack {
                    TextField("Commit message", text: Binding(get: { git.draft }, set: { git.draft = $0 }), axis: .vertical)
                        .lineLimit(1...4)
                        .textFieldStyle(.roundedBorder)
                        .help("Describe the change; the message is kept if the commit fails")
                    Button("Commit \(staged.count)") {
                        let message = git.draft
                        Task { if await git.commit(message: message), git.draft == message { git.draft = "" } }
                    }
                    .disabled(git.isBusy || staged.isEmpty || git.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .help("Commit the \(staged.count) staged file\(staged.count == 1 ? "" : "s") (stage files with ⊕ first)")
                }
                .padding(.vertical, 4)
            }
        } header: {
            HStack {
                Text("Changes").font(.panelHeading)
                Spacer()
                if !git.changes.isEmpty {
                    Group {
                        Button("Stage all") { git.stageAll() }.buttonStyle(.link).font(.panelDetail)
                            .help("Stage every change in this project for the next commit")
                        if !staged.isEmpty {
                            Button("Unstage all") { git.unstageAll() }.buttonStyle(.link).font(.panelDetail)
                                .help("Take every file out of the next commit (your edits are kept)")
                        }
                    }
                    .disabled(git.isBusy)
                }
            }
        }
    }

    private func changeRow(_ c: GitFileChange, editor: UsageStore.Editor?, shared: String?, now: Date) -> some View {
        let changed = project.files.changeTime(of: c.path)
        return HStack(spacing: 6) {
            Text(c.code)
                .font(.panelText.monospaced().bold())
                .foregroundStyle(Self.color(for: c.code))
                .frame(width: 14)
                .help(Self.meaning(of: c.code))
            Text((c.path as NSString).lastPathComponent).lineLimit(1)
            if let changed, now.timeIntervalSince(changed) < 600 {
                Circle().fill(Self.freshness(changed, now: now)).frame(width: 6, height: 6)
                    .help("Changed \(Fmt.since(changed, now: now))")
            }
            Text((c.path as NSString).deletingLastPathComponent).font(.panelDetail).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
            Spacer(minLength: 4)
            if let shared {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.panelDetail)
                    .help("Changed by \(shared) in the last 10 minutes")
            }
            if let editor {
                Text(editor.name).font(.panelDetail).lineLimit(1).padding(.horizontal, 5)
                    .background(.blue.opacity(0.15), in: Capsule())
                    .help("Last edited by this Claude instance or session")
            }
            if let a = c.added, let r = c.removed {
                Text("+\(a)").foregroundStyle(.green).font(.panelDetail.monospacedDigit())
                Text("−\(r)").foregroundStyle(.red).font(.panelDetail.monospacedDigit())
            }
            Button { c.staged ? git.unstage(c) : git.stage(c) } label: {
                Image(systemName: c.staged ? "minus.circle.fill" : "plus.circle")
                    .foregroundStyle(c.staged ? Color.green : Color.secondary)
            }
            .buttonStyle(.borderless)
            .disabled(git.isBusy)
            .help(c.staged ? "Staged: click to take it out of the next commit" : "Stage for the next commit")
            .accessibilityLabel(c.staged ? "Unstage" : "Stage")
        }
        .contextMenu { fileMenu(c.path) }
    }

    // MARK: Changing now

    /// Files that changed in the folder in the last 10 minutes (including ones git ignores or already committed).
    @ViewBuilder private func liveSection(editors: [String: UsageStore.Editor], conflicts: [String: String], now: Date) -> some View {
        let recent = project.files.recent.filter { now.timeIntervalSince($0.time) < 600 }
        Section(isExpanded: $showLive) {
            if recent.isEmpty {
                Text("Files Claude (or anyone) changes in the folder appear here as it happens.")
                    .font(.panelDetail).foregroundStyle(.secondary)
            }
            ForEach(recent.prefix(30)) { ev in
                HStack(spacing: 6) {
                    Circle().fill(Self.freshness(ev.time, now: now)).frame(width: 7, height: 7)
                    Text((ev.path as NSString).lastPathComponent).strikethrough(ev.removed).lineLimit(1)
                    Text((ev.path as NSString).deletingLastPathComponent)
                        .font(.panelDetail).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                    Spacer(minLength: 4)
                    if let both = conflicts[ev.path] {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.panelDetail)
                            .help("Changed by \(both) in the last 10 minutes")
                    }
                    if let who = editors[ev.path] {
                        Text(who.name).font(.panelDetail).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Text(Fmt.since(ev.time, now: now)).font(.panelDetail.monospacedDigit()).foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { open(ev.path) }
                .keyboardClick { open(ev.path) }
                .contextMenu { fileMenu(ev.path) }
            }
        } header: {
            HStack {
                Text("Changing now").font(.panelHeading)
                Spacer()
                if !recent.isEmpty { Text("\(recent.count) in 10 min").font(.panelDetail).foregroundStyle(.secondary) }
            }
            .help("Every change in the project folder in the last 10 minutes, newest first; the dot fades as it gets older")
        }
    }

    // MARK: Commits

    @ViewBuilder private var commitsSection: some View {
        Section(isExpanded: $showCommits) {
            ForEach(git.commits) { c in
                VStack(alignment: .leading, spacing: 3) {
                    Button { expandedCommit = expandedCommit == c.hash ? nil : c.hash } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Image(systemName: expandedCommit == c.hash ? "chevron.down" : "chevron.right")
                                    .font(.panelDetail).foregroundStyle(.secondary).frame(width: 10)
                                Text(c.subject).lineLimit(1)
                                Spacer(minLength: 4)
                                Text(c.short).font(.panelDetail.monospaced()).foregroundStyle(.secondary)
                            }
                            HStack(spacing: 6) {
                                Text(c.author)
                                Text(c.date)
                                if !c.refs.isEmpty {
                                    Text(c.refs).lineLimit(1).padding(.horizontal, 4).background(.blue.opacity(0.15), in: Capsule())
                                }
                            }
                            .font(.panelDetail).foregroundStyle(.secondary).padding(.leading, 16)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(expandedCommit == c.hash ? "Open" : "Closed")
                    if expandedCommit == c.hash {
                        ForEach(commitFiles) { f in
                            Button { selection = .commitFile(c.hash, f.path) } label: {
                                HStack(spacing: 6) {
                                    Text(f.path).font(.panelDetail).lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                    Text("+\(f.added.map(String.init) ?? "bin")").foregroundStyle(.green)
                                    Text("−\(f.removed.map(String.init) ?? "bin")").foregroundStyle(.red)
                                }
                                .font(.panelDetail.monospacedDigit())
                                .padding(.leading, 16)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                        let added = commitFiles.compactMap(\.added).reduce(0, +)
                        let removed = commitFiles.compactMap(\.removed).reduce(0, +)
                        Text("\(commitFiles.count) files · +\(added) −\(removed)")
                            .font(.panelDetail).foregroundStyle(.secondary).padding(.leading, 16)
                    }
                }
                .help("Click to see the files of this commit; click a file to see its diff")
            }
        } header: {
            Text("Commits").font(.panelHeading)
        }
    }

    // MARK: Files

    private var filesHeader: some View {
        HStack(spacing: 6) {
            Button { showFiles.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: showFiles ? "chevron.down" : "chevron.right").font(.panelDetail).frame(width: 10)
                    Text("Files").font(.panelHeading)
                    Text("\(project.files.fileCount)").font(.panelDetail.monospacedDigit()).foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("The project's files, to look at only (build folders, node_modules and .git are left out). Click to fold or unfold")
            .accessibilityLabel(showFiles ? "Hide the files" : "Show the files")
            Spacer()
            if showFiles {
                TextField("Filter files", text: $filter)
                    .textFieldStyle(.roundedBorder).controlSize(.small).frame(maxWidth: 170)
                    .help("Type part of a file name to find it")
            }
        }
        .frame(height: 22)
        .padding(.horizontal, 8).padding(.vertical, 5)
    }

    private func filesList(editors: [String: UsageStore.Editor], conflicts: [String: String], now: Date) -> some View {
        FilesTree(project: project, filter: filter, editors: editors, conflicts: conflicts, now: now,
                  open: open, menu: { AnyView(fileMenu($0)) })
            .modifier(PanelList())
    }

    // MARK: Helpers

    @ViewBuilder private func fileMenu(_ rel: String) -> some View {
        Button("Open") { open(rel) }
        Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url(rel)]) }
        Button("Copy Path") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(url(rel).path, forType: .string) }
        if let change = git.changes.first(where: { $0.path == rel }) {
            Button("Show Diff") { selection = .change(change) }
        }
    }

    private func url(_ rel: String) -> URL { URL(fileURLWithPath: project.root).appendingPathComponent(rel) }
    private func open(_ rel: String) { NSWorkspace.shared.open(url(rel)) }

    private func loadDiff() async {
        guard let selection else { return }
        let text: String
        switch selection {
        case .change(let c): text = await git.diff(for: c)
        case .commitFile(let c, let path): text = await git.diff(of: c, path: path)
        }
        if !Task.isCancelled, selection == self.selection { diffText = text }
    }

    static func color(for code: String) -> Color {
        switch code {
        case "A", "?": .green
        case "D": .red
        case "R", "C": .blue
        case "U": .purple
        default: .orange
        }
    }

    static func icon(for code: String) -> String {
        switch code {
        case "A", "?": "plus.square.fill"
        case "D": "minus.square.fill"
        case "R", "C": "arrow.right.square.fill"
        case "U": "exclamationmark.square.fill"
        default: "pencil"
        }
    }

    static func meaning(of code: String) -> String {
        switch code {
        case "A": "Added"
        case "?": "New file, not tracked by git yet"
        case "D": "Deleted"
        case "R": "Renamed"
        case "C": "Copied"
        case "U": "Merge conflict"
        default: "Modified"
        }
    }

    /// Bright for a change seconds ago, fading over 10 minutes.
    static func freshness(_ t: Date, now: Date) -> Color {
        let age = now.timeIntervalSince(t)
        return Color.orange.opacity(max(0.15, 1 - age / 600))
    }
}

/// The lists' text size and row height, in line with the top bar.
private struct PanelList: ViewModifier {
    func body(content: Content) -> some View {
        content.font(.panelText).controlSize(.small).scrollContentBackground(.hidden).environment(\.defaultMinListRowHeight, 20)
    }
}

private struct OutputText: Identifiable { let text: String; var id: String { text } }

/// Colored unified diff.
struct DiffView: View {
    let text: String
    var onClose: (() -> Void)?

    var body: some View {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).prefix(6000)
        let kinds = DiffLine.kinds(of: lines)
        VStack(spacing: 0) {
            HStack {
                Text("Diff").font(.panelDetail.bold())
                Spacer()
                if let onClose { Button { onClose() } label: { Image(systemName: "xmark") }.buttonStyle(.borderless).help("Close the diff").accessibilityLabel("Close the diff") }
            }
            .padding(.horizontal, 8).padding(.vertical, 4)
            Divider()
            ScrollView([.vertical, .horizontal]) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(zip(lines, kinds).enumerated()), id: \.offset) { _, item in
                        let (line, kind) = item
                        Text(line.isEmpty ? " " : String(line))
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(Self.text(kind))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Self.background(kind))
                    }
                }
                .textSelection(.enabled)
                .padding(6)
            }
            .background(Color(nsColor: .textBackgroundColor))
        }
    }

    private static func text(_ kind: DiffLine) -> Color {
        switch kind {
        case .hunk: .blue
        case .header: .secondary
        case .added, .removed, .same: .primary
        }
    }

    private static func background(_ kind: DiffLine) -> Color {
        switch kind {
        case .added: .green.opacity(0.15)
        case .removed: .red.opacity(0.15)
        case .header, .hunk, .same: .clear
        }
    }
}
