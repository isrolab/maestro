import SwiftUI

extension View {
    /// For a line you double-click: reached with Tab (with macOS's Keyboard navigation on), Return does it, and VoiceOver knows it is a button.
    func keyboardClick(_ action: @escaping () -> Void) -> some View {
        focusable(interactions: .activate)
            .onKeyPress(.return) { action(); return .handled }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { action() }
    }
}
