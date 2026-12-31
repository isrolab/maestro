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
                    StartButtons(layout: config.layout, columns: config.columns) { n in
                        for _ in 0..<n { guard model.newInstance(in: windowID) != nil else { break } }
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
                .id(sel.id)      // another terminal is another pane: its own header state and terminal host
        } else if config.layout == .tabs {
            TabsLayout(windowID: windowID, list: list, selected: config.selectedInstanceID)
        } else {
            PaneGrid(items: list, shape: GridShape.rows(list.count, columns: config.columns), sizes: config.gridSizes,
                     resized: { sizes in model.update(windowID) { $0.gridSizes = sizes } }) { inst in
                InstancePane(instance: inst, windowID: windowID, zoomed: false, inGridWith: list.map(\.id))
            }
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
                                Text(inst.name).font(.panelHeading).lineLimit(1)
                                if idx < 9 { Text("⌘\(idx + 1)").foregroundStyle(.tertiary).font(.panelText) }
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
                .id(current.id)
        }
    }
}

struct InstancePane: View {
    let instance: ClaudeInstance
    let windowID: UUID
    let zoomed: Bool
    /// The terminals side by side with this one, itself included; empty when it is alone (zoomed, tabs).
    var inGridWith: [UUID] = []
    @Environment(AppModel.self) private var model

    /// The terminal you type in is the one that isn't dimmed. None is when the focus is in another window, and one that
    /// needs you never is.
    nonisolated static func isDimmed(_ id: UUID, focused: UUID?, inGridWith all: [UUID], needsAttention: Bool) -> Bool {
        guard let focused, focused != id, !needsAttention else { return false }
        return all.contains(focused)
    }

    var body: some View {
        let dimmed = Self.isDimmed(instance.id, focused: model.focusedInstanceID, inGridWith: inGridWith,
                                   needsAttention: instance.needsAttention)
        VStack(alignment: .leading, spacing: 0) {
            PaneHeader(instance: instance, windowID: windowID, zoomed: zoomed)
            TerminalHost(instance: instance)
                .padding(.leading, 4)
                .background(Color(nsColor: instance.terminal.nativeBackgroundColor))
        }
        .overlay {
            Color.black.opacity(dimmed ? 0.45 : 0)
                .animation(.easeOut(duration: 0.12), value: dimmed)
                .allowsHitTesting(false)
        }
        .overlay {
            if instance.needsAttention {
                RoundedRectangle(cornerRadius: 2).strokeBorder(Color.orange, lineWidth: 2).allowsHitTesting(false)
            } else if WorkingRing.isShown(instance.status, needsAttention: instance.needsAttention) {
                WorkingRing().allowsHitTesting(false)       // over the dimming: seen on every terminal
            }
        }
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
        PaneHeaderLayout {
            StatusDot(instance: instance)
            Text(instance.name).font(.panelHeading).lineLimit(1).layoutPriority(1)
                .frame(minWidth: 40, alignment: .leading)
        } title: {
            if let title = model.usage.title(session: instance.currentSessionID) {
                Text(title).font(.panelText).foregroundStyle(.secondary).lineLimit(1)
                    .frame(minWidth: 0, alignment: .leading)
            }
        } status: {
            status
        } figures: {
            InstanceFigures(instance: instance)
        } buttons: {
            buttons
        }
        .padding(.horizontal, PaneHeaderWidth.margin).padding(.vertical, 4)
        .background(instance.needsAttention ? Color.orange.opacity(0.15) : Color(nsColor: .windowBackgroundColor))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { model.update(windowID) { $0.zoomed.toggle(); $0.selectedInstanceID = instance.id } }
        .onTapGesture { model.focus(instance) }
        .renameAlert(isPresented: $renaming, instance: instance)
        .closeConfirmation(isPresented: $confirmClose, instance: instance)
    }

    @ViewBuilder private var status: some View {
        let shared = model.conflicts(for: instance)
        if !shared.isEmpty {
            Button { showConflicts.toggle() } label: {
                ViewThatFits(in: .horizontal) {
                    Label("\(shared.count) shared file\(shared.count == 1 ? "" : "s")", systemImage: "exclamationmark.triangle.fill")
                        .lineLimit(1).fixedSize()
                    Label("\(shared.count)", systemImage: "exclamationmark.triangle.fill")
                        .lineLimit(1).fixedSize()
                }
                .font(.panelText).foregroundStyle(.orange)
            }
            .buttonStyle(.borderless)
            .help("Another instance changed the same file in the last 10 minutes")
            .popover(isPresented: $showConflicts) { ConflictList(conflicts: shared, instance: instance) }
        }
        if let failure = instance.failure {
            Label("Stopped: \(failure)", systemImage: "exclamationmark.octagon.fill")
                .font(.panelText).foregroundStyle(.red).lineLimit(1)
                .help(instance.lastMessage ?? failure)
        } else if instance.needsAttention, let msg = instance.lastMessage {
            Text(msg).font(.panelText).foregroundStyle(.orange).lineLimit(1)
                .help(msg)
        } else if instance.status == .waiting || instance.status == .idle {
            TimelineView(.periodic(from: .now, by: 30)) { ctx in
                let t = ctx.date.timeIntervalSince(instance.statusSince)
                ViewThatFits(in: .horizontal) {
                    Text("Waiting for you · \(Fmt.duration(t))").fixedSize()
                    Text("Waiting \(Fmt.duration(t))").fixedSize()
                }
                .font(.panelText.monospacedDigit()).lineLimit(1)
                .foregroundStyle(t > 600 ? .orange : .secondary)
            }
        } else {
            Text(instance.status.label).font(.panelText).foregroundStyle(.secondary).lineLimit(1).fixedSize()
        }
    }

    @ViewBuilder private var buttons: some View {
        Button {
            model.update(windowID) { $0.zoomed.toggle(); $0.selectedInstanceID = instance.id }
        } label: { Image(systemName: zoomed ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") }
            .accessibilityLabel(zoomed ? "Back to all panes" : "Zoom this pane")
            .buttonStyle(.borderless)
            .help(zoomed ? "Back to all panes" : "Zoom this pane")
        InstanceMenu(instance: instance, renaming: $renaming, confirmClose: $confirmClose)
        Button {
            if model.asksBeforeClosing(instance) { confirmClose = true } else { model.close(instance) }
        } label: { Image(systemName: "xmark") }
            .accessibilityLabel("Close \(instance.name)")
            .buttonStyle(.borderless)
            .help("Close this instance (asks first when there is a conversation or work under way)")
    }
}

/// `PaneFigures` of an instance; a view of its own, so that a new CPU reading doesn't redraw the whole header.
private struct InstanceFigures: View {
    let instance: ClaudeInstance
    @Environment(AppModel.self) private var model

    var body: some View {
        let lines = model.live.byID[instance.currentSessionID]
        PaneFigures(tokens: model.usage.totals(sessions: instance.sessionIDs).tokens,
                    context: instance.contextPercent,
                    compactions: model.usage.compactions(sessions: [instance.currentSessionID]),
                    cpu: instance.cpuPercent, memory: instance.memoryBytes,
                    linesAdded: lines?.linesAdded ?? 0, linesRemoved: lines?.linesRemoved ?? 0)
    }
}

/// How full the context window is; orange then red (`UsageLevel`: 75%, 90%) as automatic compaction gets close.
struct ContextGauge: View {
    /// nil until Claude Code has reported it.
    let percent: Double?
    let compactions: Int

    var body: some View {
        let level = UsageLevel(percent: percent ?? 0)
        let full = percent.map { "\(Int($0))%" }
        let color = level.color(normal: .secondary)
        HStack(spacing: 3) {
            ZStack {
                Circle().stroke(Color.secondary.opacity(0.25), lineWidth: 2.5)
                Circle().trim(from: 0, to: min(percent ?? 0, 100) / 100)
                    .stroke(color == .secondary ? Color.accentColor : color, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 12, height: 12)
            Text(full ?? "—").font(.panelText.monospacedDigit()).foregroundStyle(color)
            if compactions > 0 {
                Text("⟲\(compactions)").font(.panelText.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Context window")
        .accessibilityValue((full.map { "\($0) full" } ?? "not known yet") + (compactions > 0 ? ", compacted \(compactions) time\(compactions == 1 ? "" : "s")" : ""))
        .help((full.map { "Context window \($0) full" } ?? "Context window: not known until Claude's first answer")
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
            Text("Also changed by another instance").font(.panelHeading)
            ForEach(conflicts) { c in
                VStack(alignment: .leading, spacing: 2) {
                    Text(ProjectPath.relative(c.file, to: instance.cwd).flatMap { $0.isEmpty ? nil : $0 } ?? c.file)
                        .font(.panelText.monospaced())
                    HStack {
                        ForEach(c.instances.filter { $0.id != instance.id }, id: \.id) { other in
                            Button("\(other.name) · \(Fmt.since(other.time))") {
                                if let i = model.instances.first(where: { $0.id == other.id }) { model.focus(i) }
                            }
                            .buttonStyle(.link)
                            .help("Go to \(other.name)")
                        }
                    }
                    .font(.panelText)
                }
            }
            Text("Edits in the last 10 minutes. Check the file before one overwrites the other's changes.")
                .font(.panelText).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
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
            Button("Restart (Resume Conversation)…") { model.restart(instance) }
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
                 ? "Claude is still working in it. The conversation stays saved: resume it from Activity › Sessions."
                 : "The conversation stays saved: resume it from Activity › Sessions.")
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
        Self.attach(instance.terminal, to: v)
        return v
    }

    func updateNSView(_ v: NSView, context: Context) { Self.attach(instance.terminal, to: v) }

    /// A container shows one terminal: another one left under or over it would hide the one you type in.
    static func attach(_ t: NSView, to container: NSView) {
        for other in container.subviews where other !== t { other.removeFromSuperview() }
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
