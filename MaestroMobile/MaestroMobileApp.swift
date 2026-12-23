import SwiftUI
import UniformTypeIdentifiers

@main
struct MaestroMobileApp: App {
    @State private var store = DashboardStore()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            Group {
                if store.hasFolder { DashboardView() } else { WelcomeView() }
            }
            .environment(store)
            .onAppear { store.refresh() }
            .onChange(of: phase) { _, p in if p == .active { store.refresh() } }
            // The Macs write every minute: read again every 30 s while the app is open.
            .onReceive(Timer.publish(every: 30, on: .main, in: .common).autoconnect()) { _ in store.refresh() }
        }
    }
}

/// First launch: explain where the figures come from and pick the iCloud Drive folder.
struct WelcomeView: View {
    @Environment(DashboardStore.self) private var store
    @State private var picking = false

    var body: some View {
        VStack(spacing: 22) {
            Spacer()
            Image(systemName: "gauge.with.dots.needle.67percent").font(.system(size: 64)).foregroundStyle(.tint)
            Text("Maestro").font(.largeTitle.bold())
            Text("Your Claude plan usage, tokens and running instances, from the Maestro app on your Macs.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 12) {
                Step(n: 1, text: "On the Mac: Maestro › Settings › iPhone & iPad › Share usage (on by default).")
                Step(n: 2, text: "Here: choose the Maestro folder in iCloud Drive. Its files appear a minute after the Mac shares.")
            }
            .padding()
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
            Button { picking = true } label: {
                Label("Choose the Maestro Folder", systemImage: "folder")
                    .frame(maxWidth: 360)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            if let e = store.error { Text(e).font(.footnote).foregroundStyle(.orange) }
            Spacer()
        }
        .padding(28)
        .frame(maxWidth: 560)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { store.choose(url) }
        }
    }

    private struct Step: View {
        let n: Int
        let text: String
        var body: some View {
            HStack(alignment: .top, spacing: 10) {
                Text("\(n)").font(.callout.bold()).frame(width: 24, height: 24)
                    .background(Circle().fill(Color.accentColor.opacity(0.2)))
                Text(text).font(.callout)
            }
        }
    }
}

struct MobileSettingsView: View {
    @Environment(DashboardStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var picking = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Source") {
                    LabeledContent("Folder", value: store.folderName ?? "—")
                    if let t = store.lastRead { LabeledContent("Last read", value: MFmt.since(t)) }
                    Button("Choose Another Folder…") { picking = true }
                    Button("Forget the Folder", role: .destructive) { store.forget(); dismiss() }
                }
                Section("Macs") {
                    if store.snapshots.isEmpty { Text("None yet").foregroundStyle(.secondary) }
                    ForEach(store.snapshots, id: \.computer) { s in
                        LabeledContent(s.computer, value: "updated \(MFmt.since(s.generatedAt))")
                    }
                }
                if let a = store.account {
                    Section("Account") {
                        LabeledContent("Plan", value: a.plan)
                        if !a.name.isEmpty { LabeledContent("Name", value: a.name) }
                        LabeledContent("Email", value: a.email)
                        Link("Billing and Subscription", destination: URL(string: "https://claude.ai/settings/billing")!)
                        Link("Usage Limits on claude.ai", destination: URL(string: "https://claude.ai/settings/usage")!)
                    }
                }
                Section {
                    Text("Each Mac writes its figures to iCloud Drive › Maestro every minute while Maestro runs. Plan usage is your account's (all computers and claude.ai); tokens and activity are added up over your Macs. Signing in or out happens on the Mac (Maestro › Settings › Account).")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
                if case .success(let url) = result { store.choose(url) }
            }
        }
    }
}
