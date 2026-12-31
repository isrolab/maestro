import AppKit
import SwiftUI

/// The resize cursor shown while the pointer is on a line to drag, or drags it.
/// A terminal sets its own cursor over its whole area, the few points under a line's grab zone included: it showed the arrow
/// again right after the line had set the resize cursor. So terminals ask here first (`MaestroTerminalView`).
@MainActor
enum ResizeCursor {
    private(set) static var current: NSCursor?
    private static var owner: UUID?

    static func show(_ cursor: NSCursor, for id: UUID) {
        guard owner != id else { return }
        owner = id
        current = cursor
        cursor.set()
        refresh()
    }

    static func hide(for id: UUID) {
        guard owner == id else { return }
        owner = nil
        current = nil
        NSCursor.arrow.set()
        refresh()
    }

    /// Terminals keep the cursor their area was given: have them ask again.
    private static func refresh() {
        for window in NSApp.windows where window.isVisible {
            if let content = window.contentView { refresh(content) }
        }
    }

    private static func refresh(_ view: NSView) {
        if let terminal = view as? MaestroTerminalView { terminal.refreshPointer() } else { view.subviews.forEach(refresh) }
    }
}

/// A 1 pt line with an 8 pt zone to grab it: between terminals (`PaneGrid`) and at the panels' edges (`SlidingPanels`).
struct ResizeHandle: View {
    /// A vertical line, dragged sideways.
    let vertical: Bool
    /// How far the pointer is from where the drag started.
    let moved: (CGFloat) -> Void
    let ended: () -> Void
    @State private var id = UUID()
    @State private var hovering = false
    @State private var dragging = false

    var body: some View {
        Rectangle().fill(Color(nsColor: .separatorColor))
            .frame(width: vertical ? 1 : nil, height: vertical ? nil : 1)
            .overlay {
                Color.clear.frame(width: vertical ? 8 : nil, height: vertical ? nil : 8).contentShape(Rectangle())
                    .onHover { hovering = $0; updateCursor() }
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                        .onChanged {
                            if !dragging { dragging = true; updateCursor() }
                            moved(vertical ? $0.translation.width : $0.translation.height)
                        }
                        .onEnded { _ in
                            dragging = false
                            updateCursor()
                            ended()
                        })
            }
            .accessibilityElement()
            .accessibilityLabel(vertical ? "Vertical line, to resize" : "Horizontal line, to resize")
            .accessibilityAdjustableAction { direction in
                moved(direction == .increment ? 40 : -40)
                ended()
            }
            .onDisappear { ResizeCursor.hide(for: id) }
    }

    /// The pointer can run ahead of the line while dragging: the cursor stays until the drag ends.
    private func updateCursor() {
        if hovering || dragging { ResizeCursor.show(vertical ? .resizeLeftRight : .resizeUpDown, for: id) } else { ResizeCursor.hide(for: id) }
    }
}
