import Foundation

/// Claude stopped answering: an API error ended a turn (payment, account, limit, servers) and no reply has worked since.
struct ServiceOutage: Equatable, Sendable {
    var kind: String
    /// Claude Code's own message ("Claude Code can't use your Claude subscription…").
    var message: String
    var since: Date
    /// The latest failure: only a reply after it means Claude works again.
    var lastFailure: Date
    var project: String

    var headline: String { ServiceStatus.headline(kind: kind, text: message) }
}

/// Which API errors mean "Claude stopped working", from Claude Code's `StopFailure` hook and the transcripts.
/// Error types are Claude Code's: rate_limit, authentication_failed, oauth_org_not_allowed, account_on_hold,
/// billing_error, server_error, cloud_credential_error (blocking); invalid_request, model_not_found,
/// max_output_tokens, unknown (one request's problem, not Claude's).
enum ServiceStatus {
    /// Errors older than this, with no reply since, are not reported at launch: nobody tried since.
    static let staleAfter: TimeInterval = 12 * 3600

    nonisolated static func isBlocking(kind: String, text: String) -> Bool {
        let blocking: Set = ["rate_limit", "authentication_failed", "oauth_org_not_allowed", "account_on_hold",
                             "billing_error", "server_error", "cloud_credential_error"]
        if blocking.contains(kind) { return true }
        let t = text.lowercased()
        return t.contains("past due") || t.contains("subscription") || t.contains("billing")
    }

    nonisolated static func headline(kind: String, text: String) -> String {
        let t = text.lowercased()
        switch kind {
        case "billing_error": return "Payment problem"
        case "oauth_org_not_allowed":
            return t.contains("payment") || t.contains("plan has ended") ? "Payment or plan problem" : "Subscription not allowed"
        case "account_on_hold": return "Account on hold"
        case "authentication_failed": return "Signed out"
        case "cloud_credential_error": return "Cloud credentials failed"
        case "rate_limit": return "Usage limit reached"
        case "server_error": return "Claude's servers aren't answering"
        default: return t.contains("payment") || t.contains("past due") ? "Payment problem" : "API error"
        }
    }

    /// The latest blocking error that no reply has followed, among transcript errors (sorted by time).
    nonisolated static func latestFailure(in errors: [APIErrorRecord], after: Date, lastReply: Date?,
                                          now: Date = Date()) -> APIErrorRecord? {
        guard let e = errors.last(where: { $0.time > after && isBlocking(kind: $0.kind, text: $0.text) }),
              now.timeIntervalSince(e.time) < staleAfter,
              e.time > (lastReply ?? .distantPast) else { return nil }
        return e
    }
}
