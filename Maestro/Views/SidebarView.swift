import SwiftUI

struct SidebarView: View {
    let windowID: UUID
    @Environment(AppModel.self) private var model

    var body: some View {
        let here = model.instances(in: windowID)
        // A dashboard window shows no terminals: its instances are listed under "This window" here, and under
        // "Not in a window" in the other windows, where they can be brought back. Never both in one sidebar.
        let isDashboard = model.config(windowID).role == .dashboard
        let unplaced = model.unplacedInstances.filter { $0.windowID != windowID }
        let elsewhere = model.instances.filter { i in
            i.windowID != windowID && !unplaced.contains { $0.id == i.id }
        }
        VStack(spacing: 0) {
            List {
                Section("This window") {
                    if here.isEmpty { Text("None yet — ⌘T").foregroundStyle(.secondary) }
                    ForEach(here) { InstanceRow(instance: $0, windowID: windowID) }
                }
                if !elsewhere.isEmpty {
                    Section("Other windows") {
                        ForEach(elsewhere) { InstanceRow(instance: $0, windowID: windowID) }
                    }
                }
                if !unplaced.isEmpty {
                    Section("Not in a window") {
                        ForEach(unplaced) { InstanceRow(instance: $0, windowID: windowID) }
                        if !isDashboard {
                            Button("Bring all here") { for i in unplaced { model.move(i, to: windowID) } }
                                .buttonStyle(.link)
                                .help("Show these instances in this window")
                        }
                    }
                }
            }
            // The sidebar style draws with window vibrancy, which snapshots can't capture (the list came out empty).
            .modifier(SidebarListStyle())
            Divider()
            SidebarFooter()
        }
    }
}

private struct InstanceRow: View {
    let instance: ClaudeInstance
    let windowID: UUID
    @Environment(AppModel.self) private var model
    @State private var renaming = false
    @State private var confirmClose = false

    var body: some View {
        let usage = model.usage.totals(sessions: instance.sessionIDs)
        HStack(spacing: 8) {
            StatusDot(instance: instance)
            VStack(alignment: .leading, spacing: 1) {
                Text(instance.name).lineLimit(1)
                Text(subtitle(usage)).font(.caption).foregroundStyle(instance.needsAttention ? .orange : .secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .help("Click to go to \(instance.name); right-click to rename, move, restart or close")
        .contentShape(Rectangle())
        .onTapGesture {
            // An instance you can't see comes to this window, unless this one is a dashboard (no terminals).
            let hidden = model.unplacedInstances.contains { $0.id == instance.id }
            if hidden && model.config(windowID).role == .terminals { model.move(instance, to: windowID) }
            model.focus(instance)
        }
        .contextMenu {
            Button("Rename…") { renaming = true }
            Button("Move Here") { model.move(instance, to: windowID) }
                .disabled(instance.windowID == windowID || model.config(windowID).role == .dashboard)
            Button("Restart (Resume Conversation)") { model.restart(instance) }
            Divider()
            Button("Close Instance…", role: .destructive) { confirmClose = true }
        }
        .renameAlert(isPresented: $renaming, instance: instance)
        .closeConfirmation(isPresented: $confirmClose, instance: instance)
    }

    private func subtitle(_ u: UsageTotals) -> String {
        let waiting = instance.status == .waiting || instance.status == .idle
        var parts = [instance.failure.map { "Stopped: \($0)" } ?? (waiting ? "Waiting for you · \(Fmt.duration(Date().timeIntervalSince(instance.statusSince)))"
                             : instance.status.label + " " + Fmt.since(instance.statusSince))]
        if !model.conflicts(for: instance).isEmpty { parts.insert("⚠ shared file", at: 0) }
        if u.messages > 0 { parts.append(Fmt.tokens(u.tokens) + " tok") }
        return parts.joined(separator: " · ")
    }
}

/// Instance counts and the memory warning. Plan usage, tokens and CPU / RAM figures are in the usage bar.
private struct SidebarFooter: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let working = model.instances.filter { $0.status == .working }.count
        let waiting = model.instances.filter(\.needsAttention).count
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("\(model.instances.count) instances")
                Spacer()
                Text("\(working) working").foregroundStyle(.secondary)
                if waiting > 0 { Text("· \(waiting) waiting").foregroundStyle(.orange) }
            }
            .help("All instances in every window; working = Claude is busy, waiting = it needs you")
            if let w = model.system.warning {
                Label(w + " — think twice before adding instances", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.caption.monospacedDigit())
        .padding(10)
    }
}

private struct SidebarListStyle: ViewModifier {
    func body(content: Content) -> some View {
        if LaunchOptions.isSnapshotting {
            content.listStyle(.inset).scrollContentBackground(.hidden)
        } else {
            content.listStyle(.sidebar)
        }
    }
}
