import SwiftUI

/// How full something is: a plan limit, the context window, CPU, RAM or the disk. One rule everywhere, on the Mac and
/// on iPhone / iPad: high (orange) from 75%, critical (red) from 90%.
enum UsageLevel {
    case normal, high, critical

    static let highPercent = 75.0
    static let criticalPercent = 90.0

    init(percent: Double) {
        self = percent >= Self.criticalPercent ? .critical : percent >= Self.highPercent ? .high : .normal
    }

    init(fraction: Double) { self.init(percent: fraction * 100) }

    /// Plan limits: the accent colour while normal.
    var color: Color { color(normal: .accentColor) }

    /// `normal`: the colour below the high level (green for the machine rings, for instance).
    func color(normal: Color) -> Color {
        switch self {
        case .normal: normal
        case .high: .orange
        case .critical: .red
        }
    }
}
