import AppKit
import SwiftUI

/// Categorical colors (validated reference palette), light and dark variants.
enum Palette {
    private static let slots: [(light: UInt32, dark: UInt32)] = [
        (0x257de0, 0x338ced), (0xf47230, 0xe76624), (0x00b894, 0x00a888), (0xf2a600, 0xd28e05),
        (0xee7fac, 0xe24d8b), (0x008a17, 0x0aac23), (0x6a4ce2, 0x9887ef), (0xec4647, 0xeb6263),
    ]

    static func adaptive(_ slot: Int) -> Color {
        let sl = slots[slot % slots.count]
        return Color(nsColor: NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(hex: dark ? sl.dark : sl.light)
        })
    }

    /// One-series charts (tokens per hour, bar lists, the heatmap).
    static let chart = adaptive(0)
    /// Timeline states: working green, waiting for you blue (the user's choice: orange looked like an alarm all day).
    static let working = adaptive(5)
    static let waiting = adaptive(0)

    /// A model family's colour in the charts by model; "Other" takes the violet slot.
    static func color(for family: ModelFamily) -> Color {
        adaptive(family == .other ? 6 : ModelFamily.allCases.firstIndex(of: family) ?? 0)
    }
}

/// The text sizes of a Maestro window's panels, below the usage bar's row (the user's rule: its figures matter most, so
/// panels must not look bigger or heavier). Use these in the panels and pane headers instead of .headline, .callout, .caption;
/// .caption2 is medium weight on macOS, hence heavier than it looks in code.
extension Font {
    static let panelHeading = Font.system(size: 11, weight: .semibold)
    static let panelText = Font.system(size: 10)
    static let panelDetail = Font.system(size: 9)
    static let panelFigure = Font.system(size: 13, weight: .semibold)
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
                  blue: CGFloat(hex & 0xff) / 255, alpha: 1)
    }
}

struct StatTile: View {
    let title: String
    let value: String
    let detail: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.panelText).foregroundStyle(.secondary)
            Text(value).font(.panelFigure.monospacedDigit())
            Text(detail).font(.panelDetail).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }
}
