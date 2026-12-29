import Foundation

/// "Claude stopped working" / "works again", in any session: from instances' `StopFailure` hooks and replies, and
/// from the API errors and replies in every transcript. Shown in the usage bar.
@MainActor @Observable
final class OutageMonitor {
    /// (title, body, instance to show when the notification is clicked)
    typealias Notify = @MainActor (String, String, UUID?) -> Void
    typealias Recovered = (headline: String, since: Date, at: Date)

    /// Claude stopped answering (payment, account, limit, servers).
    private(set) var outage: ServiceOutage?
    /// Claude answered again after an outage: shown for `recoveredShownFor`.
    private(set) var recovered: Recovered?
    static let recoveredShownFor: TimeInterval = 120

    @ObservationIgnored private let notify: Notify
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var checkedVersion = -1
    @ObservationIgnored private var errorsSeen = Date.distantPast

    init(now: @escaping () -> Date = Date.init, notify: @escaping Notify) {
        self.now = now
        self.notify = notify
    }

    /// A turn ended on an API error. Only errors that stop every request count (not a too-long reply).
    func reportFailure(kind: String, text: String, at time: Date, project: String, instance: UUID?) {
        guard ServiceStatus.isBlocking(kind: kind, text: text) else { return }
        if var o = outage {
            guard time > o.lastFailure else { return }
            o.lastFailure = time; o.kind = kind; o.message = text; o.project = project
            outage = o
            return
        }
        let o = ServiceOutage(kind: kind, message: text, since: time, lastFailure: time, project: project)
        outage = o
        recovered = nil
        notify("Claude stopped working: \(o.headline)",
               text.isEmpty ? "Your Claude Code sessions get an error instead of an answer." : text,
               instance)
    }

    /// Claude answered at `time`: if that is after the last failure, it works again.
    func reportReply(at time: Date) {
        guard let o = outage, time > o.lastFailure else { return }
        outage = nil
        recovered = (o.headline, o.since, now())
        notify("Claude works again",
               "It stopped \(Fmt.duration(time.timeIntervalSince(o.since))) (\(o.headline.lowercased())), "
                   + "since \(o.since.formatted(date: .omitted, time: .shortened)).",
               nil)
    }

    /// Sessions outside Maestro (and Maestro's own, a few seconds later): API errors and replies in the
    /// transcripts. Does nothing when `version` (the transcript scan's) didn't change since the last call.
    func checkTranscripts(version: Int, errors: [APIErrorRecord], lastReply: Date?) {
        guard version != checkedVersion else { return }
        checkedVersion = version
        if let e = ServiceStatus.latestFailure(in: errors, after: errorsSeen, lastReply: lastReply, now: now()) {
            reportFailure(kind: e.kind, text: e.text, at: e.time, project: e.project, instance: nil)
        }
        if let last = errors.last?.time { errorsSeen = max(errorsSeen, last) }
        if let lastReply { reportReply(at: lastReply) }
    }

    /// Drops the "works again" line once it has shown long enough.
    func expireRecovered() {
        if let r = recovered, now().timeIntervalSince(r.at) > Self.recoveredShownFor { recovered = nil }
    }
}
