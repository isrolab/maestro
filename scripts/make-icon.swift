// Draws the Maestro app icon (1024×1024 PNG): a terminal prompt chevron with an AI sparkle as its cursor.
// Usage: swift scripts/make-icon.swift <output.png>
// Then: scripts/make-icon.sh regenerates every size in Maestro/Assets.xcassets/AppIcon.appiconset.
import AppKit

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon.png"
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024, bitsPerSample: 8, samplesPerPixel: 4,
                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext
let space = CGColorSpace(name: CGColorSpace.sRGB)!
func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255, blue: CGFloat(hex & 0xff) / 255, alpha: a)
}
func grad(_ c: [UInt32]) -> CGGradient {
    CGGradient(colorsSpace: space, colors: c.map { rgb($0) } as CFArray, locations: c.indices.map { CGFloat($0) / CGFloat(max(c.count - 1, 1)) })!
}

// macOS icon grid: 824×824 body, 100 px margin.
let tile = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 185, cornerHeight: 185, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: rgb(0, 0.35))
ctx.addPath(tile); ctx.setFillColor(rgb(0xf8fafc)); ctx.fillPath()
ctx.restoreGState()
ctx.saveGState()
ctx.addPath(tile); ctx.clip()
// Background: near-white → soft indigo.
ctx.drawLinearGradient(grad([0xf8fafc, 0xe0e7ff]), start: CGPoint(x: 200, y: 924), end: CGPoint(x: 824, y: 100), options: [])

// The prompt chevron ">".
ctx.setStrokeColor(rgb(0x1e1b4b)); ctx.setLineWidth(92); ctx.setLineCap(.round); ctx.setLineJoin(.round)
ctx.move(to: CGPoint(x: 260, y: 700)); ctx.addLine(to: CGPoint(x: 470, y: 512)); ctx.addLine(to: CGPoint(x: 260, y: 324)); ctx.strokePath()

// AI sparkle: a four-point star with concave sides.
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
func sparkle(_ p: CGPoint, _ R: CGFloat, _ colors: [UInt32], glow: UInt32) {
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: R * 0.3, color: rgb(glow, 0.9))
    ctx.addPath(sparklePath(p, R)); ctx.setFillColor(rgb(colors[0])); ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(sparklePath(p, R)); ctx.clip()
    ctx.drawLinearGradient(grad(colors), start: CGPoint(x: p.x, y: p.y + R), end: CGPoint(x: p.x, y: p.y - R), options: [])
    ctx.restoreGState()
}
sparkle(CGPoint(x: 680, y: 430), 165, [0x7c3aed, 0x06b6d4], glow: 0xa78bfa)   // the "cursor"
sparkle(CGPoint(x: 760, y: 650), 52, [0x8b5cf6, 0x6366f1], glow: 0xc4b5fd)

// Subtle top highlight.
let hl = CGGradient(colorsSpace: space, colors: [rgb(0xffffff, 0.10), rgb(0xffffff, 0)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(hl, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 660), options: [])
ctx.restoreGState()

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("wrote \(out)")
