// Renders the icon candidates compared in docs/design/icon-options.png (A = the previous icon, passed as a PNG).
// Usage: swift scripts/icon-variants.swift <out-dir> <previous-icon.png>
import AppKit

let space = CGColorSpace(name: CGColorSpace.sRGB)!
func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255, blue: CGFloat(hex & 0xff) / 255, alpha: a)
}
func grad(_ c: [UInt32], _ loc: [CGFloat]? = nil) -> CGGradient {
    CGGradient(colorsSpace: space, colors: c.map { rgb($0) } as CFArray, locations: loc ?? c.indices.map { CGFloat($0) / CGFloat(max(c.count - 1, 1)) })!
}
func render(_ px: Int, _ draw: (CGContext) -> Void) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
    draw(ctx)
    NSGraphicsContext.restoreGraphicsState()
    return rep
}
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let tile = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)
let C = CGPoint(x: 512, y: 512)

func withTile(_ ctx: CGContext, _ colors: [UInt32], _ content: () -> Void) {
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: rgb(0, 0.35))
    ctx.addPath(tile); ctx.setFillColor(rgb(colors[0])); ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(tile); ctx.clip()
    ctx.drawLinearGradient(grad(colors), start: CGPoint(x: 200, y: 924), end: CGPoint(x: 824, y: 100), options: [])
    content()
    ctx.drawLinearGradient(grad([0xffffff, 0xffffff]).self, start: .zero, end: .zero, options: [])
    let hl = CGGradient(colorsSpace: space, colors: [rgb(0xffffff, 0.10), rgb(0xffffff, 0)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(hl, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 660), options: [])
    ctx.restoreGState()
}
func sparklePath(_ p: CGPoint, _ R: CGFloat, waist: CGFloat = 0.12) -> CGPath {
    let path = CGMutablePath()
    let pts = [CGPoint(x: p.x, y: p.y + R), CGPoint(x: p.x + R, y: p.y), CGPoint(x: p.x, y: p.y - R), CGPoint(x: p.x - R, y: p.y)]
    path.move(to: pts[0])
    for i in 0..<4 {
        let a = pts[i], b = pts[(i + 1) % 4]
        path.addQuadCurve(to: b, control: CGPoint(x: p.x + (a.x + b.x - 2 * p.x) * waist, y: p.y + (a.y + b.y - 2 * p.y) * waist))
    }
    path.closeSubpath()
    return path
}
func sparkle(_ ctx: CGContext, _ p: CGPoint, _ R: CGFloat, _ colors: [UInt32] = [0xffffff, 0xd9ccff], glow: UInt32 = 0xb9a6ff) {
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: R * 0.3, color: rgb(glow, 0.9))
    ctx.addPath(sparklePath(p, R)); ctx.setFillColor(rgb(colors[0])); ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(sparklePath(p, R)); ctx.clip()
    ctx.drawLinearGradient(grad(colors), start: CGPoint(x: p.x, y: p.y + R), end: CGPoint(x: p.x, y: p.y - R), options: [])
    ctx.restoreGState()
}
func glowDot(_ ctx: CGContext, _ p: CGPoint, _ r: CGFloat, _ c: UInt32) {
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: r * 1.6, color: rgb(c, 1))
    ctx.setFillColor(rgb(c)); ctx.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
    ctx.restoreGState()
}
let hues: [UInt32] = [0x22d3ee, 0xa78bfa, 0x34d399, 0xfb923c]

// 1. Four panes: parallel Claude terminals around an AI sparkle.
func panes(_ ctx: CGContext) {
    withTile(ctx, [0x0f172a, 0x1e293b]) {
        let g: CGFloat = 30, x0: CGFloat = 180, w = (664 - g) / 2
        for i in 0..<4 {
            let col = CGFloat(i % 2), row = CGFloat(1 - i / 2)
            let r = CGRect(x: x0 + col * (w + g), y: x0 + row * (w + g), width: w, height: w)
            let p = CGPath(roundedRect: r, cornerWidth: 46, cornerHeight: 46, transform: nil)
            ctx.addPath(p); ctx.setFillColor(rgb(0x060a14)); ctx.fillPath()
            ctx.addPath(p); ctx.setStrokeColor(rgb(hues[i], 0.85)); ctx.setLineWidth(10); ctx.strokePath()
            // prompt chevron + text line
            ctx.setStrokeColor(rgb(hues[i])); ctx.setLineWidth(20); ctx.setLineCap(.round); ctx.setLineJoin(.round)
            let px = r.minX + 52, py = r.maxY - 78
            ctx.move(to: CGPoint(x: px, y: py + 26)); ctx.addLine(to: CGPoint(x: px + 30, y: py)); ctx.addLine(to: CGPoint(x: px, y: py - 26)); ctx.strokePath()
            ctx.setStrokeColor(rgb(0xe2e8f0, 0.55)); ctx.setLineWidth(16)
            ctx.move(to: CGPoint(x: px + 66, y: py)); ctx.addLine(to: CGPoint(x: px + 66 + (i % 2 == 0 ? 120 : 80), y: py)); ctx.strokePath()
            ctx.setStrokeColor(rgb(0xe2e8f0, 0.25))
            ctx.move(to: CGPoint(x: px, y: py - 70)); ctx.addLine(to: CGPoint(x: px + 150, y: py - 70)); ctx.strokePath()
        }
        ctx.setFillColor(rgb(0x0f172a)); ctx.fillEllipse(in: CGRect(x: C.x - 128, y: C.y - 128, width: 256, height: 256))
        sparkle(ctx, C, 120)
    }
}

// 2. Radar: a scope with a sweep and blips (instances).
func radar(_ ctx: CGContext) {
    withTile(ctx, [0x021a1c, 0x063b3f]) {
        ctx.setStrokeColor(rgb(0x5eead4, 0.28)); ctx.setLineWidth(6)
        for r: CGFloat in [130, 230, 330] { ctx.strokeEllipse(in: CGRect(x: C.x - r, y: C.y - r, width: 2 * r, height: 2 * r)) }
        ctx.move(to: CGPoint(x: C.x - 330, y: C.y)); ctx.addLine(to: CGPoint(x: C.x + 330, y: C.y))
        ctx.move(to: CGPoint(x: C.x, y: C.y - 330)); ctx.addLine(to: CGPoint(x: C.x, y: C.y + 330)); ctx.strokePath()
        // sweep: stacked thin wedges fading out
        let a0 = CGFloat.pi * 0.25
        for k in 0..<40 {
            let a = a0 + CGFloat(k) * 0.022
            ctx.move(to: C); ctx.addArc(center: C, radius: 330, startAngle: a, endAngle: a + 0.024, clockwise: false); ctx.closePath()
            ctx.setFillColor(rgb(0x2dd4bf, 0.42 * (1 - CGFloat(k) / 40))); ctx.fillPath()
        }
        ctx.setStrokeColor(rgb(0x99f6e4)); ctx.setLineWidth(10); ctx.setLineCap(.round)
        ctx.move(to: C); ctx.addLine(to: CGPoint(x: C.x + cos(a0) * 330, y: C.y + sin(a0) * 330)); ctx.strokePath()
        for (p, c) in zip([CGPoint(x: 700, y: 640), CGPoint(x: 330, y: 690), CGPoint(x: 360, y: 340), CGPoint(x: 680, y: 330)], hues) {
            glowDot(ctx, p, 22, c)
        }
        sparkle(ctx, C, 105, [0xffffff, 0xccfbf1], glow: 0x5eead4)
    }
}

// 3. Orbit: agents orbiting an AI core.
func orbit(_ ctx: CGContext) {
    withTile(ctx, [0x0b0820, 0x2a1659]) {
        let glow = CGGradient(colorsSpace: space, colors: [rgb(0x8b5cf6, 0.6), rgb(0x8b5cf6, 0)] as CFArray, locations: [0, 1])!
        ctx.drawRadialGradient(glow, startCenter: C, startRadius: 0, endCenter: C, endRadius: 320, options: [])
        let tilts: [CGFloat] = [0.5, -0.5]
        var sats: [CGPoint] = []
        for (j, t) in tilts.enumerated() {
            ctx.saveGState()
            ctx.translateBy(x: C.x, y: C.y); ctx.rotate(by: t)
            ctx.setStrokeColor(rgb(0xc4b5fd, 0.45)); ctx.setLineWidth(9)
            ctx.strokeEllipse(in: CGRect(x: -330, y: -130, width: 660, height: 260))
            ctx.restoreGState()
            for s in [0.6 + CGFloat(j) * 0.9, 3.6 + CGFloat(j) * 0.7] {
                let ex = 330 * cos(s), ey = 130 * sin(s)
                sats.append(CGPoint(x: C.x + ex * cos(t) - ey * sin(t), y: C.y + ex * sin(t) + ey * cos(t)))
            }
        }
        for (p, c) in zip(sats, hues) { glowDot(ctx, p, 30, c) }
        sparkle(ctx, C, 150)
    }
}

// 4. Prompt: light, minimal — a terminal chevron with a sparkle cursor.
func prompt(_ ctx: CGContext) {
    withTile(ctx, [0xf8fafc, 0xe0e7ff]) {
        ctx.setStrokeColor(rgb(0x1e1b4b)); ctx.setLineWidth(92); ctx.setLineCap(.round); ctx.setLineJoin(.round)
        ctx.move(to: CGPoint(x: 260, y: 700)); ctx.addLine(to: CGPoint(x: 470, y: 512)); ctx.addLine(to: CGPoint(x: 260, y: 324)); ctx.strokePath()
        sparkle(ctx, CGPoint(x: 680, y: 430), 165, [0x7c3aed, 0x06b6d4], glow: 0xa78bfa)
        sparkle(ctx, CGPoint(x: 760, y: 650), 52, [0x8b5cf6, 0x6366f1], glow: 0xc4b5fd)
    }
}

// 5. Three screens: the multi-monitor setup.
func screens(_ ctx: CGContext) {
    withTile(ctx, [0x0b1120, 0x1e293b]) {
        func screen(_ pts: [CGPoint], _ colors: [UInt32]) {
            let p = CGMutablePath(); p.addLines(between: pts); p.closeSubpath()
            ctx.saveGState(); ctx.addPath(p); ctx.clip()
            ctx.drawLinearGradient(grad(colors), start: CGPoint(x: 0, y: 760), end: CGPoint(x: 0, y: 300), options: [])
            ctx.restoreGState()
            ctx.addPath(p); ctx.setStrokeColor(rgb(0xe2e8f0, 0.8)); ctx.setLineWidth(12); ctx.setLineJoin(.round); ctx.strokePath()
        }
        screen([CGPoint(x: 160, y: 690), CGPoint(x: 330, y: 660), CGPoint(x: 330, y: 380), CGPoint(x: 160, y: 350)], [0x0e7490, 0x164e63])
        screen([CGPoint(x: 864, y: 690), CGPoint(x: 694, y: 660), CGPoint(x: 694, y: 380), CGPoint(x: 864, y: 350)], [0x6d28d9, 0x3b0764])
        screen([CGPoint(x: 350, y: 700), CGPoint(x: 674, y: 700), CGPoint(x: 674, y: 340), CGPoint(x: 350, y: 340)], [0x312e81, 0x1e1b4b])
        // side-screen content: bars and lines
        ctx.setFillColor(rgb(0x67e8f9, 0.8))
        for (i, h) in [70, 120, 90, 150].enumerated() { ctx.fill(CGRect(x: 192 + i * 30, y: 420, width: 18, height: h)) }
        ctx.setStrokeColor(rgb(0xe9d5ff, 0.7)); ctx.setLineWidth(14); ctx.setLineCap(.round)
        for (i, l) in [100, 70, 110, 60].enumerated() {
            ctx.move(to: CGPoint(x: 730, y: 600 - i * 50)); ctx.addLine(to: CGPoint(x: 730 + l, y: 600 - i * 50)); ctx.strokePath()
        }
        // stand
        ctx.setFillColor(rgb(0xcbd5e1, 0.8))
        ctx.fill(CGRect(x: 492, y: 270, width: 40, height: 70))
        ctx.addPath(CGPath(roundedRect: CGRect(x: 420, y: 250, width: 184, height: 26), cornerWidth: 13, cornerHeight: 13, transform: nil)); ctx.fillPath()
        sparkle(ctx, CGPoint(x: 512, y: 520), 120)
    }
}

// 6. Chip: an AI processor with a sparkle die.
func chip(_ ctx: CGContext) {
    withTile(ctx, [0x082f49, 0x0c4a6e]) {
        ctx.setFillColor(rgb(0x7dd3fc, 0.9))
        for i in 0..<5 {
            let o = 340 + CGFloat(i) * 86
            for r in [CGRect(x: o - 14, y: 200, width: 28, height: 90), CGRect(x: o - 14, y: 734, width: 28, height: 90),
                      CGRect(x: 200, y: o - 14, width: 90, height: 28), CGRect(x: 734, y: o - 14, width: 90, height: 28)] {
                ctx.addPath(CGPath(roundedRect: r, cornerWidth: 12, cornerHeight: 12, transform: nil)); ctx.fillPath()
            }
        }
        let die = CGPath(roundedRect: CGRect(x: 270, y: 270, width: 484, height: 484), cornerWidth: 70, cornerHeight: 70, transform: nil)
        ctx.saveGState(); ctx.addPath(die); ctx.clip()
        ctx.drawLinearGradient(grad([0x1e293b, 0x0f172a]), start: CGPoint(x: 0, y: 754), end: CGPoint(x: 0, y: 270), options: [])
        ctx.restoreGState()
        ctx.saveGState(); ctx.addPath(die.copy(strokingWithWidth: 14, lineCap: .round, lineJoin: .round, miterLimit: 4)); ctx.clip()
        ctx.drawLinearGradient(grad([0x22d3ee, 0xa78bfa]), start: CGPoint(x: 270, y: 754), end: CGPoint(x: 754, y: 270), options: [])
        ctx.restoreGState()
        sparkle(ctx, C, 150, [0xffffff, 0xbae6fd], glow: 0x38bdf8)
    }
}

let dir = CommandLine.arguments[1]
let current = NSImage(contentsOfFile: CommandLine.arguments[2])!.cgImage(forProposedRect: nil, context: nil, hints: nil)!
let variants: [(String, String, (CGContext) -> Void)] = [
    ("A", "Current — dial + sparkle", { $0.draw(current, in: CGRect(x: 0, y: 0, width: 1024, height: 1024)) }),
    ("B", "Panes — 4 terminals", panes), ("C", "Radar — instances as blips", radar), ("D", "Orbit — agents around a core", orbit),
    ("E", "Prompt — light & minimal", prompt), ("F", "Three screens", screens), ("G", "Chip — AI processor", chip),
]
var images: [CGImage] = []
for (k, _, f) in variants {
    let rep = render(1024, f)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(dir)/icon-\(k).png"))
    images.append(rep.cgImage!)
}
// Contact sheet: big preview + Dock (64) and menu (32/16) sizes, on light and dark strips.
let cols = 4, cellW: CGFloat = 420, cellH: CGFloat = 560
let W = CGFloat(cols) * cellW, H = CGFloat((variants.count + cols - 1) / cols) * cellH
let sheet = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W), pixelsHigh: Int(H), bitsPerSample: 8, samplesPerPixel: 4,
                             hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: sheet)
let s = NSGraphicsContext.current!.cgContext
s.interpolationQuality = .high
s.setFillColor(rgb(0xf4f4f5)); s.fill(CGRect(x: 0, y: 0, width: W, height: H))
for (i, (k, name, _)) in variants.enumerated() {
    let x = CGFloat(i % cols) * cellW, y = H - CGFloat(i / cols + 1) * cellH
    s.draw(images[i], in: CGRect(x: x + 30, y: y + 150, width: 360, height: 360))
    s.setFillColor(rgb(0x27272a)); s.fill(CGRect(x: x + 30, y: y + 60, width: 360, height: 84))
    s.draw(images[i], in: CGRect(x: x + 50, y: y + 70, width: 64, height: 64))
    s.draw(images[i], in: CGRect(x: x + 140, y: y + 86, width: 32, height: 32))
    s.draw(images[i], in: CGRect(x: x + 196, y: y + 94, width: 16, height: 16))
    let label = "\(k)  \(name)" as NSString
    label.draw(at: CGPoint(x: x + 34, y: y + 516), withAttributes: [.font: NSFont.systemFont(ofSize: 22, weight: .semibold), .foregroundColor: NSColor(white: 0.1, alpha: 1)])
    ("Dock · Finder · menu sizes" as NSString).draw(at: CGPoint(x: x + 34, y: y + 30), withAttributes: [.font: NSFont.systemFont(ofSize: 15), .foregroundColor: NSColor(white: 0.4, alpha: 1)])
}
NSGraphicsContext.restoreGraphicsState()
try! sheet.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(dir)/icon-options.png"))
print("ok")
