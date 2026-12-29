import Foundation
import Testing
@testable import Maestro

/// "Claude stopped working" / "works again" (2026-12-27): which API errors count, and when one is over.
struct ServiceStatusTests {
    let payment = "Claude Code can't use your Claude subscription, usually because your plan has ended or a payment is past due"

    private func error(_ kind: String, _ text: String = "", at t: Date) -> APIErrorRecord {
        APIErrorRecord(id: UUID().uuidString, time: t, session: "s", project: "/p", kind: kind, text: text)
    }

    @Test func blockingKinds() {
        #expect(ServiceStatus.isBlocking(kind: "oauth_org_not_allowed", text: payment))
        #expect(ServiceStatus.isBlocking(kind: "billing_error", text: ""))
        #expect(ServiceStatus.isBlocking(kind: "rate_limit", text: ""))
        #expect(ServiceStatus.isBlocking(kind: "server_error", text: ""))
        #expect(!ServiceStatus.isBlocking(kind: "max_output_tokens", text: ""))
        #expect(!ServiceStatus.isBlocking(kind: "invalid_request", text: "prompt is too long"))
        #expect(ServiceStatus.isBlocking(kind: "unknown", text: "payment is past due"))
    }

    @Test func headlines() {
        #expect(ServiceStatus.headline(kind: "oauth_org_not_allowed", text: payment) == "Payment or plan problem")
        #expect(ServiceStatus.headline(kind: "rate_limit", text: "") == "Usage limit reached")
        #expect(ServiceStatus.headline(kind: "authentication_failed", text: "") == "Signed out")
    }

    @Test func failureUntilAReplyFollows() {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let errors = [error("oauth_org_not_allowed", payment, at: now.addingTimeInterval(-600))]
        // No reply since: still stopped.
        #expect(ServiceStatus.latestFailure(in: errors, after: .distantPast, lastReply: now.addingTimeInterval(-900), now: now) != nil)
        // A reply after the error: works again.
        #expect(ServiceStatus.latestFailure(in: errors, after: .distantPast, lastReply: now.addingTimeInterval(-60), now: now) == nil)
        // Already seen.
        #expect(ServiceStatus.latestFailure(in: errors, after: now.addingTimeInterval(-600), lastReply: nil, now: now) == nil)
    }

    @Test func oldAndHarmlessErrorsIgnored() {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let old = [error("billing_error", at: now.addingTimeInterval(-13 * 3600))]
        #expect(ServiceStatus.latestFailure(in: old, after: .distantPast, lastReply: nil, now: now) == nil)
        let harmless = [error("max_output_tokens", at: now.addingTimeInterval(-60))]
        #expect(ServiceStatus.latestFailure(in: harmless, after: .distantPast, lastReply: nil, now: now) == nil)
    }
}
