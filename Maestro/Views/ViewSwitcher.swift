import SwiftUI

/// The switch between a window's two views, in the middle of the toolbar: both names with their icon, the current one
/// highlighted. Not a segmented picker: in a toolbar that shows the icon or the name, never both.
struct ViewSwitcher: View {
    let role: WindowRole
    /// Names only when the window is too narrow for the icons too.
    var icons = true
    let choose: (WindowRole) -> Void

    /// Fixed, so that `ToolbarSpace` can count on it.
    nonisolated static func width(icons: Bool) -> CGFloat { 2 * half(icons: icons) + 4 }
    private nonisolated static func half(icons: Bool) -> CGFloat { icons ? 114 : 84 }

    var body: some View {
        HStack(spacing: 0) {
            button(.terminals, "terminal", help: "Terminals: Claude instances side by side")
            button(.dashboard, "chart.bar.xaxis",
                   help: "Dashboard: the Activity and Code panels across the whole window (good for a side screen). Terminals keep running")
        }
        .padding(.horizontal, 2)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("View")
    }

    private func button(_ target: WindowRole, _ icon: String, help: String) -> some View {
        let selected = role == target
        return Button { choose(target) } label: {
            HStack(spacing: 6) {
                if icons { Image(systemName: icon).font(.system(size: 13, weight: .medium)) }
                Text(target.label).font(.system(size: 13, weight: .semibold)).lineLimit(1).fixedSize()
            }
            .foregroundStyle(selected ? .primary : .secondary)
            .frame(width: Self.half(icons: icons), height: 28)
            .background(Color.primary.opacity(selected ? 0.18 : 0), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(help)
    }
}
