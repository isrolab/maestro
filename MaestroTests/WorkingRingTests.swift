import AppKit
import Testing
@testable import Maestro

@MainActor struct WorkingRingTests {
    @Test func onlyWhileClaudeWorks() {
        #expect(WorkingRing.isShown(.working, needsAttention: false))
        #expect(!WorkingRing.isShown(.working, needsAttention: true))
        for status in [InstanceStatus.starting, .waiting, .idle, .shell, .exited] {
            #expect(!WorkingRing.isShown(status, needsAttention: false))
        }
    }

    @Test(arguments: [CGSize(width: 900, height: 500), CGSize(width: 260, height: 1100), CGSize(width: 700, height: 700)])
    func thePatternCoversEveryEdgeAndTurnsTheCorners(size: CGSize) {
        let spacing = size.width + size.height
        let edges = RingEdge.edges(size, spacing: spacing)
        var position: CGFloat = 0
        for e in edges {
            // Covered from the start of the slide to its end, one light further.
            #expect(e.start + spacing <= 0.001)
            #expect(e.start + CGFloat(e.lights) * spacing >= e.length - 0.001)
            // Its lights are where the whole border's are, so one leaves an edge as it enters the next.
            let phase = (position + e.start) / spacing
            #expect(abs(phase - phase.rounded()) < 0.0001)
            position += e.length
        }
        #expect(position == 2 * spacing)
    }

    @Test func aStripPerEdgeAndNoClicksTaken() {
        let view = WorkingRingView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        view.layout()
        #expect(view.layer?.sublayers?.count == 4)
        #expect(view.layer?.sublayers?.allSatisfy { $0.sublayers?.first?.animation(forKey: "slide") != nil } == true)
        #expect(view.hitTest(NSPoint(x: 1, y: 1)) == nil)
        view.still = true
        #expect(view.layer?.sublayers?.isEmpty ?? true)
        #expect(view.layer?.borderWidth == WorkingRingView.thickness)
    }
}
