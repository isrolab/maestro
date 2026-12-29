import SwiftUI

/// A panel that slides in from the left under the toolbar, like the inspector on the right. (NavigationSplitView's own
/// sidebar takes the window's full height and pushes the toolbar aside.) Drag its edge to resize it.
struct LeadingPanel<Panel: View, Main: View>: View {
    let shown: Bool
    @ViewBuilder let panel: Panel
    @ViewBuilder let main: Main
    @AppStorage("activityPanelWidth") private var width = 360.0
    @State private var widthAtDragStart: Double?

    static var range: ClosedRange<Double> { 300...700 }

    var body: some View {
        HStack(spacing: 0) {
            if shown {
                panel
                    .frame(width: width)
                    .overlay(alignment: .trailing) { edge }
                    .transition(.move(edge: .leading))
                    .zIndex(1)
            }
            main.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        // No .clipped() here: it slides the top of the panes and of the inspector under the toolbar.
        .animation(.easeInOut(duration: 0.2), value: shown)
    }

    private var edge: some View {
        Rectangle().fill(Color(nsColor: .separatorColor)).frame(width: 1)
            .overlay {
                Color.clear.frame(width: 8).contentShape(Rectangle())
                    .onHover { $0 ? NSCursor.resizeLeftRight.push() : NSCursor.pop() }
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                        .onChanged { drag in
                            let start = widthAtDragStart ?? width
                            widthAtDragStart = start
                            width = min(max(start + drag.translation.width, Self.range.lowerBound), Self.range.upperBound)
                        }
                        .onEnded { _ in widthAtDragStart = nil })
            }
    }
}
