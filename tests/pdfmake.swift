//   pdfmake <out.pdf> [--blank] [--password <pw>]
// A one-page PDF with one line of text drawn into a bitmap (CoreGraphics, no AppKit
// context needed), optionally encrypted with a user password (P3: Cloppy must refuse
// encrypted PDFs before gs runs). --blank makes an EMPTY page — paired with
// `qpdf --recompress-flate --compression-level=9 --object-streams=generate` that is the
// P5 fixture: already optimal (gs rewrites it LARGER, so "not smaller → Already optimal").

import AppKit
import PDFKit

let args = Array(CommandLine.arguments.dropFirst())
guard let output = args.first(where: { !$0.hasPrefix("--") }) else {
    FileHandle.standardError.write("usage: pdfmake <out.pdf> [--password <pw>]\n".data(using: .utf8)!)
    exit(64)
}
var password: String?
if let index = args.firstIndex(of: "--password"), index + 1 < args.count {
    password = args[index + 1]
}

// One line of text into a small RGB bitmap → NSImage → PDFPage.
let width = 400
let height = 300
let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                        bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
context.fill(CGRect(x: 0, y: 0, width: width, height: height))
context.setFillColor(CGColor(red: 0.1, green: 0.1, blue: 0.1, alpha: 1))
let text = "Cloppy J06 test document" as CFString
let font = CTFontCreateWithName("Helvetica" as CFString, 24, nil)
let attributes = [kCTFontAttributeName: font]
let line = CTLineCreateWithAttributedString(
    CFAttributedStringCreate(nil, text, attributes as CFDictionary)!)
let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
context.textPosition = CGPoint(x: 40, y: CGFloat(height) / 2 - bounds.height / 2)
CTLineDraw(line, context)
let image = NSImage(cgImage: context.makeImage()!, size: NSSize(width: width, height: height))

let document = PDFDocument()
if args.contains("--blank") {
    document.insert(PDFPage(), at: 0)   // the P5 base: a truly empty page
} else if let page = PDFPage(image: image) {
    document.insert(page, at: 0)
}
let url = URL(fileURLWithPath: output)
let ok: Bool
if let password {
    ok = document.write(to: url, withOptions: [.userPasswordOption: password,
                                               .ownerPasswordOption: password + "-owner"])
} else {
    ok = document.write(to: url)
}
let message = (ok ? "pdfmake: wrote \(output)" : "pdfmake: write failed") + "\n"
FileHandle.standardError.write(message.data(using: .utf8)!)
exit(ok ? 0 : 1)
