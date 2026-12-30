import AppKit
import Foundation
import Testing
@testable import Maestro

/// The terminal with the focus stays bright, the others are dimmed.
@MainActor struct FocusTests {
    @Test func whichTerminalsAreDimmed() {
        let a = UUID(), b = UUID(), elsewhere = UUID()
        func dimmed(_ id: UUID, focused: UUID?, in all: [UUID], needsAttention: Bool = false) -> Bool {
            InstancePane.isDimmed(id, focused: focused, inGridWith: all, needsAttention: needsAttention)
        }
        #expect(!dimmed(a, focused: a, in: [a, b]) && dimmed(b, focused: a, in: [a, b]))
        #expect(!dimmed(b, focused: a, in: [a, b], needsAttention: true))
        #expect(!dimmed(a, focused: nil, in: [a, b]))
        #expect(!dimmed(a, focused: elsewhere, in: [a, b]))      // other window, or closed since
        #expect(!dimmed(a, focused: b, in: []))                  // zoomed or in a tab: alone on screen
    }

    /// `TerminalFocus` relies on it.
    @Test func aWindowReportsItsFirstResponder() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let terminal = MaestroTerminalView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        window.contentView?.addSubview(terminal)
        final class Seen: @unchecked Sendable { var terminal = false }
        let seen = Seen()
        let observation = window.observe(\.firstResponder) { w, _ in
            MainActor.assumeIsolated { seen.terminal = w.firstResponder is MaestroTerminalView }
        }
        window.makeFirstResponder(terminal)
        #expect(seen.terminal)
        observation.invalidate()
    }
}
