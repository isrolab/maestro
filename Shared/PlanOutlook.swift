import Foundation

/// Where the week is heading, in one rule for the Mac and the phone: at 100% nothing is "fine" any more, whatever the pace.
enum PlanOutlook: Equatable {
    case reached
    case runsOut(Date)
    /// 80% or more expected at the reset.
    case close(percent: Double)
    case fine(percent: Double)

    init(usedPercent: Double, projectedAtReset: Double, runsOutAt: Date?) {
        if usedPercent >= 100 { self = .reached }
        else if let runsOutAt { self = .runsOut(runsOutAt) }
        else if projectedAtReset >= 80 { self = .close(percent: projectedAtReset) }
        else { self = .fine(percent: projectedAtReset) }
    }
}
