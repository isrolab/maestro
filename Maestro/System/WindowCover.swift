import AppKit

/// Can you see a window of ours? `NSWindow.occlusionState` isn't enough: it stays `.visible` behind some windows that
/// cover it completely (WhatsApp, 2026-12-29). So this compares the positions of the windows in front of it, which the
/// window server gives without any permission (only titles and pictures need Screen Recording).
@MainActor
enum WindowCover {
    static func isVisible(_ windows: [NSWindow]) -> Bool {
        let candidates = windows.filter { $0.isVisible && $0.occlusionState.contains(.visible) }
        guard !candidates.isEmpty else { return false }
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return true }
        let numbers = Set(candidates.map(\.windowNumber))
        // The window server counts from the top left of the main screen, AppKit from its bottom left.
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        let screens = NSScreen.screens.map { CGRect(x: $0.frame.minX, y: top - $0.frame.maxY, width: $0.frame.width, height: $0.frame.height) }
        var above: [CGRect] = []
        for info in list {      // front to back
            guard let bounds = info[kCGWindowBounds as String] as? NSDictionary, let rect = CGRect(dictionaryRepresentation: bounds)
            else { continue }
            if let n = info[kCGWindowNumber as String] as? Int, numbers.contains(n),
               visibleFraction(of: rect, above: above, screens: screens) > 0.02 { return true }
            // Ordinary and floating windows; not the Dock, menu bar and overlays (screen-wide but see-through).
            let layer = info[kCGWindowLayer as String] as? Int ?? 0
            let alpha = info[kCGWindowAlpha as String] as? Double ?? 1
            if (0...8).contains(layer), alpha > 0.9 { above.append(rect) }
        }
        return false
    }

    /// Share of `window` on a screen with nothing in front, from a grid of points: a strip of a few points left
    /// uncovered doesn't count as seeing the window (`isVisible` asks for 2%).
    nonisolated static func visibleFraction(of window: CGRect, above: [CGRect], screens: [CGRect]) -> Double {
        let columns = 60, rows = 60
        var seen = 0
        for r in 0..<rows {
            let y = window.minY + (CGFloat(r) + 0.5) * window.height / CGFloat(rows)
            for c in 0..<columns {
                let p = CGPoint(x: window.minX + (CGFloat(c) + 0.5) * window.width / CGFloat(columns), y: y)
                if screens.contains(where: { $0.contains(p) }), !above.contains(where: { $0.contains(p) }) { seen += 1 }
            }
        }
        return Double(seen) / Double(columns * rows)
    }
}
