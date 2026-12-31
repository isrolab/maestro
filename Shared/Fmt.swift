import Foundation

/// Number, duration and date wording shared by the Mac and the iPhone / iPad app.
enum Fmt {
    static func tokens(_ n: Int) -> String {
        let d = Double(n)
        // The unit of the rounded figure: 999,950 is "1.0M", not "1000.0k".
        switch d {
        case 999_950_000...: return String(format: "%.2fB", d / 1e9)
        case 999_950...: return String(format: "%.1fM", d / 1e6)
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

    /// Disk sizes in decimal units, as Finder shows them ("994 GB", "1 TB").
    /// `whole`: "494 GB" instead of "494.38 GB", where room is short.
    static func diskBytes(_ b: UInt64, whole: Bool = false) -> String {
        let gb = (Double(b) / 1e9).rounded()
        if whole, gb >= 1, gb < 1000 { return "\(Int(gb)) GB" }
        return b == 0 ? "—" : ByteCountFormatter.string(fromByteCount: Int64(b), countStyle: .file)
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
