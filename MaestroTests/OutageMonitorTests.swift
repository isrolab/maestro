import Foundation
import Testing
@testable import Maestro

/// Claude stopped / works again, and files changed by several instances, with a fixed clock and recorded
/// notifications.
@MainActor
struct OutageMonitorTests {
    final class Clock { var now = Date(timeIntervalSince1970: 2_000_000_000) }
    final class Sent { var items: [(title: String, body: String, instance: UUID?)] = [] }

    private func make() -> (OutageMonitor, Clock, Sent) {
        let clock = Clock(), sent = Sent()
        let m = OutageMonitor(now: { clock.now }, notify: { sent.items.append(($0, $1, $2)) })
        return (m, clock, sent)
    }

    @Test func blockingFailureNotifiesOnce() {
        let (m, clock, sent) = make()
        let id = UUID()
        m.reportFailure(kind: "billing_error", text: "", at: clock.now, project: "/p", instance: id)
        #expect(m.outage?.headline == "Payment problem")
        #expect(sent.items.count == 1)
        #expect(sent.items[0].instance == id)
        // A later failure updates the outage without a second notification.
        m.reportFailure(kind: "rate_limit", text: "x", at: clock.now.addingTimeInterval(60), project: "/q", instance: nil)
        #expect(m.outage?.kind == "rate_limit")
        #expect(m.outage?.since == clock.now)
        #expect(m.outage?.lastFailure == clock.now.addingTimeInterval(60))
        #expect(sent.items.count == 1)
        // An older one changes nothing.
        m.reportFailure(kind: "server_error", text: "", at: clock.now.addingTimeInterval(-60), project: "/r", instance: nil)
        #expect(m.outage?.kind == "rate_limit")
    }

    @Test func harmlessErrorsAreIgnored() {
        let (m, clock, sent) = make()
        m.reportFailure(kind: "max_output_tokens", text: "", at: clock.now, project: "/p", instance: nil)
        #expect(m.outage == nil)
        #expect(sent.items.isEmpty)
    }

    @Test func aReplyAfterTheLastFailureEndsIt() {
        let (m, clock, sent) = make()
        let t = clock.now
        m.reportFailure(kind: "server_error", text: "", at: t, project: "/p", instance: nil)
        m.reportReply(at: t.addingTimeInterval(-1))          // before the failure: still stopped
        #expect(m.outage != nil)
        clock.now = t.addingTimeInterval(300)
        m.reportReply(at: clock.now)
        #expect(m.outage == nil)
        #expect(m.recovered?.since == t)
        #expect(m.recovered?.at == clock.now)
        #expect(sent.items.last?.title == "Claude works again")
        // Shown for two minutes.
        clock.now = clock.now.addingTimeInterval(119)
        m.expireRecovered()
        #expect(m.recovered != nil)
        clock.now = clock.now.addingTimeInterval(2)
        m.expireRecovered()
        #expect(m.recovered == nil)
    }

    @Test func newFailureClearsTheRecoveredLine() {
        let (m, clock, _) = make()
        m.reportFailure(kind: "server_error", text: "", at: clock.now, project: "/p", instance: nil)
        m.reportReply(at: clock.now.addingTimeInterval(10))
        #expect(m.recovered != nil)
        m.reportFailure(kind: "server_error", text: "", at: clock.now.addingTimeInterval(20), project: "/p", instance: nil)
        #expect(m.recovered == nil)
    }

    @Test func transcriptsAreCheckedOncePerVersion() {
        let (m, clock, sent) = make()
        let e = APIErrorRecord(id: "e1", time: clock.now.addingTimeInterval(-60), session: "s", project: "/p",
                               kind: "authentication_failed", text: "")
        m.checkTranscripts(version: 1, errors: [e], lastReply: clock.now.addingTimeInterval(-120))
        #expect(m.outage?.headline == "Signed out")
        #expect(sent.items.count == 1)
        // Same version: not checked again, even with a reply.
        m.checkTranscripts(version: 1, errors: [e], lastReply: clock.now)
        #expect(m.outage != nil)
        // A new scan with a reply after the error.
        m.checkTranscripts(version: 2, errors: [e], lastReply: clock.now)
        #expect(m.outage == nil)
        // The same error isn't reported twice.
        m.checkTranscripts(version: 3, errors: [e], lastReply: nil)
        #expect(m.outage == nil)
    }
}

@MainActor
struct ConflictDetectorTests {
    let now = Date(timeIntervalSince1970: 2_000_000_000)

    @Test func twoInstancesOnOneFile() {
        var sent: [String] = []
        let d = ConflictDetector(notify: { title, _, _ in sent.append(title) })
        let a = UUID(), b = UUID(), c = UUID()
        let edits: [ConflictDetector.Edits] = [
            .init(name: "A", id: a, files: ["/p/x.swift": now.addingTimeInterval(-60), "/p/only-a.swift": now]),
            .init(name: "B", id: b, files: ["/p/x.swift": now.addingTimeInterval(-30)]),
            .init(name: "C", id: c, files: ["/p/only-a.swift": now.addingTimeInterval(-ConflictDetector.window - 1)]),
        ]
        d.check(edits, now: now)
        #expect(d.conflicts.map(\.file) == ["/p/x.swift"])
        #expect(d.conflicts[0].instances.map(\.name) == ["A", "B"])
        #expect(d.conflicts(for: a).count == 1)
        #expect(d.conflicts(for: c).isEmpty)
        #expect(sent == ["Same file changed by 2 instances"])
        // Checked again: no second notification.
        d.check(edits, now: now)
        #expect(sent.count == 1)
        // Ten minutes later it is over.
        d.check(edits, now: now.addingTimeInterval(ConflictDetector.window + 1))
        #expect(d.conflicts.isEmpty)
    }
}
