import AppKit
import SwiftUI
import Testing
@testable import Maestro

/// The panel's saved place is per orientation, so nothing but `UsageBarController.fit` may resize it: a hosting view
/// as the window's content view did, even while hidden, and saved the new size under the old orientation's name.
@MainActor struct UsageBarPanelTests {
    @Observable final class Shape { var tall = false }
    struct Box: View {
        let shape: Shape
        var body: some View { Color.black.frame(width: shape.tall ? 60 : 300, height: shape.tall ? 400 : 40).fixedSize() }
    }

    @Test func contentNeverResizesThePanel() async throws {
        let shape = Shape()
        let host = NSHostingView(rootView: Box(shape: shape))
        let panel = UsageBarPanel(contentRect: NSRect(x: 100, y: 100, width: 300, height: 40),
                                  styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.embed(host)
        panel.layoutIfNeeded()
        let before = panel.frame
        shape.tall = true
        try await Task.sleep(for: .milliseconds(300))
        host.invalidateIntrinsicContentSize()
        panel.layoutIfNeeded()
        #expect(panel.frame == before)
        #expect(host.intrinsicContentSize == CGSize(width: 60, height: 400))
    }
}
