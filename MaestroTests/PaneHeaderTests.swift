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

    @Test func oneRowOnlyWhenWide() {
        let narrow = size(width: 699, name: "p #1", status: "Idle", short: "Idle", figures: small)
        let wide = size(width: 701, name: "p #1", status: "Idle", short: "Idle", figures: small)
        #expect(wide.height < narrow.height)
    }
}
