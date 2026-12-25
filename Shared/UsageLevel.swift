import SwiftUI

/// How close a plan limit is: the same thresholds and colours on the Mac and on iPhone / iPad.
enum UsageLevel {
    case normal, high, critical

    /// From 75% the limit is high, from 90% critical.
    static let highPercent = 75.0
    static let criticalPercent = 90.0

    init(percent: Double) {
        self = percent >= Self.criticalPercent ? .critical : percent >= Self.highPercent ? .high : .normal
    }

    var color: Color {
        switch self {
        case .normal: .accentColor
        case .high: .orange
        case .critical: .red
        }
    }
}
