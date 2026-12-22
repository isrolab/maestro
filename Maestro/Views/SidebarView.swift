import SwiftUI

struct SidebarView: View {
    let windowID: UUID
    @Environment(AppModel.self) private var model

    var body: some View {
        let here = model.instances(in: windowID)
        let elsewhere = model.instances.filter { $0.windowID != windowID && model.openWindows.contains($0.windowID ?? UUID()) }
        let unplaced = model.unplacedInstances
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
                        ForEach(unplaced) { inst in
                            InstanceRow(instance: inst, windowID: windowID)
                                .contextMenu { Button("Bring Here") { model.move(inst, to: windowID) } }
                        }
                        Button("Bring all here") { for i in unplaced { model.move(i, to: windowID) } }
                            .buttonStyle(.link)
                    }
                }
            }
            .listStyle(.sidebar)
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
        .contentShape(Rectangle())
        .onTapGesture {
            if instance.windowID == nil || !model.openWindows.contains(instance.windowID!) { model.move(instance, to: windowID) }
            model.focus(instance)
        }
        .contextMenu {
            Button("Rename…") { renaming = true }
            Button("Move Here") { model.move(instance, to: windowID) }.disabled(instance.windowID == windowID)
            Button("Restart (Resume Conversation)") { model.restart(instance) }
            Divider()
            Button("Close Instance…", role: .destructive) { confirmClose = true }
        }
        .renameAlert(isPresented: $renaming, instance: instance)
        .closeConfirmation(isPresented: $confirmClose, instance: instance)
    }

    private func subtitle(_ u: UsageTotals) -> String {
        let waiting = instance.status == .waiting || instance.status == .idle
        var parts = [waiting ? "Waiting for you · \(Fmt.duration(Date().timeIntervalSince(instance.statusSince)))"
                             : instance.status.label + " " + Fmt.since(instance.statusSince)]
        if !model.conflicts(for: instance).isEmpty { parts.insert("⚠ shared file", at: 0) }
        if u.messages > 0 { parts.append(Fmt.tokens(u.tokens) + " tok") }
        return parts.joined(separator: " · ")
    }
}

private struct SidebarFooter: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let sys = model.system
        let fiveH = model.usage.totals(since: Date().addingTimeInterval(-5 * 3600))
        let today = model.usage.totals(since: Calendar.current.startOfDay(for: Date()))
        let working = model.instances.filter { $0.status == .working }.count
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("\(model.instances.count) instances")
                Spacer()
                Text("\(working) working").foregroundStyle(.secondary)
            }
            PlanUsageCompact()
            HStack {
                Text("Today \(Fmt.tokens(today.tokens)) tok")
                Spacer()
                Text("5h \(Fmt.tokens(fiveH.tokens))").foregroundStyle(.secondary)
            }
            .help("Tokens today and in the last 5 hours, from your transcripts")
            HStack {
                Text("RAM \(Int(sys.memoryFraction * 100))%")
                Spacer()
                Text(String(format: "Load %.1f / %d", sys.load1, sys.cores)).foregroundStyle(.secondary)
            }
            if let w = sys.warning {
                Label(w + " — think twice before adding instances", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.caption.monospacedDigit())
        .padding(10)
    }
}
