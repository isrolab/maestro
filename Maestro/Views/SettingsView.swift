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
    @AppStorage("fontSize") private var fontSize = 13.0
    @AppStorage("restoreInstances") private var restoreInstances = true
    @AppStorage("notifications") private var notifications = true
    @AppStorage("claudeExtraArgs") private var extraArgs = ""

    var body: some View {
        Form {
            Section("Terminals") {
                Stepper("Text size: \(Int(fontSize)) pt", value: $fontSize, in: 8...28)
                    .onChange(of: fontSize) { model.applyFontSize() }
                    .help("Terminal text size for every instance (also ⌘+ and ⌘−)")
                TextField("Extra claude arguments", text: $extraArgs, prompt: Text("e.g. --model opus --permission-mode acceptEdits"))
                    .help("Options added to the claude command of each new instance")
                Text("Added to every new instance's `claude` command.").font(.caption).foregroundStyle(.secondary)
                Toggle("Resume running instances when the app opens again", isOn: $restoreInstances)
                    .help("At launch, reopen the instances that were running when you quit, in the same conversations")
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
    @AppStorage(DashboardExport.defaultsKey) private var share = true

    var body: some View {
        Section("iPhone & iPad") {
            Toggle("Share usage with the Maestro app on iPhone and iPad", isOn: $share)
                .onChange(of: share) { _, on in on ? DashboardExport.shared.write() : DashboardExport.shared.removeFile() }
                .help("Every minute, write the usage bar's figures to iCloud Drive › Maestro, where the iPhone and iPad app reads them")
            if DashboardExport.iCloudDriveAvailable {
                Text("Written every minute to iCloud Drive › \(DashboardSnapshot.folderName) › \(DashboardSnapshot.fileName(for: DashboardExport.computerName)): plan usage, tokens, top models and projects, running instances, CPU and RAM. No code, prompts or conversations. In the app, choose that Maestro folder once.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Show in Finder") {
                    DashboardExport.shared.write()
                    NSWorkspace.shared.activateFileViewerSelecting([DashboardExport.file])
                }
                .help("Reveal this Mac's file in iCloud Drive")
            } else {
                Text("iCloud Drive is off on this Mac: turn it on in System Settings › Apple Account › iCloud › iCloud Drive.")
                    .font(.caption).foregroundStyle(.orange)
            }
        }
    }
}

enum Fmt {
    static func tokens(_ n: Int) -> String {
        let d = Double(n)
        switch d {
        case 1_000_000_000...: return String(format: "%.2fB", d / 1e9)
        case 1_000_000...: return String(format: "%.1fM", d / 1e6)
        case 1_000...: return String(format: "%.1fk", d / 1e3)
        default: return "\(n)"
        }
    }

    /// 42 s, 12 min, 1 h 05, 2 d 3 h
    static func duration(_ t: TimeInterval) -> String {
        let s = Int(max(0, t))
        if s < 60 { return "\(s) s" }
        if s < 3600 { return "\(s / 60) min" }
        if s < 86400 { return String(format: "%d h %02d", s / 3600, (s % 3600) / 60) }
        return "\(s / 86400) d \((s % 86400) / 3600) h"
    }

    /// Live countdown in hours, even past a day: 76:12:09
    static func hoursCountdown(_ t: TimeInterval) -> String {
        let s = Int(max(0, t))
        return String(format: "%02d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
    }

    /// Live countdown: 3d 04:12:09 or 04:12:09
    static func countdown(_ t: TimeInterval) -> String {
        let s = Int(max(0, t))
        let d = s / 86400, h = (s % 86400) / 3600, m = (s % 3600) / 60, sec = s % 60
        return (d > 0 ? "\(d)d " : "") + String(format: "%02d:%02d:%02d", h, m, sec)
    }

    static func percent(_ f: Double) -> String { String(format: "%.0f%%", f * 100) }

    static func bytes(_ b: UInt64) -> String {
        b == 0 ? "—" : ByteCountFormatter.string(fromByteCount: Int64(b), countStyle: .memory)
    }

    static func since(_ d: Date, now: Date = Date()) -> String {
        let s = Int(now.timeIntervalSince(d))
        switch s {
        case ..<5: return "now"
        case ..<60: return "\(s)s ago"
        case ..<3600: return "\(s / 60)m ago"
        case ..<86400: return "\(s / 3600)h ago"
        default: return "\(s / 86400)d ago"
        }
    }
}
