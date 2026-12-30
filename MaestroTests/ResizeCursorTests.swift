import AppKit
import Foundation
import Testing
@testable import Maestro

/// On a line to drag, the terminal beside it shows the resize cursor too, instead of putting its own back.
@MainActor struct ResizeCursorTests {
    @Test func aTerminalGivesWayToTheLine() {
        let terminal = MaestroTerminalView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        let own = terminal.pointerCursor(modifiers: [])
        let line = UUID(), other = UUID()
        #expect(own != .resizeLeftRight)
        ResizeCursor.show(.resizeLeftRight, for: line)
        #expect(terminal.pointerCursor(modifiers: []) == .resizeLeftRight)
        ResizeCursor.hide(for: other)       // another line's end changes nothing
        #expect(ResizeCursor.current == .resizeLeftRight)
        ResizeCursor.show(.resizeUpDown, for: other)
        ResizeCursor.hide(for: line)        // left after the next one was entered
        #expect(terminal.pointerCursor(modifiers: []) == .resizeUpDown)
        ResizeCursor.hide(for: other)
        #expect(terminal.pointerCursor(modifiers: []) == own)
    }

    /// What AppKit does when the pointer moves over the terminal's edge, under the line's grab zone.
    @Test func cursorUpdateKeepsTheResizeCursor() throws {
        let terminal = MaestroTerminalView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        let window = NSWindow(contentRect: terminal.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(terminal)
        let line = UUID()
        ResizeCursor.show(.resizeLeftRight, for: line)
        defer { ResizeCursor.hide(for: line) }
        NSCursor.arrow.set()
        let event = try #require(NSEvent.mouseEvent(with: .mouseMoved, location: NSPoint(x: 298, y: 100), modifierFlags: [], timestamp: 0,
                                                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
        terminal.cursorUpdate(with: event)
        #expect(NSCursor.current == .resizeLeftRight)
    }
}
