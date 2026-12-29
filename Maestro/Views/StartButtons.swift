import SwiftUI

/// How the grid arranges its panes. The grid and the start buttons' previews both use it, so a preview is what you get.
enum GridShape {
    /// Panes in each row, top to bottom. `columns` 0 = automatic.
    static func rows(_ count: Int, columns: Int) -> [Int] {
        guard count > 0 else { return [] }
        let cols = columns > 0 ? columns : autoColumns(count)
        return stride(from: 0, to: count, by: cols).map { min(cols, count - $0) }
    }

    static func autoColumns(_ n: Int) -> Int {
        switch n {
        case 0...1: 1
        case 2...4: 2
        case 5...9: 3
        default: 4
        }
    }

    static func label(_ count: Int, layout: PaneLayout, columns: Int) -> String {
        if count == 1 { return "1 terminal" }
        if layout == .tabs { return "\(count) tabs" }
        let rows = rows(count, columns: columns)
        if rows.count == 1 { return "\(count) side by side" }
        if rows[0] == 1 { return "\(count) stacked" }
        return rows.last == rows[0] ? "\(rows[0]) × \(rows.count)" : "\(count) terminals"
    }
}

/// The empty window's buttons: each one draws the terminals it opens, in the window's current layout.
struct StartButtons: View {
    let layout: PaneLayout
    let columns: Int
    let start: (Int) -> Void

    private func row(_ counts: [Int]) -> some View {
        HStack(spacing: 14) {
            ForEach(counts, id: \.self) { n in
                StartButton(count: n, layout: layout, columns: columns) { start(n) }
            }
        }
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row([1, 2, 4, 6])
            VStack(spacing: 14) { row([1, 2]); row([4, 6]) }   // narrow window
        }
    }
}

private struct StartButton: View {
    let count: Int
    let layout: PaneLayout
    let columns: Int
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        let label = GridShape.label(count, layout: layout, columns: columns)
        Button(action: action) {
            VStack(spacing: 8) {
                preview
                    .frame(width: 96, height: 62)
                Text(label).font(.callout).foregroundStyle(.primary).lineLimit(1).fixedSize()
            }
            .padding(10)
            .frame(width: 124)
            .background(.primary.opacity(hovering ? 0.12 : 0.05), in: RoundedRectangle(cornerRadius: 10))
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Start \(count) Claude terminal\(count == 1 ? "" : "s") in this project, arranged like this")
        .accessibilityLabel("Start \(count) Claude terminal\(count == 1 ? "" : "s"): \(label)")
    }

    @ViewBuilder private var preview: some View {
        if layout == .tabs && count > 1 {
            VStack(spacing: 3) {
                HStack(spacing: 3) {
                    // The terminal started last is the one shown.
                    ForEach(0..<count, id: \.self) { i in
                        RoundedRectangle(cornerRadius: 2).fill(i == count - 1 ? Color.accentColor : .secondary.opacity(0.4))
                    }
                }
                .frame(height: 7)
                pane
            }
        } else {
            let rows = GridShape.rows(count, columns: columns)
            VStack(spacing: 3) {
                ForEach(rows.indices, id: \.self) { r in
                    HStack(spacing: 3) { ForEach(0..<rows[r], id: \.self) { _ in pane } }
                }
            }
        }
    }

    private var pane: some View {
        RoundedRectangle(cornerRadius: 3)
            .fill(Color(nsColor: TerminalTheme.background))
            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(hovering ? Color.accentColor : .secondary.opacity(0.6)))
            .overlay(alignment: .topLeading) {
                Text(">_").font(.system(size: 7, weight: .bold, design: .monospaced))
                    .foregroundStyle(.secondary).padding(.leading, 4).padding(.top, 3)
                    .opacity(layout == .grid && GridShape.rows(count, columns: columns).count > 4 ? 0 : 1)   // too thin
            }
    }
}
