import SwiftUI

struct GitPanel: View {
    let git: GitModel
    @State private var selection: DiffSource?
    @State private var diffText = ""
    @State private var commitMessage = ""
    @State private var expandedCommit: GitCommit?
    @State private var commitFiles: [GitCommitFile] = []
    @State private var showBranches = false

    enum DiffSource: Hashable {
        case change(GitFileChange)
        case commitFile(GitCommit, String)
    }

    var body: some View {
        if !git.isRepo {
            ContentUnavailableView("Not a git repository", systemImage: "arrow.triangle.branch",
                                   description: Text((git.root as NSString).abbreviatingWithTildeInPath))
        } else {
            VSplitView {
                VStack(spacing: 0) {
                    header
                    Divider()
                    List(selection: $selection) {
                        changesSection
                        commitsSection
                    }
                    .listStyle(.inset)
                }
                .frame(minHeight: 220)
                if selection != nil {
                    DiffView(text: diffText, onClose: { selection = nil })
                        .frame(minHeight: 140)
                }
            }
            .onChange(of: selection) { loadDiff() }
            .onChange(of: git.lastRefresh) { if case .change = selection { loadDiff() } }
            .sheet(item: Binding(get: { git.actionOutput.map { OutputText(text: $0) } }, set: { _ in git.actionOutput = nil })) { o in
                VStack(alignment: .leading) {
                    ScrollView { Text(o.text).font(.system(.body, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                    HStack { Spacer(); Button("OK") { git.actionOutput = nil }.keyboardShortcut(.defaultAction) }
                }
                .padding()
                .frame(minWidth: 480, minHeight: 200)
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Menu {
                    ForEach(git.branches) { b in
                        Button {
                            git.checkout(b)
                        } label: {
                            Text((b.isCurrent ? "✓ " : "") + b.name + (b.track.isEmpty ? "" : " " + b.track) + " · " + b.date)
                        }
                        .disabled(b.isCurrent)
                    }
                } label: {
                    Label(git.branch.isEmpty ? "—" : git.branch, systemImage: "arrow.triangle.branch")
                }
                .fixedSize()
                .help("Current branch — choose another to switch")
                if git.ahead > 0 { Text("↑\(git.ahead)").help("Commits not pushed yet") }
                if git.behind > 0 { Text("↓\(git.behind)").foregroundStyle(.orange).help("Commits to pull") }
                if git.upstream.isEmpty { Text("no upstream").font(.caption).foregroundStyle(.secondary).lineLimit(1).fixedSize().help("This branch has no remote branch to push to or pull from") }
                Spacer()
                if git.isBusy { ProgressView().controlSize(.small) }
                Button { git.fetch() } label: { Image(systemName: "arrow.clockwise") }.help("Fetch: download the remote's new commits without changing your files")
                Button { git.pull() } label: { Image(systemName: "arrow.down") }.help("Pull: bring in the remote's commits (fast-forward only, never merges)")
                Button { git.push() } label: { Image(systemName: "arrow.up") }.help("Push: send your commits to the remote")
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
            .font(.caption.monospacedDigit())
        }
        .padding(8)
    }

    @ViewBuilder private var changesSection: some View {
        let staged = git.changes.filter(\.staged)
        let unstaged = git.changes.filter { !$0.staged }
        Section {
            if git.changes.isEmpty { Text("Working tree clean").foregroundStyle(.secondary) }
            ForEach(staged) { c in changeRow(c).tag(DiffSource.change(c)) }
            ForEach(unstaged) { c in changeRow(c).tag(DiffSource.change(c)) }
            if !git.changes.isEmpty {
                HStack {
                    TextField("Commit message", text: $commitMessage, axis: .vertical)
                        .lineLimit(1...4)
                        .textFieldStyle(.roundedBorder)
                        .help("Describe the change; the message is kept if the commit fails")
                    Button("Commit \(staged.count)") {
                        let message = commitMessage
                        Task { if await git.commit(message: message) { commitMessage = "" } }
                    }
                    .disabled(staged.isEmpty || commitMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .help("Commit the \(staged.count) staged file\(staged.count == 1 ? "" : "s") (stage files with ⊕ first)")
                }
                .padding(.vertical, 4)
            }
        } header: {
            HStack {
                Text("Changes")
                Spacer()
                if !git.changes.isEmpty {
                    Button("Stage all") { git.stageAll() }.buttonStyle(.link).font(.caption)
                        .help("Stage every change in this project for the next commit")
                    if !staged.isEmpty {
                        Button("Unstage all") { git.unstageAll() }.buttonStyle(.link).font(.caption)
                            .help("Take every file out of the next commit (your edits are kept)")
                    }
                }
            }
        }
    }

    private func changeRow(_ c: GitFileChange) -> some View {
        HStack(spacing: 6) {
            Text(c.code)
                .font(.caption.monospaced().bold())
                .foregroundStyle(Self.color(for: c.code))
                .frame(width: 14)
            Text((c.path as NSString).lastPathComponent).lineLimit(1)
            Text((c.path as NSString).deletingLastPathComponent).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
            Spacer(minLength: 4)
            if let a = c.added, let r = c.removed {
                Text("+\(a)").foregroundStyle(.green).font(.caption.monospacedDigit())
                Text("−\(r)").foregroundStyle(.red).font(.caption.monospacedDigit())
            }
            if c.staged { Text("staged").font(.caption2).padding(.horizontal, 4).background(.green.opacity(0.2), in: Capsule()) }
            Button { c.staged ? git.unstage(c) : git.stage(c) } label: {
                Image(systemName: c.staged ? "minus.circle" : "plus.circle")
            }
            .buttonStyle(.borderless)
            .help(c.staged ? "Unstage" : "Stage")
        }
        .contextMenu {
            Button("Open") { NSWorkspace.shared.open(URL(fileURLWithPath: git.root).appendingPathComponent(c.path)) }
            Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: git.root).appendingPathComponent(c.path)]) }
            Button("Copy Path") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(c.path, forType: .string) }
        }
    }

    @ViewBuilder private var commitsSection: some View {
        Section("Commits") {
            ForEach(git.commits) { c in
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Image(systemName: expandedCommit == c ? "chevron.down" : "chevron.right")
                            .font(.caption2).foregroundStyle(.secondary).frame(width: 10)
                        Text(c.subject).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(c.short).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                    HStack(spacing: 6) {
                        Text(c.author)
                        Text(c.date)
                        if !c.refs.isEmpty {
                            Text(c.refs).lineLimit(1).padding(.horizontal, 4).background(.blue.opacity(0.15), in: Capsule())
                        }
                    }
                    .font(.caption).foregroundStyle(.secondary).padding(.leading, 16)
                    if expandedCommit == c {
                        ForEach(commitFiles) { f in
                            HStack(spacing: 6) {
                                Text(f.path).font(.caption).lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Text("+\(f.added.map(String.init) ?? "bin")").foregroundStyle(.green)
                                Text("−\(f.removed.map(String.init) ?? "bin")").foregroundStyle(.red)
                            }
                            .font(.caption.monospacedDigit())
                            .padding(.leading, 16)
                            .contentShape(Rectangle())
                            .onTapGesture { selection = .commitFile(c, f.path) }
                        }
                        let added = commitFiles.compactMap(\.added).reduce(0, +)
                        let removed = commitFiles.compactMap(\.removed).reduce(0, +)
                        Text("\(commitFiles.count) files · +\(added) −\(removed)")
                            .font(.caption).foregroundStyle(.secondary).padding(.leading, 16)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { toggle(c) }
            }
        }
    }

    private func toggle(_ c: GitCommit) {
        if expandedCommit == c { expandedCommit = nil; return }
        expandedCommit = c
        commitFiles = []
        Task { commitFiles = await git.files(of: c) }
    }

    private func loadDiff() {
        guard let selection else { return }
        Task {
            switch selection {
            case .change(let c): diffText = await git.diff(for: c)
            case .commitFile(let c, let path): diffText = await git.diff(of: c, path: path)
            }
        }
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
}

private struct OutputText: Identifiable { let text: String; var id: String { text } }

/// Colored unified diff.
struct DiffView: View {
    let text: String
    var onClose: (() -> Void)?

    var body: some View {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).prefix(6000)
        VStack(spacing: 0) {
            HStack {
                Text("Diff").font(.caption.bold())
                Spacer()
                if let onClose { Button { onClose() } label: { Image(systemName: "xmark") }.buttonStyle(.borderless).help("Close the diff") }
            }
            .padding(.horizontal, 8).padding(.vertical, 4)
            Divider()
            ScrollView([.vertical, .horizontal]) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        Text(line.isEmpty ? " " : String(line))
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(Self.fg(line))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Self.bg(line))
                    }
                }
                .textSelection(.enabled)
                .padding(6)
            }
            .background(Color(nsColor: .textBackgroundColor))
        }
    }

    static func fg(_ l: Substring) -> Color {
        if l.hasPrefix("@@") { return .blue }
        if l.hasPrefix("diff ") || l.hasPrefix("index ") || l.hasPrefix("+++") || l.hasPrefix("---") { return .secondary }
        return .primary
    }
    static func bg(_ l: Substring) -> Color {
        if l.hasPrefix("+++") || l.hasPrefix("---") { return .clear }
        if l.hasPrefix("+") { return .green.opacity(0.15) }
        if l.hasPrefix("-") { return .red.opacity(0.15) }
        return .clear
    }
}
