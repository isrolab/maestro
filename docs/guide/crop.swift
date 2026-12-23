// crop.swift <in> <x> <y> <w> <h> <out.jpg> [max width]   (pixels, top-left origin; w/h 0 = to the edge)
import AppKit
let a = CommandLine.arguments
let src = NSImage(contentsOfFile: a[1])!
var r = CGRect(origin: .zero, size: src.size)
let cg = src.cgImage(forProposedRect: &r, context: nil, hints: nil)!
var x = Int(a[2])!, y = Int(a[3])!, w = Int(a[4])!, h = Int(a[5])!
if w == 0 { w = cg.width - x }; if h == 0 { h = cg.height - y }
let c = cg.cropping(to: CGRect(x: x, y: y, width: w, height: h))!
let maxW = a.count > 7 ? Int(a[7])! : c.width
let scale = min(1, Double(maxW) / Double(c.width))
let ow = Int(Double(c.width) * scale), oh = Int(Double(c.height) * scale)
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: ow, pixelsHigh: oh, bitsPerSample: 8, samplesPerPixel: 4,
                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
NSGraphicsContext.current!.cgContext.interpolationQuality = .high
NSGraphicsContext.current!.cgContext.draw(c, in: CGRect(x: 0, y: 0, width: ow, height: oh))
let out = a[6]
let type: NSBitmapImageRep.FileType = out.hasSuffix(".png") ? .png : .jpeg
try! rep.representation(using: type, properties: [.compressionFactor: 0.86])!.write(to: URL(fileURLWithPath: out))
