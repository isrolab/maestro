import AppKit
import SwiftUI

/// A green light running around a terminal while Claude works in it (the user's request, 2026-12-30, after a recording of
/// a terminal tab: same green, same fade, same rhythm). Core Animation moves it, so the app does nothing meanwhile:
/// four strips 2 pt thick, one per edge, each showing its part of one pattern that slides along the whole border.
struct WorkingRing: NSViewRepresentable {
    @Environment(\.accessibilityReduceMotion) private var still

    /// Only while Claude works; a terminal that needs you has its orange border instead.
    static func isShown(_ status: InstanceStatus, needsAttention: Bool) -> Bool { status == .working && !needsAttention }

    func makeNSView(context: Context) -> WorkingRingView { WorkingRingView() }
    func updateNSView(_ view: WorkingRingView, context: Context) { view.still = still }
}

/// Where the pattern is on one edge. Positions run clockwise around the border from its top left corner.
struct RingEdge: Equatable {
    enum Side: CaseIterable { case top, right, bottom, left }
    let side: Side
    let length: CGFloat
    /// The first point of the pattern on this edge, and how many lights long it is there: one more than the edge needs, for the slide.
    let start: CGFloat
    let lights: Int

    static func edges(_ size: CGSize, spacing: CGFloat) -> [RingEdge] {
        var position: CGFloat = 0
        return Side.allCases.map { side in
            let length = side == .top || side == .bottom ? size.width : size.height
            defer { position += length }
            let first = (position / spacing).rounded(.down) - 1
            let last = ((position + length) / spacing).rounded(.up)
            return RingEdge(side: side, length: length, start: first * spacing - position, lights: Int(last - first))
        }
    }
}

final class WorkingRingView: NSView {
    static let thickness: CGFloat = 2
    /// The time from one light to the next at any point; there are two on the border, so a lap takes twice that.
    static let period: CFTimeInterval = 1.5
    static let green = NSColor(srgbRed: 10 / 255, green: 249 / 255, blue: 15 / 255, alpha: 1)

    /// Reduce Motion: a plain green border.
    var still = false { didSet { if still != oldValue { rebuild() } } }
    private var builtFor = CGSize.zero

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func layout() {
        super.layout()
        if bounds.size != builtFor { rebuild() }
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { rebuild() }      // layers lose their animations out of a window
    }

    private func rebuild() {
        builtFor = bounds.size
        layer?.sublayers = nil
        let size = bounds.size, t = Self.thickness
        guard let layer, size.width > 2 * t, size.height > 2 * t else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        layer.borderWidth = still ? t : 0
        layer.borderColor = Self.green.withAlphaComponent(0.7).cgColor
        if still { return }

        let spacing = size.width + size.height      // half the border: two lights, opposite each other
        for edge in RingEdge.edges(size, spacing: spacing) {
            let strip = CALayer(), light = CAGradientLayer()
            strip.masksToBounds = true
            let long = CGFloat(edge.lights) * spacing
            // The pattern runs left to right on top, down on the right, and back: against the axis on two sides.
            let backwards = edge.side == .right || edge.side == .bottom
            let vertical = edge.side == .right || edge.side == .left
            let origin = backwards ? edge.length - edge.start - long : edge.start
            switch edge.side {
            case .top: strip.frame = CGRect(x: 0, y: size.height - t, width: size.width, height: t)
            case .bottom: strip.frame = CGRect(x: 0, y: 0, width: size.width, height: t)
            case .left: strip.frame = CGRect(x: 0, y: 0, width: t, height: size.height)
            case .right: strip.frame = CGRect(x: size.width - t, y: 0, width: t, height: size.height)
            }
            light.frame = vertical ? CGRect(x: 0, y: origin, width: t, height: long) : CGRect(x: origin, y: 0, width: long, height: t)
            let near = CGPoint(x: vertical ? 0.5 : 0, y: vertical ? 0 : 0.5), far = CGPoint(x: vertical ? 0.5 : 1, y: vertical ? 1 : 0.5)
            light.startPoint = backwards ? far : near
            light.endPoint = backwards ? near : far
            // One light: fades in, stays, fades out, then nothing until the next (measured on the recording).
            let stops: [(CGFloat, CGFloat)] = [(0, 0), (0.3, 1), (0.45, 1), (0.75, 0)]
            let all = (0..<edge.lights).flatMap { n in stops.map { ((CGFloat(n) + $0.0) / CGFloat(edge.lights), $0.1) } }
            light.locations = all.map { NSNumber(value: Double($0.0)) }
            light.colors = all.map { Self.green.withAlphaComponent($0.1).cgColor }
            strip.addSublayer(light)
            layer.addSublayer(strip)

            let slide = CABasicAnimation(keyPath: vertical ? "transform.translation.y" : "transform.translation.x")
            slide.fromValue = 0
            slide.toValue = backwards ? -spacing : spacing
            slide.duration = Self.period
            slide.repeatCount = .infinity
            slide.isRemovedOnCompletion = false
            // From the clock, so that every terminal keeps the same rhythm and a resize doesn't restart it.
            slide.timeOffset = CACurrentMediaTime().truncatingRemainder(dividingBy: Self.period)
            slide.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
            light.add(slide, forKey: "slide")
        }
    }
}
