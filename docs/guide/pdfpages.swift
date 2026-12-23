import PDFKit
import AppKit
let doc = PDFDocument(url: URL(fileURLWithPath: CommandLine.arguments[1]))!
let out = CommandLine.arguments[2]
print("pages:", doc.pageCount)
for i in 0..<doc.pageCount {
    let page = doc.page(at: i)!
    let img = page.thumbnail(of: CGSize(width: 700, height: 990), for: .mediaBox)
    let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
    try! rep.representation(using: .jpeg, properties: [.compressionFactor: 0.7])!.write(to: URL(fileURLWithPath: "\(out)/p\(String(format: "%02d", i + 1)).jpg"))
}
