import SwiftUI

/// The toolbar's Arrange button: the ways to lay out the terminals now open, drawn like the start buttons.
/// Each one evens out the sizes, the current arrangement included.
struct ArrangeButton: View {
    let windowID: UUID
    @Environment(AppModel.self) private var model
    @State private var shown = false

    var body: some View {
        let config = model.config(windowID)
        let count = model.shownInstances(in: windowID).count
        Button { shown.toggle() } label: { Label("Arrange", systemImage: "rectangle.split.2x2") }
            .disabled(count == 0)
            .help("Arrange the terminals: pick a layout, with even sizes (⌥⌘E evens out the sizes only)")
            .popover(isPresented: $shown, arrowEdge: .bottom) {
                ArrangeChoices(count: count, layout: config.layout, columns: config.columns) { columns in
                    model.update(windowID) { $0.arrange(columns: columns) }
                    shown = false
                }
            }
    }
}

struct ArrangeChoices: View {
    let count: Int
    let layout: PaneLayout
    let columns: Int
    let choose: (Int) -> Void

    var body: some View {
        let choices = GridShape.choices(count)
        let current = layout == .grid ? GridShape.rows(count, columns: columns) : []
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Arrange \(count) terminal\(count == 1 ? "" : "s")").font(.panelHeading)
                Text("Click one, even the current one, to even out the sizes.").font(.panelDetail).foregroundStyle(.secondary)
            }
            Grid(horizontalSpacing: 10, verticalSpacing: 10) {
                ForEach(Array(stride(from: 0, to: choices.count, by: 3)), id: \.self) { start in
                    GridRow {
                        ForEach(choices[start..<min(start + 3, choices.count)], id: \.self) { c in
                            LayoutTile(count: count, layout: .grid, columns: c,
                                       selected: GridShape.rows(count, columns: c) == current,
                                       help: "Arrange the terminals like this, with even sizes") { choose(c) }
                        }
                    }
                }
            }
        }
        .padding(14)
    }
}
