import Foundation

/// The Claude account Claude Code is signed in with on this Mac (shared by every Claude Code session here).
///
/// Sources:
/// - `claude auth status --json`: signed in or not, sign-in method, email, organisation, subscription type,
///   plan tier, when the stored login ends.
/// - `oauthAccount` in Claude Code's `.claude.json` (`AppPaths.claudeGlobalConfig`): name,
///   plan name as claude.ai shows it ("Ultra"), role in the organisation, billing type, account and
///   subscription dates, extra usage.
/// Claude Code doesn't know the price: `listPrice` is the public monthly price of the plan (claude.com/pricing).
@MainActor @Observable
final class ClaudeAccount {
    struct Info: Equatable, Sendable {
        var loggedIn = false
        var authMethod = ""          // claude.ai, api_key, oauth_token, third_party, none…
        var email = ""
        var organization = ""
        var subscriptionType = ""    // pro, max, team, enterprise…
        var planTier = ""            // e.g. max_20x
        var loginExpiresAt: Date?
        var name = ""
        var planName = ""            // as claude.ai shows it, e.g. "Ultra"
        var role = ""                // admin, user…
        var billingType = ""         // stripe_subscription…
        var accountCreated: Date?
        var subscriptionCreated: Date?
        var extraUsage: Bool?

        /// Which account it is; empty when signed out or not known. The organisation too: one email can have a personal
        /// plan and a team's.
        var identity: String { loggedIn && !email.isEmpty ? "\(email.lowercased())|\(organization)" : "" }
    }

    /// Called with each answer of Claude Code.
    @ObservationIgnored var onInfo: ((Info) -> Void)?

    private(set) var info: Info?
    private(set) var isLoading = false
    private(set) var error: String?
    /// Output of the last `claude auth logout`, if it failed.
    private(set) var actionError: String?

    /// Plan name to show: claude.ai's, else derived from the subscription type.
    var planLabel: String {
        guard let i = info else { return "—" }
        if !i.planName.isEmpty { return i.planName }
        if !i.subscriptionType.isEmpty { return i.subscriptionType.capitalized }
        return i.authMethod == "api_key" ? "API key (pay as you go)" : "—"
    }

    /// Public monthly list price, billed monthly, in USD (claude.com/pricing, December 2026). Not your bill:
    /// taxes, annual billing, seats and extra usage change it.
    var listPrice: String? {
        guard let i = info else { return nil }
        switch (i.planName.isEmpty ? i.subscriptionType : i.planName).lowercased() {
        case "pro": return "$20 / month ($17 / month billed yearly)"
        case "max": return i.planTier.contains("20x") ? "$200 / month" : "$100 / month"
        case "ultra": return "$200 / month"
        case "team": return "$25 per standard seat, $125 per premium seat / month"
        case "enterprise": return "per contract ($20 per seat / month + usage at API rates)"
        default: return nil
        }
    }

    /// Short list price for the usage bar, e.g. "$200/mo"; nil when there is no single monthly price.
    var shortPrice: String? {
        guard let p = listPrice, p.hasPrefix("$"), let r = p.range(of: " / month"), !p[..<r.lowerBound].contains(",") else { return nil }
        return p[..<r.lowerBound] + "/mo"
    }

    private var timer: Timer?
    @ObservationIgnored private var asking = Latest()

    func start() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    /// `again`: something changed (signed in or out), so an answer still on its way may be out of date already.
    func refresh(again: Bool = false) {
        guard again || !isLoading else { return }
        isLoading = true
        let request = asking.begin()
        Task.detached { [weak self] in
            let result = Self.run(["auth", "status", "--json"])
            let profile = Self.readProfile()
            let info = Self.statusObject(result.output).map { Self.info(status: $0, profile: profile) }
            let output = result.output
            await MainActor.run {
                guard let account = self, account.asking.isLast(request) else { return }
                account.isLoading = false
                guard let info else {
                    account.error = output.isEmpty ? "Claude Code didn't answer (is `claude` installed?)" : output
                    return
                }
                account.error = nil
                account.info = info
                account.onInfo?(info)
            }
        }
    }

    /// The JSON object in `claude auth status --json`'s output (a login shell may print its own lines first).
    nonisolated static func statusObject(_ text: String) -> [String: Any]? {
        guard let a = text.firstIndex(of: "{"), let b = text.lastIndex(of: "}"), a < b else { return nil }
        return readJSONObject(Data(text[a...b].utf8))
    }

    /// Signs Claude Code out on this Mac: every Claude Code session here, Maestro's and others, loses access
    /// until you sign in again.
    func signOut() {
        actionError = nil
        Task.detached { [weak self] in
            let result = Self.run(["auth", "logout"])
            await MainActor.run {
                guard let account = self else { return }
                if result.status != 0 { account.actionError = result.output }
                account.refresh(again: true)
            }
        }
    }

    // MARK: Reading

    nonisolated static func info(status s: [String: Any], profile p: [String: Any]) -> Info {
        func str(_ d: [String: Any], _ k: String) -> String { d[k] as? String ?? "" }
        var i = Info()
        i.loggedIn = s["loggedIn"] as? Bool ?? false
        i.authMethod = str(s, "authMethod")
        i.email = str(s, "email").isEmpty ? str(p, "emailAddress") : str(s, "email")
        i.organization = str(s, "orgName").isEmpty ? str(p, "organizationName") : str(s, "orgName")
        i.subscriptionType = str(s, "subscriptionType")
        i.planTier = str(s, "planTier")
        i.loginExpiresAt = date(s["loginExpiresAt"])
        // The profile belongs to the last claude.ai login: ignore it when signed out or signed in another way.
        if i.loggedIn && i.authMethod == "claude.ai" {
            i.name = str(p, "displayName").isEmpty ? str(p, "fullName") : str(p, "displayName")
            i.planName = str(p, "planDisplayName")
            i.role = str(p, "organizationRole")
            i.billingType = str(p, "billingType")
            i.accountCreated = date(p["accountCreatedAt"])
            i.subscriptionCreated = date(p["subscriptionCreatedAt"])
            i.extraUsage = p["hasExtraUsageEnabled"] as? Bool
        }
        return i
    }

    nonisolated static func date(_ v: Any?) -> Date? {
        guard let s = v as? String else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }

    /// `oauthAccount` from Claude Code's global config file.
    nonisolated private static func readProfile() -> [String: Any] {
        readJSONObject(AppPaths.claudeGlobalConfig)?["oauthAccount"] as? [String: Any] ?? [:]
    }

    /// Runs `claude <args>`: found in your login shell's PATH (read once at launch) and run directly, with that
    /// PATH and CLAUDE_CONFIG_DIR; through a login, interactive shell only when it isn't found there. stdin is
    /// /dev/null; stopped after 20 s (a hung login…).
    nonisolated private static func run(_ args: [String]) -> (status: Int32, output: String) {
        let login = LoginEnvironment.shared
        let r: Shell.Result
        if let claude = login.executable("claude") {
            r = Shell.run(executable: claude, args: args, env: login.environmentForTools, timeout: 20)
        } else {
            let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
            r = Shell.run(executable: shell, args: ["-l", "-i", "-c", (["claude"] + args).map(shellQuote).joined(separator: " ")],
                          timeout: 20)
        }
        let out = r.out.trimmingCharacters(in: .whitespacesAndNewlines)
        let err = r.err.trimmingCharacters(in: .whitespacesAndNewlines)
        // The JSON is on stdout (`auth status` may exit non-zero when signed out); stderr only when there is none.
        if !r.timedOut, (r.status == 0 && !out.isEmpty) || out.contains("{") { return (r.status, out) }
        return (r.timedOut ? -2 : r.status, [out, err].filter { !$0.isEmpty }.joined(separator: "\n"))
    }
}
