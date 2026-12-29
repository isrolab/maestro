import SwiftUI

/// The window's two panels: Activity slides in from the left, Code from the right, the terminals between them. Drag a
/// panel's edge to resize it. Plain views on purpose, no NavigationSplitView or `.inspector`: the first pushes the
/// toolbar aside, and the split view behind both draws a 52 pt copy of the toolbar's background at its own top, which
/// covered the terminals' headers as soon as something (the usage bar's row) was above it.
struct SlidingPanels<Leading: View, Main: View, Trailing: View>: View {
    let showLeading: Bool
    let showTrailing: Bool
    @ViewBuilder let leading: Leading
    @ViewBuilder let main: Main
    @ViewBuilder let trailing: Trailing
    @AppStorage("activityPanelWidth") private var leadingWidth = 360.0
    @AppStorage("codePanelWidth") private var trailingWidth = 440.0

    var body: some View {
        HStack(spacing: 0) {
            if showLeading {
                leading.modifier(SlidingPanel(edge: .leading, width: $leadingWidth, range: 300...700))
            }
            main.frame(minWidth: 240, maxWidth: .infinity, maxHeight: .infinity)
            if showTrailing {
                trailing.modifier(SlidingPanel(edge: .trailing, width: $trailingWidth, range: 300...900))
            }
        }
        // No .clipped() here: it slides the top of the panes under the toolbar.
        .animation(.easeInOut(duration: 0.2), value: showLeading)
        .animation(.easeInOut(duration: 0.2), value: showTrailing)
    }
}

private struct SlidingPanel: ViewModifier {
    let edge: HorizontalEdge
    @Binding var width: Double
    let range: ClosedRange<Double>
    @State private var widthAtDragStart: Double?

    func body(content: Content) -> some View {
        content
            // Narrower than chosen when the window has no room for it.
            .frame(minWidth: range.lowerBound, idealWidth: width, maxWidth: width, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor))
            .overlay(alignment: edge == .leading ? .trailing : .leading) { handle }
            .layoutPriority(1)
            .transition(.move(edge: edge == .leading ? .leading : .trailing))
            .zIndex(1)
    }

    private var handle: some View {
        Rectangle().fill(Color(nsColor: .separatorColor)).frame(width: 1)
            .overlay {
                Color.clear.frame(width: 8).contentShape(Rectangle())
                    .onHover { $0 ? NSCursor.resizeLeftRight.push() : NSCursor.pop() }
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                        .onChanged { drag in
                            let start = widthAtDragStart ?? width
                            widthAtDragStart = start
                            let moved = edge == .leading ? drag.translation.width : -drag.translation.width
                            width = min(max(start + moved, range.lowerBound), range.upperBound)
                        }
                        .onEnded { _ in widthAtDragStart = nil })
            }
    }
}
