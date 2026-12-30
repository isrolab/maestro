import AppKit

/// Tells at once when a terminal of a window gets the focus: the half-second poll (`AppModel.tick`) would dim the others
/// late. The poll still covers a switch between two windows.
@MainActor
final class TerminalFocus {
    private weak var window: NSWindow?
    private var observation: NSKeyValueObservation?

    func watch(_ window: NSWindow, focused: @escaping @MainActor (UUID) -> Void) {
        guard window !== self.window else { return }
        self.window = window
        observation = window.observe(\.firstResponder) { window, _ in
            MainActor.assumeIsolated {
                if window.isKeyWindow, let id = (window.firstResponder as? MaestroTerminalView)?.owner?.id { focused(id) }
            }
        }
    }
}
