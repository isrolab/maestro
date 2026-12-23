import SwiftUI
import SwiftTerm

/// Links to the account pages on claude.ai.
enum AccountLinks {
    static let billing = URL(string: "https://claude.ai/settings/billing")!
    static let usage = URL(string: "https://claude.ai/settings/usage")!
    static let profile = URL(string: "https://claude.ai/settings/profile")!
    static let pricing = URL(string: "https://claude.com/pricing")!
}

/// Full account details and actions (Settings › Account).
struct AccountSection: View {
    @Environment(AppModel.self) private var model
    @State private var confirmSignOut = false
    @State private var signingIn = false

    var body: some View {
        let account = model.account
        Section {
            if let i = account.info {
                if i.loggedIn {
                    row("Name", i.name)
                    row("Email", i.email, copy: true)
                    row("Plan", account.planLabel + (i.planTier.isEmpty ? "" : "  ·  \(i.planTier)"))
                    if let price = account.listPrice {
                        LabeledContent("List price") {
                            Text(price).textSelection(.enabled)
                        }
                        .help("Public price on claude.com/pricing, not your bill: taxes, yearly billing and extra usage change it. See Billing on claude.ai")
                    }
                    row("Organization", i.organization)
                    row("Role", i.role.capitalized)
                    row("Signed in with", Self.method(i.authMethod))
                    if let d = i.subscriptionCreated { row("Subscriber since", d.formatted(date: .long, time: .omitted)) }
                    if let d = i.accountCreated { row("Account created", d.formatted(date: .long, time: .omitted)) }
                    if let extra = i.extraUsage {
                        row("Extra usage", extra ? "On: you can keep working past your limits, billed separately" : "Off: work stops at your plan's limits")
                    }
                    if let d = i.loginExpiresAt {
                        LabeledContent("Login valid until") {
                            Text(d.formatted(date: .long, time: .shortened))
                                .foregroundStyle(d.timeIntervalSinceNow < 3 * 86400 ? .orange : .primary)
                        }
                        .help("After this date Claude Code asks you to sign in again")
                    }
                } else {
                    Text("Claude Code is signed out on this Mac. Instances can't talk to Claude until you sign in.")
                        .foregroundStyle(.orange)
                }
            } else if let e = account.error {
                Text(e).font(.caption).foregroundStyle(.orange).textSelection(.enabled)
            } else {
                ProgressView().controlSize(.small)
            }
            if let e = account.actionError {
                Text(e).font(.caption).foregroundStyle(.orange).textSelection(.enabled)
            }
            HStack {
                if account.info?.loggedIn == true {
                    Button("Sign Out…") { confirmSignOut = true }
                        .help("Sign Claude Code out on this Mac (all sessions, in Maestro and elsewhere)")
                    Button("Switch Account…") { signingIn = true }
                        .help("Sign in with another Claude account; it replaces the current one")
                } else {
                    Button("Sign In…") { signingIn = true }
                        .buttonStyle(.borderedProminent)
                        .help("Sign Claude Code in: your browser opens claude.ai to approve")
                }
                Spacer()
                Button { model.account.refresh() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless)
                    .disabled(account.isLoading)
                    .help("Read the account again")
                Menu("claude.ai") {
                    Button("Billing and Subscription") { NSWorkspace.shared.open(AccountLinks.billing) }
                    Button("Usage Limits") { NSWorkspace.shared.open(AccountLinks.usage) }
                    Button("Profile") { NSWorkspace.shared.open(AccountLinks.profile) }
                    Divider()
                    Button("Plans and Prices") { NSWorkspace.shared.open(AccountLinks.pricing) }
                }
                .fixedSize()
                .help("Open your account pages on claude.ai: change or cancel the plan, invoices, limits, profile")
            }
        } header: {
            Text("Account")
        } footer: {
            Text("The account Claude Code uses on this Mac, shared by every Claude Code session here. Prices aren't reported by Claude Code: the list price comes from claude.com/pricing.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .alert("Sign out of Claude Code?", isPresented: $confirmSignOut) {
            Button("Sign Out", role: .destructive) { model.account.signOut() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Every Claude Code session on this Mac, in Maestro and in your terminals, loses access until you sign in again. Your conversations are kept.")
        }
        .sheet(isPresented: $signingIn) { SignInSheet() }
    }

    private func row(_ label: String, _ value: String, copy: Bool = false) -> some View {
        LabeledContent(label) {
            HStack(spacing: 6) {
                Text(value.isEmpty ? "—" : value).textSelection(.enabled)
                if copy && !value.isEmpty {
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(value, forType: .string)
                    } label: { Image(systemName: "doc.on.doc") }
                        .buttonStyle(.borderless)
                        .help("Copy")
                }
            }
        }
    }

    static func method(_ m: String) -> String {
        switch m {
        case "claude.ai": "Claude account (subscription)"
        case "api_key": "API key (Console, pay as you go)"
        case "api_key_helper": "API key helper"
        case "oauth_token": "Long-lived token (CLAUDE_CODE_OAUTH_TOKEN)"
        case "third_party": "Cloud provider (Bedrock, Vertex…)"
        case "", "none": "—"
        default: m
        }
    }
}

/// One line at the top of the Usage panel: plan, name, and the account menu.
struct AccountSummary: View {
    @Environment(AppModel.self) private var model
    @State private var confirmSignOut = false
    @State private var signingIn = false

    var body: some View {
        let account = model.account
        HStack(spacing: 8) {
            Image(systemName: account.info?.loggedIn == false ? "person.crop.circle.badge.exclamationmark" : "person.crop.circle")
                .foregroundStyle(account.info?.loggedIn == false ? .orange : .secondary)
            if let i = account.info {
                if i.loggedIn {
                    Text(account.planLabel).font(.callout.weight(.semibold))
                    Text(i.name.isEmpty ? i.email : i.name).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                } else {
                    Text("Signed out").font(.callout.weight(.semibold)).foregroundStyle(.orange)
                }
            } else {
                Text("Account…").font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Menu {
                if let i = account.info, i.loggedIn {
                    Text(i.email)
                    if let price = account.listPrice { Text("List price: \(price)") }
                    Divider()
                    Button("Billing and Subscription…") { NSWorkspace.shared.open(AccountLinks.billing) }
                    Button("Usage Limits on claude.ai…") { NSWorkspace.shared.open(AccountLinks.usage) }
                    Divider()
                    Button("Switch Account…") { signingIn = true }
                    Button("Sign Out…") { confirmSignOut = true }
                } else {
                    Button("Sign In…") { signingIn = true }
                }
                Divider()
                SettingsLink { Text("Account Details…") }
            } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Account: details, billing, switch account, sign out")
        }
        .help(account.info.map { $0.loggedIn ? "\(account.planLabel) plan · \($0.email)" : "Claude Code is signed out on this Mac" } ?? "")
        .alert("Sign out of Claude Code?", isPresented: $confirmSignOut) {
            Button("Sign Out", role: .destructive) { model.account.signOut() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Every Claude Code session on this Mac, in Maestro and in your terminals, loses access until you sign in again. Your conversations are kept.")
        }
        .sheet(isPresented: $signingIn) { SignInSheet() }
    }
}

/// Runs `claude auth login` in a small terminal: Claude Code opens the browser, and asks for a code if the
/// browser can't reach it back.
struct SignInSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    @State private var finished = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Sign in to Claude").font(.headline)
            Text("Your browser opens claude.ai: approve there. If Claude Code shows a code to paste or asks a question, answer in the terminal below.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            LoginTerminal { finished = true; model.account.refresh() }
                .frame(minHeight: 260)
                .clipShape(RoundedRectangle(cornerRadius: 6))
            HStack {
                if finished { Label("Done", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
                Spacer()
                Button(finished ? "Close" : "Cancel") { model.account.refresh(); dismiss() }
                    .keyboardShortcut(finished ? .defaultAction : .cancelAction)
            }
        }
        .padding()
        .frame(width: 640, height: 420)
    }
}

private struct LoginTerminal: NSViewRepresentable {
    let onExit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onExit: onExit) }

    func makeNSView(context: Context) -> LocalProcessTerminalView {
        let view = LocalProcessTerminalView(frame: .zero)
        TerminalTheme.apply(to: view, fontSize: 12)
        view.processDelegate = context.coordinator
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        var env = ProcessInfo.processInfo.environment
        env["TERM"] = "xterm-256color"
        env["LANG"] = env["LANG"] ?? "en_US.UTF-8"
        view.startProcess(executable: shell,
                          args: ["-l", "-i", "-c", "claude auth login; printf '\\n[finished — you can close this window]\\n'"],
                          environment: env.map { "\($0.key)=\($0.value)" },
                          execName: nil)
        DispatchQueue.main.async { view.window?.makeFirstResponder(view) }
        return view
    }

    func updateNSView(_ view: LocalProcessTerminalView, context: Context) {}

    static func dismantleNSView(_ view: LocalProcessTerminalView, coordinator: Coordinator) {
        if view.process?.running == true { view.terminate() }
    }

    final class Coordinator: NSObject, LocalProcessTerminalViewDelegate {
        let onExit: () -> Void
        init(onExit: @escaping () -> Void) { self.onExit = onExit }
        func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}
        func setTerminalTitle(source: LocalProcessTerminalView, title: String) {}
        func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
        func processTerminated(source: TerminalView, exitCode: Int32?) {
            DispatchQueue.main.async { self.onExit() }
        }
    }
}
