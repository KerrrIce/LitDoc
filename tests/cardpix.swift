// Eye-free measurement of a card snapshot's caption band (tests/J06.sh, J06 round 2):
//   cardpix <card.png> <bottom-pixels>
// prints
//   band=<mean luminance 0…1 of the bottom <bottom-pixels> rows — the caption band>
//   lines=<bright row groups inside the band = the text lines>
//   widest=<widest line's extent in px> leftmost=<…> rightmost=<…>
//   marginok=0|1   every line inside the text area (≥12 px from the card edges, i.e.
//                  within the 10 pt horizontal padding, with slack for antialiasing)
// exit 1 when the image cannot be read. The suite asserts band ≤ 0.35 (white text is
// readable on a ≤35 % grey scrim even over a pure-white picture), lines ≥ 1 and
// marginok = 1 with widest ≤ 352 px (the 176 pt text area at 2×).

import CoreGraphics
import Foundation
import ImageIO

guard CommandLine.arguments.count == 3,
      let bottom = Int(CommandLine.arguments[2]), bottom > 0 else {
    FileHandle.standardError.write("usage: cardpix <card.png> <bottom-pixels>\n".data(using: .utf8)!)
    exit(64)
}
let path = CommandLine.arguments[1]
guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
      let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
    FileHandle.standardError.write("cardpix: unreadable: \(path)\n".data(using: .utf8)!)
    exit(1)
}
let width = image.width
let height = image.height
guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                              bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
    FileHandle.standardError.write("cardpix: no context\n".data(using: .utf8)!)
    exit(1)
}
context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
guard let base = context.data?.assumingMemoryBound(to: UInt8.self) else { exit(1) }

func luminance(_ x: Int, _ y: Int) -> Double {
    let offset = (y * width + x) * 4
    return (Double(base[offset]) + Double(base[offset + 1]) + Double(base[offset + 2])) / 765
}

// Text pixels: WHITE glyphs (all channels high) or the ORANGE warning line (red high,
// green mid — mean luminance would miss it) — any channel above 0.78 counts.
func isText(_ x: Int, _ y: Int) -> Bool {
    let offset = (y * width + x) * 4
    return Double(base[offset]) > 199 || Double(base[offset + 1]) > 199
        || Double(base[offset + 2]) > 199
}

// The caption band: the bottom `bottom` rows.
let bandTop = max(0, height - bottom)
var total = 0.0
for y in bandTop..<height {
    for x in 0..<width { total += luminance(x, y) }
}
let band = total / Double(max(1, (height - bandTop) * width))

// Text lines inside the band: rows containing bright pixels (> 0.78 — white glyphs on a
// dark scrim), grouped into contiguous runs; a line's extent is its bright pixels' span.
var lineRows: [Range<Int>] = []
var run: Range<Int>?
for y in bandTop..<height {
    var bright = false
    for x in 0..<width where isText(x, y) { bright = true; break }
    if bright {
        run = (run ?? y..<y).lowerBound..<(y + 1)
    } else if let open = run {
        lineRows.append(open)
        run = nil
    }
}
if let open = run { lineRows.append(open) }

var widest = 0
var leftmost = width
var rightmost = 0
for line in lineRows {
    var left = width
    var right = 0
    for y in line {
        for x in 0..<width where isText(x, y) {
            left = min(left, x)
            right = max(right, x)
        }
    }
    widest = max(widest, right - left + 1)
    leftmost = min(leftmost, left)
    rightmost = max(rightmost, right)
}
let marginOK = lineRows.isEmpty
    || (leftmost >= 12 && rightmost <= width - 13 && widest <= 352)
print("band=\(String(format: "%.3f", band)) lines=\(lineRows.count) widest=\(widest) "
    + "leftmost=\(lineRows.isEmpty ? -1 : leftmost) rightmost=\(lineRows.isEmpty ? -1 : rightmost) "
    + "marginok=\(marginOK ? 1 : 0)")
