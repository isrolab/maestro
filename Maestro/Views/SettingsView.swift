import SwiftUI

enum SettingsTab: String { case general, account, devices }

/// Settings: General, Account, iPhone & iPad tabs.
struct SettingsView: View {
    @AppStorage("settingsTab") private var tab = SettingsTab.general

    var body: some View {
        TabView(selection: $tab) {
            GeneralSettings()
                .tabItem { Label("General", systemImage: "gearshape") }.tag(SettingsTab.general)
            Form { AccountSection() }
                .formStyle(.grouped)
                .tabItem { Label("Account", systemImage: "person.crop.circle") }.tag(SettingsTab.account)
            Form { DevicesSection() }
                .formStyle(.grouped)
                .tabItem { Label("iPhone & iPad", systemImage: "ipad.and.iphone") }.tag(SettingsTab.devices)
        }
        // The Settings window doesn't size itself to the tallest tab (idealHeight is ignored): Account needs this.
        .frame(width: 560, height: 600)
    }
}

private struct GeneralSettings: View {
    @Environment(AppModel.self) private var model
    @AppStorage("fontSize") private var fontSize = AppModel.defaultFontSize
    @AppStorage("restoreInstances") private var restoreInstances = true
    @AppStorage("notifications") private var notifications = true
    @AppStorage("claudeExtraArgs") private var extraArgs = ""
    @AppStorage("usageBarVertical") private var verticalBar = false

    var body: some View {
        Form {
            Section("Terminals") {
                Stepper("Text size: \(Int(fontSize)) pt", value: $fontSize, in: 8...28)
                    .onChange(of: fontSize) { model.applyFontSize() }
                    .help("Terminal text size for every instance (also ⌘+ and ⌘−)")
                TextField("Extra claude arguments", text: $extraArgs, prompt: Text("e.g. --model opus --permission-mode acceptEdits"))
                    .help("Options added to the claude command of each new instance")
                Text("Added to every new instance's `claude` command.").font(.caption).foregroundStyle(.secondary)
                Toggle("Resume terminals when the app or a project opens again", isOn: $restoreInstances)
                    .help("At launch, reopen the instances that were running when you quit, in the same conversations")
            }
            Section("Usage bar") {
                Picker("Floating bar", selection: $verticalBar) {
                    Text("Horizontal").tag(false)
                    Text("Vertical").tag(true)
                }
                .pickerStyle(.segmented)
                .help("Shape of the bar that floats over other apps when no Maestro window is visible")
                Text("The bar that floats when no Maestro window is visible. Each shape remembers where you drag it. The one inside Maestro's windows is always horizontal.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Notifications") {
                Toggle("Notify when an instance finishes or needs you", isOn: $notifications)
                    .help("A macOS notification when Claude finishes a turn or asks for permission")
            }
            Section("Plan usage") {
                Toggle("Track plan usage from all my Claude Code sessions", isOn: Binding(
                    get: { model.trackingAllSessions },
                    set: { _ in model.toggleTrackAllSessions() }))
                    .help("Read plan usage from every Claude Code session on this Mac, not only Maestro's (edits ~/.claude/settings.json, with a backup)")
                Text("Session and weekly usage come from Claude Code: each instance's status line receives your plan's rate limits (Pro, Max, Ultra) and Maestro shows the latest figures. If you have your own statusLine in ~/.claude/settings.json, it still shows in Maestro's terminals.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("How instances report their status") {
                Text("Each instance runs `claude --settings` with hooks and a status line that write to \((AppPaths.events.path as NSString).abbreviatingWithTildeInPath). Your own Claude settings and hooks still apply.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

/// Sharing the usage bar's figures with the iPhone and iPad app through iCloud Drive.
private struct DevicesSection: View {
    @AppStorage(DashboardExport.defaultsKey) private var share = false
    private var export: DashboardExport { DashboardExport.shared }

    var body: some View {
        Section("iPhone & iPad") {
            Toggle("Share usage with the Maestro app on iPhone and iPad", isOn: $share)
                .onChange(of: share) { export.update() }
                .help("Every minute, write the usage bar's figures to iCloud Drive › Maestro, where the iPhone and iPad app reads them")
            if DashboardExport.iCloudDriveAvailable {
                Text("Written every minute to iCloud Drive › \(DashboardSnapshot.folderName) › \(DashboardSnapshot.fileName(for: DashboardExport.computerName)). In the app, choose that Maestro folder once.")
                    .font(.caption).foregroundStyle(.secondary)
                if share {
                    TimelineView(.periodic(from: .now, by: 10)) { ctx in
                        if let e = export.lastError {
                            Label("Last write failed: \(e)", systemImage: "exclamationmark.triangle.fill")
                                .font(.caption).foregroundStyle(.orange)
                        } else if let t = export.lastWrite {
                            Label("Written \(Fmt.since(t, now: ctx.date))", systemImage: "checkmark.circle.fill")
                                .font(.caption).foregroundStyle(.green)
                        } else {
                            Text("Not written yet (the first write comes a few seconds after launch).")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                } else if let e = export.lastError {
                    Label("Not removed yet, trying again every minute: \(e)", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.orange)
                }
                Button("Show in Finder") {
                    export.update()
                    NSWorkspace.shared.activateFileViewerSelecting([DashboardExport.file])
                }
                .help("Reveal this Mac's file in iCloud Drive")
            } else {
                Text("iCloud Drive is off on this Mac: turn it on in System Settings › Apple Account › iCloud › iCloud Drive.")
                    .font(.caption).foregroundStyle(.orange)
            }
        }
        Section("What is shared") {
            ForEach(DashboardExport.sharedItems, id: \.self) { item in
                Label(item, systemImage: "checkmark").font(.caption)
            }
            Text("Never shared: code, file contents, prompts, conversations, full folder paths. The file is in your iCloud Drive, readable by your devices signed in to the same Apple Account (and by apps you give access to it).")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
