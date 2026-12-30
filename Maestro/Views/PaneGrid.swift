import SwiftUI

/// The sizes the user gave to the grid's panes by dragging the lines between them, as shares of the whole.
/// They hold for one arrangement only: with another number of terminals, every pane gets an equal share again.
struct GridSizes: Codable, Hashable {
    /// Height of each row; adds up to 1.
    var rows: [Double]
    /// Width of each pane, row by row; each row adds up to 1.
    var columns: [[Double]]

    func fits(_ shape: [Int]) -> Bool {
        rows.count == shape.count && columns.map(\.count) == shape
            && (rows + columns.flatMap { $0 }).allSatisfy { $0.isFinite && $0 > 0 }
    }

    /// Moves the line after `index` by `delta` (a share of the whole): what one side gains the other loses.
    /// Neither gets smaller than `minimum`, or than half of the two when there isn't room for that.
    static func move(_ shares: [Double], after index: Int, by delta: Double, minimum: Double) -> [Double] {
        guard shares.indices.contains(index), shares.indices.contains(index + 1) else { return shares }
        let both = shares[index] + shares[index + 1]
        let least = min(minimum, both / 2)
        var moved = shares
        moved[index] = min(max(shares[index] + delta, least), both - least)
        moved[index + 1] = both - moved[index]
        return moved
    }
}

extension GridSizes {
    /// The same size for all, for the rows of `GridShape`.
    init(even shape: [Int]) {
        rows = shape.map { _ in 1 / Double(shape.count) }
        columns = shape.map { n in Array(repeating: 1 / Double(n), count: n) }
    }
}

/// Panes in rows, with lines between them to drag. Not HSplitView / VSplitView: they keep the sizes of the panes already
/// there when one is added, so a new row came out tiny, and they can't be told to even things out.
struct PaneGrid<Item: Identifiable, Pane: View>: View {
    let items: [Item]
    let shape: [Int]
    /// nil = every pane the same size.
    let sizes: GridSizes?
    /// Called when a drag ends.
    let resized: (GridSizes) -> Void
    @ViewBuilder let pane: (Item) -> Pane
    @State private var dragged: GridSizes?
    @State private var atDragStart: GridSizes?

    static var minimum: CGSize { CGSize(width: 260, height: 160) }

    private var current: GridSizes {
        [dragged, sizes].compactMap { $0 }.first { $0.fits(shape) } ?? GridSizes(even: shape)
    }

    var body: some View {
        GeometryReader { geo in
            let current = current
            let frames = Self.frames(current, in: geo.size)
            let flat = frames.flatMap { $0 }
            ZStack(alignment: .topLeading) {
                // One flat list: a terminal keeps its view when the arrangement changes, it only moves.
                ForEach(Array(zip(items, flat)), id: \.0.id) { item, frame in
                    pane(item)
                        .frame(width: frame.width, height: frame.height, alignment: .topLeading)
                        .offset(x: frame.minX, y: frame.minY)
                }
                ForEach(frames.indices, id: \.self) { r in
                    ForEach(frames[r].indices.dropLast(), id: \.self) { c in
                        let f = frames[r][c]
                        PaneDivider(vertical: true, moved: { d in
                            drag { $0.columns[r] = GridSizes.move($0.columns[r], after: c, by: d / geo.size.width,
                                                                  minimum: Self.minimum.width / geo.size.width) }
                        }, ended: endDrag)
                        .frame(width: 1, height: f.height)
                        .offset(x: f.maxX, y: f.minY)
                    }
                }
                ForEach(frames.indices.dropLast(), id: \.self) { r in
                    PaneDivider(vertical: false, moved: { d in
                        drag { $0.rows = GridSizes.move($0.rows, after: r, by: d / geo.size.height,
                                                        minimum: Self.minimum.height / geo.size.height) }
                    }, ended: endDrag)
                    .frame(width: geo.size.width, height: 1)
                    .offset(y: frames[r][0].maxY)
                }
            }
        }
    }

    private func drag(_ change: (inout GridSizes) -> Void) {
        var new = atDragStart ?? current
        if atDragStart == nil { atDragStart = new }
        change(&new)
        dragged = new
    }

    private func endDrag() {
        if let dragged { resized(dragged) }
        dragged = nil
        atDragStart = nil
    }

    /// Whole points, with 1 pt left for each line.
    static func frames(_ sizes: GridSizes, in size: CGSize) -> [[CGRect]] {
        func spans(_ shares: [Double], _ total: CGFloat) -> [(start: CGFloat, length: CGFloat)] {
            var sum = 0.0
            return shares.indices.map { i in
                let start = (total * sum).rounded()
                sum += shares[i]
                let last = i == shares.count - 1
                let end = last ? total : (total * sum).rounded() - 1
                return (start, max(0, end - start))
            }
        }
        return zip(spans(sizes.rows, size.height), sizes.columns).map { row, columns in
            spans(columns, size.width).map { CGRect(x: $0.start, y: row.start, width: $0.length, height: row.length) }
        }
    }
}

private struct PaneDivider: View {
    /// A vertical line, dragged sideways.
    let vertical: Bool
    let moved: (CGFloat) -> Void
    let ended: () -> Void

    var body: some View {
        Rectangle().fill(Color(nsColor: .separatorColor))
            .overlay {
                Color.clear.frame(width: vertical ? 8 : nil, height: vertical ? nil : 8).contentShape(Rectangle())
                    .onHover { $0 ? (vertical ? NSCursor.resizeLeftRight : .resizeUpDown).push() : NSCursor.pop() }
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                        .onChanged { moved(vertical ? $0.translation.width : $0.translation.height) }
                        .onEnded { _ in ended() })
            }
    }
}
