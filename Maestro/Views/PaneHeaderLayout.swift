import SwiftUI

/// The rows of a terminal's title bar: one when the pane is wide, two (the figures below) when it is narrow.
/// Panes side by side take the same form, the one that fits the narrowest: their terminals then start at the same height,
/// and so do Claude's prompts at the bottom. Only the widths decide, never the texts: a row that came and went with them would resize the terminal,
/// and Claude Code would redraw its whole screen each time.
struct PaneHeaderLayout<Name: View, Title: View, Status: View, Figures: View, Buttons: View>: View {
    @ViewBuilder let name: Name
    /// The session's title: the first to go when there is little room.
    @ViewBuilder let title: Title
    @ViewBuilder let status: Status
    @ViewBuilder let figures: Figures
    @ViewBuilder let buttons: Buttons
    @Environment(\.paneRowNarrowest) private var narrowest

    var body: some View {
        // ViewThatFits compares ideal widths, so each form is taken from its own width up.
        ViewThatFits(in: .horizontal) {
            if narrowest >= PaneHeaderWidth.oneRow + 2 * PaneHeaderWidth.margin { HStack(spacing: 8) {
                name.layoutPriority(1.5)
                title
                Spacer(minLength: 4)
                status.layoutPriority(1)
                figures.layoutPriority(2)
                buttons.layoutPriority(3)
            }
            .frame(minWidth: PaneHeaderWidth.oneRow, idealWidth: PaneHeaderWidth.oneRow, maxWidth: .infinity) }
            twoRows(titled: true)
                .frame(minWidth: PaneHeaderWidth.titled, idealWidth: PaneHeaderWidth.titled, maxWidth: .infinity)
            twoRows(titled: false)
                .frame(minWidth: 0, maxWidth: .infinity)
        }
    }

    private func twoRows(titled: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: titled ? 8 : 6) {
                name.layoutPriority(1)
                if titled { title }
                Spacer(minLength: 0)
                status
                buttons.layoutPriority(3)
            }
            figures.frame(maxWidth: .infinity, alignment: .leading).frame(height: 13)
        }
    }
}

enum PaneHeaderWidth {
    /// Room for everything in one row, the longest usual texts included.
    static let oneRow: CGFloat = 700
    /// Two rows, with room for the session's title.
    static let titled: CGFloat = 380
    /// Left and right of the header.
    static let margin: CGFloat = 8
}

/// An instance's figures, the same as in Activity's "Running instances": tokens, context, CPU and RAM, plus the lines
/// changed when there is room.
struct PaneFigures: View {
    let tokens: Int
    let context: Double?
    let compactions: Int
    let cpu: Double
    let memory: UInt64
    let linesAdded: Int
    let linesRemoved: Int

    var body: some View {
        ViewThatFits(in: .horizontal) {
            if linesAdded + linesRemoved > 0 { row(lines: true, labels: true) }
            row(lines: false, labels: true)
            row(lines: false, labels: false)
        }
        .font(.panelText.monospacedDigit()).foregroundStyle(.secondary)
    }

    private func row(lines: Bool, labels: Bool) -> some View {
        HStack(spacing: 8) {
            if lines {
                Text("+\(linesAdded) −\(linesRemoved)")
                    .help("Lines added and removed by Claude in this session")
            }
            Text(Fmt.tokens(tokens) + (labels ? " tok" : ""))
                .help("Tokens used by this instance's sessions")
            ContextGauge(percent: context, compactions: compactions)
            Text("CPU \(cpu, specifier: "%.0f")%")
                .help("CPU used by this instance and the programs it runs (100% = one core)")
            Text((labels ? "RAM " : "") + Fmt.bytes(memory))
                .help("Memory used by this instance and the programs it runs")
        }
        .lineLimit(1).fixedSize()
    }
}
