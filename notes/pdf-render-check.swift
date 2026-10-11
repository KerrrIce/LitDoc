// check <original> <candidate>: renders every page of both with PDFKit (~43 dpi) and reports
// pages, links, and the share of the original's ink that turned blank per page.
import PDFKit
func gray(_ page: PDFPage, _ w: Int, _ h: Int) -> [UInt8] {
    let cs = CGColorSpaceCreateDeviceGray()
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: cs, bitmapInfo: CGImageAlphaInfo.none.rawValue)!
    ctx.setFillColor(gray: 1, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    let box = page.bounds(for: .mediaBox)
    ctx.scaleBy(x: CGFloat(w) / box.width, y: CGFloat(h) / box.height)
    page.draw(with: .mediaBox, to: ctx)
    return Array(UnsafeBufferPointer(start: ctx.data!.assumingMemoryBound(to: UInt8.self), count: w * h))
}
func links(_ d: PDFDocument) -> Int { (0..<d.pageCount).reduce(0) { $0 + d.page(at: $1)!.annotations.filter { $0.type == "Link" }.count } }
let a = PDFDocument(url: URL(fileURLWithPath: CommandLine.arguments[1]))!
guard let b = PDFDocument(url: URL(fileURLWithPath: CommandLine.arguments[2])) else { print("UNREADABLE"); exit(1) }
var worst = (0, 0.0); var bad: [String] = []
for i in 0..<min(a.pageCount, b.pageCount) {
    let box = a.page(at: i)!.bounds(for: .mediaBox); let w = Int(box.width * 0.6), h = Int(box.height * 0.6)
    let x = gray(a.page(at: i)!, w, h), y = gray(b.page(at: i)!, w, h)
    var ink = 0, lost = 0
    for j in 0..<x.count where x[j] < 200 { ink += 1; if y[j] > 245 { lost += 1 } }
    let pct = ink == 0 ? 0 : Double(lost) * 100 / Double(ink)
    if pct > worst.1 { worst = (i + 1, pct) }
    if pct > 20 { bad.append(String(format: "p%d %.0f%%", i + 1, pct)) }
}
print(String(format: "pages %d/%d  links %d/%d  worst p%d %.1f%%  %@", b.pageCount, a.pageCount, links(b), links(a), worst.0, worst.1, bad.isEmpty ? "" : "LOST: " + bad.joined(separator: ", ")))
