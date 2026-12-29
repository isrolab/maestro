import SwiftUI

struct TerminalArea: View {
    let windowID: UUID
    @Environment(AppModel.self) private var model

    var body: some View {
        let config = model.config(windowID)
        let list = model.instances(in: windowID)
        if list.isEmpty {
            ContentUnavailableView {
                Label("No Claude instance in this window", systemImage: "terminal")
            } description: {
                Text("Each instance is a full `claude` terminal in \(((config.projectPath ?? "") as NSString).lastPathComponent), like your Terminal windows.")
            } actions: {
                VStack(spacing: 12) {
                    HStack {
                        ForEach([1, 2, 4, 6], id: \.self) { n in
                            Button("Start \(n)") { for _ in 0..<n { model.newInstance(in: windowID) } }
                                .help("Start \(n) Claude instance\(n == 1 ? "" : "s") in this project")
                        }
                    }
                    if !model.unplacedInstances.isEmpty {
                        Button("Bring \(model.unplacedInstances.count) running instance(s) here") {
                            for i in model.unplacedInstances { model.move(i, to: windowID) }
                        }
                        .help("Instances whose window is closed or shows the dashboard: show them in this window")
                    }
                }
            }
        } else if config.zoomed, let sel = list.first(where: { $0.id == config.selectedInstanceID }) {
            InstancePane(instance: sel, windowID: windowID, zoomed: true)
        } else if config.layout == .tabs {
            TabsLayout(windowID: windowID, list: list, selected: config.selectedInstanceID)
        } else {
            GridLayout(windowID: windowID, list: list, columns: config.columns)
        }
    }
}

private struct GridLayout: View {
    let windowID: UUID
    let list: [ClaudeInstance]
    let columns: Int

    var body: some View {
        let cols = columns > 0 ? columns : Self.autoColumns(list.count)
        let rows = stride(from: 0, to: list.count, by: cols).map { Array(list[$0..<min($0 + cols, list.count)]) }
        // Split views give draggable dividers between panes.
        VSplitView {
            ForEach(rows.indices, id: \.self) { r in
                HSplitView {
                    ForEach(rows[r]) { inst in
                        InstancePane(instance: inst, windowID: windowID, zoomed: false)
                            .frame(minWidth: 260, minHeight: 160)
                    }
                }
            }
        }
    }

    static func autoColumns(_ n: Int) -> Int {
        switch n {
        case 0...1: 1
        case 2: 2
        case 3...4: 2
        case 5...6: 3
        case 7...9: 3
        default: 4
        }
    }
}

private struct TabsLayout: View {
    let windowID: UUID
    let list: [ClaudeInstance]
    let selected: UUID?
    @Environment(AppModel.self) private var model

    var body: some View {
        let current = list.first { $0.id == selected } ?? list[0]
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { idx, inst in
                        Button {
                            model.update(windowID) { $0.selectedInstanceID = inst.id }
                            model.focus(inst)
                        } label: {
                            HStack(spacing: 6) {
                                StatusDot(instance: inst)
                                Text(inst.name).lineLimit(1)
                                if idx < 9 { Text("⌘\(idx + 1)").foregroundStyle(.tertiary).font(.caption) }
                            }
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(inst.id == current.id ? Color.accentColor.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 6))
                        }
                        .buttonStyle(.plain)
                        .help("\(inst.name): \(inst.status.label)" + (idx < 9 ? " (⌘\(idx + 1))" : ""))
                    }
                }
                .padding(6)
            }
            Divider()
            InstancePane(instance: current, windowID: windowID, zoomed: false)
        }
    }
}

struct InstancePane: View {
    let instance: ClaudeInstance
    let windowID: UUID
    let zoomed: Bool
    @Environment(AppModel.self) private var model

    var body: some View {
        let isFocused = model.focusedInstanceID == instance.id
        VStack(spacing: 0) {
            PaneHeader(instance: instance, windowID: windowID, zoomed: zoomed)
            TerminalHost(instance: instance)
                .padding(.leading, 4)
                .background(Color(nsColor: instance.terminal.nativeBackgroundColor))
        }
        .overlay(
            RoundedRectangle(cornerRadius: 2)
                .strokeBorder(instance.needsAttention ? Color.orange : (isFocused ? Color.accentColor.opacity(0.7) : .clear),
                              lineWidth: instance.needsAttention ? 2 : 1)
                .allowsHitTesting(false)
        )
    }
}

private struct PaneHeader: View {
    let instance: ClaudeInstance
    let windowID: UUID
    let zoomed: Bool
    @Environment(AppModel.self) private var model
    @State private var renaming = false
    @State private var newName = ""
    @State private var confirmClose = false
    @State private var showConflicts = false

    var body: some View {
        let usage = model.usage.totals(sessions: instance.sessionIDs)
        HStack(spacing: 8) {
            StatusDot(instance: instance)
            // In a narrow pane the title, then the name, get truncated; the figures on the right never wrap.
            Text(instance.name).font(.callout.weight(.semibold)).lineLimit(1).layoutPriority(1)
                .frame(minWidth: 70, alignment: .leading)
            if let title = model.usage.title(session: instance.currentSessionID) {
                Text(title).font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            let shared = model.conflicts(for: instance)
            if !shared.isEmpty {
                Button { showConflicts.toggle() } label: {
                    ViewThatFits(in: .horizontal) {
                        Label("\(shared.count) shared file\(shared.count == 1 ? "" : "s")", systemImage: "exclamationmark.triangle.fill")
                            .lineLimit(1).fixedSize()
                        Label("\(shared.count)", systemImage: "exclamationmark.triangle.fill")
                            .lineLimit(1).fixedSize()
                    }
                    .font(.caption).foregroundStyle(.orange)
                }
                .buttonStyle(.borderless)
                .help("Another instance changed the same file in the last 10 minutes")
                .popover(isPresented: $showConflicts) { ConflictList(conflicts: shared, instance: instance) }
            }
            if let failure = instance.failure {
                Label("Stopped: \(failure)", systemImage: "exclamationmark.octagon.fill")
                    .font(.caption).foregroundStyle(.red).lineLimit(1).fixedSize()
                    .help(instance.lastMessage ?? failure)
            } else if instance.needsAttention, let msg = instance.lastMessage {
                Text(msg).font(.caption).foregroundStyle(.orange).lineLimit(1)
                    .help(msg)
            } else if instance.status == .waiting || instance.status == .idle {
                TimelineView(.periodic(from: .now, by: 30)) { ctx in
                    let t = ctx.date.timeIntervalSince(instance.statusSince)
                    Text("Waiting for you · \(Fmt.duration(t))").font(.caption.monospacedDigit())
                        .foregroundStyle(t > 600 ? .orange : .secondary)
                        .lineLimit(1).fixedSize()
                }
            } else {
                Text(instance.status.label).font(.caption).foregroundStyle(.secondary).lineLimit(1).fixedSize()
            }
            let lines = model.live.byID[instance.currentSessionID]
            if let lines, lines.linesAdded + lines.linesRemoved > 0 {
                Text("+\(lines.linesAdded) −\(lines.linesRemoved)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .lineLimit(1).fixedSize()
                    .help("Lines added and removed by Claude in this session")
            }
            if usage.messages > 0 {
                Text("\(Fmt.tokens(usage.tokens)) tok").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .lineLimit(1).fixedSize()
                    .help("Tokens used by this instance's sessions")
            }
            if let ctx = instance.contextPercent {
                ContextGauge(percent: ctx, compactions: model.usage.compactions(sessions: [instance.currentSessionID]))
            }
            Button {
                model.update(windowID) { $0.zoomed.toggle(); $0.selectedInstanceID = instance.id }
            } label: { Image(systemName: zoomed ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") }
                .accessibilityLabel(zoomed ? "Back to all panes" : "Zoom this pane")
                .buttonStyle(.borderless)
                .help(zoomed ? "Back to all panes" : "Zoom this pane")
            InstanceMenu(instance: instance, renaming: $renaming, confirmClose: $confirmClose)
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(instance.needsAttention ? Color.orange.opacity(0.15) : Color(nsColor: .windowBackgroundColor))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { model.update(windowID) { $0.zoomed.toggle(); $0.selectedInstanceID = instance.id } }
        .onTapGesture { model.focus(instance) }
        .renameAlert(isPresented: $renaming, instance: instance)
        .closeConfirmation(isPresented: $confirmClose, instance: instance)
    }
}

/// How full the context window is; orange then red (`UsageLevel`: 75%, 90%) as automatic compaction gets close.
struct ContextGauge: View {
    let percent: Double
    let compactions: Int

    var body: some View {
        let level = UsageLevel(percent: percent)
        let color = level.color(normal: .secondary)
        HStack(spacing: 3) {
            ZStack {
                Circle().stroke(Color.secondary.opacity(0.25), lineWidth: 2.5)
                Circle().trim(from: 0, to: min(percent, 100) / 100)
                    .stroke(color == .secondary ? Color.accentColor : color, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 12, height: 12)
            Text("\(Int(percent))%").font(.caption.monospacedDigit()).foregroundStyle(color)
            if compactions > 0 {
                Text("⟲\(compactions)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Context window")
        .accessibilityValue("\(Int(percent))% full" + (compactions > 0 ? ", compacted \(compactions) time\(compactions == 1 ? "" : "s")" : ""))
        .help("Context window \(Int(percent))% full"
              + (level != .normal ? " — Claude Code compacts the conversation automatically when it's nearly full; /compact now lets you choose what to keep" : "")
              + (compactions > 0 ? "\nCompacted \(compactions) time\(compactions == 1 ? "" : "s") in this session" : ""))
    }
}

/// The files an instance shares with others, from the pane header.
private struct ConflictList: View {
    let conflicts: [AppModel.FileConflict]
    let instance: ClaudeInstance
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Also changed by another instance").font(.headline)
            ForEach(conflicts) { c in
                VStack(alignment: .leading, spacing: 2) {
                    Text(ProjectPath.relative(c.file, to: instance.cwd).flatMap { $0.isEmpty ? nil : $0 } ?? c.file)
                        .font(.callout.monospaced())
                    HStack {
                        ForEach(c.instances.filter { $0.id != instance.id }, id: \.id) { other in
                            Button("\(other.name) · \(Fmt.since(other.time))") {
                                if let i = model.instances.first(where: { $0.id == other.id }) { model.focus(i) }
                            }
                            .buttonStyle(.link)
                            .help("Go to \(other.name)")
                        }
                    }
                    .font(.caption)
                }
            }
            Text("Edits in the last 10 minutes. Check the file before one overwrites the other's changes.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(width: 320)
    }
}

struct InstanceMenu: View {
    let instance: ClaudeInstance
    @Binding var renaming: Bool
    @Binding var confirmClose: Bool
    @Environment(AppModel.self) private var model

    var body: some View {
        Menu {
            Button("Rename…") { renaming = true }
            Menu("Move to Window") {
                ForEach(Array(model.openWindows).sorted { $0.uuidString < $1.uuidString }, id: \.self) { w in
                    Button(model.windowTitle(w) + (w == instance.windowID ? " (current)" : "")) { model.move(instance, to: w) }
                        .disabled(w == instance.windowID)
                }
            }
            Button("Restart (Resume Conversation)") { model.restart(instance) }
            Divider()
            Button("Copy Session ID") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(instance.currentSessionID, forType: .string)
            }
            Button("Reveal Folder in Finder") { NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: instance.cwd) }
            Divider()
            Button("Close Instance…", role: .destructive) { confirmClose = true }
        } label: { Image(systemName: "ellipsis.circle") }
            .accessibilityLabel("Instance actions")
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Rename, restart, move to another window, copy the session ID, reveal the folder, close")
    }
}

extension View {
    func renameAlert(isPresented: Binding<Bool>, instance: ClaudeInstance) -> some View {
        modifier(RenameAlert(isPresented: isPresented, instance: instance))
    }
    func closeConfirmation(isPresented: Binding<Bool>, instance: ClaudeInstance) -> some View {
        modifier(CloseConfirmation(isPresented: isPresented, instance: instance))
    }
}

private struct RenameAlert: ViewModifier {
    @Binding var isPresented: Bool
    let instance: ClaudeInstance
    @State private var name = ""
    func body(content: Content) -> some View {
        content.alert("Rename instance", isPresented: $isPresented) {
            TextField("Name", text: $name)
            Button("Rename") {
                if !name.isEmpty { instance.name = name; AppModel.shared.saveInstances() }
            }
            Button("Cancel", role: .cancel) {}
        }
        .onChange(of: isPresented) { if isPresented { name = instance.name } }
    }
}

private struct CloseConfirmation: ViewModifier {
    @Binding var isPresented: Bool
    let instance: ClaudeInstance
    func body(content: Content) -> some View {
        content.confirmationDialog("Close \(instance.name)?", isPresented: $isPresented) {
            Button("Close Instance", role: .destructive) { AppModel.shared.close(instance) }
        } message: {
            Text(instance.status == .working
                 ? "Claude is still working in it. The conversation stays saved; you can resume it with claude --resume."
                 : "The conversation stays saved; you can resume it with claude --resume.")
        }
    }
}

struct StatusDot: View {
    let instance: ClaudeInstance
    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 8, height: 8)
            .overlay(Circle().stroke(Color.primary.opacity(0.15)))
            .help(instance.failure.map { "Stopped: \($0)" } ?? instance.status.label)
            .accessibilityLabel(instance.failure.map { "Stopped: \($0)" } ?? instance.status.label)
    }
    private var color: Color {
        if instance.failure != nil { return .red }
        if instance.needsAttention { return .orange }
        switch instance.status {
        case .working: return .green
        case .waiting: return .orange
        case .idle: return .gray
        case .starting: return .blue
        case .shell, .exited: return .secondary.opacity(0.4)
        }
    }
}

/// Hosts an instance's terminal view; the same view moves between panes and windows.
struct TerminalHost: NSViewRepresentable {
    let instance: ClaudeInstance

    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        attach(to: v)
        return v
    }

    func updateNSView(_ v: NSView, context: Context) { attach(to: v) }

    private func attach(to container: NSView) {
        let t = instance.terminal
        guard t.superview !== container else { return }
        t.removeFromSuperview()
        t.frame = container.bounds
        t.autoresizingMask = [.width, .height]
        container.addSubview(t)
    }

    static func dismantleNSView(_ v: NSView, coordinator: ()) {
        // Detach only; the terminal and its process keep running.
        v.subviews.forEach { $0.removeFromSuperview() }
    }
}
