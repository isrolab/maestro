import AppKit
import SwiftUI
import Testing
@testable import Maestro

/// A terminal's title bar: it fits the narrowest pane, and only the pane's width changes its height.
@MainActor struct PaneHeaderTests {
    private func size(width: CGFloat, name: String, status: String, short: String, figures: PaneFigures) -> CGSize {
        let header = PaneHeaderLayout {
            Text(name).font(.panelHeading).lineLimit(1).frame(minWidth: 40, alignment: .leading)
        } title: {
            Text("A session title").font(.panelText).lineLimit(1)
        } status: {
            ViewThatFits(in: .horizontal) { Text(status).fixedSize(); Text(short).fixedSize() }.font(.panelText)
        } figures: { figures } buttons: {
            Color.clear.frame(width: 60, height: 14)
        }
        return NSHostingController(rootView: header).sizeThatFits(in: CGSize(width: width, height: 500))
    }

    private let small = PaneFigures(tokens: 0, context: nil, compactions: 0, cpu: 0, memory: 0, linesAdded: 0, linesRemoved: 0)
    private let big = PaneFigures(tokens: 128_800_000, context: 92, compactions: 3, cpu: 312, memory: 1_620_000_000,
                                  linesAdded: 12345, linesRemoved: 6789)

    @Test(arguments: [244, 379, 381, 699, 701, 1200] as [CGFloat])
    func fitsAndKeepsItsHeight(width: CGFloat) {
        let a = size(width: width, name: "p #1", status: "Idle", short: "Idle", figures: small)
        let b = size(width: width, name: "LongProjectName #12", status: "Waiting for you · 12 h 28", short: "Waiting 12 h 28", figures: big)
        #expect(a.width <= width + 0.5)
        #expect(b.width <= width + 0.5)
        #expect(a.height == b.height)
    }

    /// Side by side, a wide pane and a narrow one: same height, or their terminals wouldn't line up.
    @Test(arguments: [[846, 632], [716, 715], [716, 716], [1200, 260]] as [[CGFloat]])
    func panesInARowHaveTheSameHeader(widths: [CGFloat]) {
        final class Heights { var all: [Int: CGFloat] = [:] }
        struct Item: Identifiable { let id: Int }
        let heights = Heights()
        let total = widths[0] + widths[1] + 1
        let sizes = GridSizes(rows: [1], columns: [[(widths[0] + 1) / total, widths[1] / total]])
        let grid = PaneGrid(items: [Item(id: 0), Item(id: 1)], shape: [2], sizes: sizes, resized: { _ in }) { item in
            VStack(alignment: .leading, spacing: 0) {
                PaneHeaderLayout { Text("p") } title: { Text("t") } status: { Text("s") } figures: { small } buttons: { Text("x") }
                    .padding(.horizontal, PaneHeaderWidth.margin)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heights.all[item.id] = $0 }
                Color.clear
            }
        }
        let host = NSHostingView(rootView: grid.frame(width: total, height: 400))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: total, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        #expect(heights.all.count == 2)
        #expect(heights.all[0] == heights.all[1])
    }

    @Test func oneRowOnlyWhenWide() {
        let narrow = size(width: 699, name: "p #1", status: "Idle", short: "Idle", figures: small)
        let wide = size(width: 701, name: "p #1", status: "Idle", short: "Idle", figures: small)
        #expect(wide.height < narrow.height)
    }
}
