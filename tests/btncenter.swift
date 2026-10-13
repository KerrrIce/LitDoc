// The horizontal span of BRIGHT pixels (white SF Symbol glyphs) inside the button-row band
// (the vertical middle ±15 % of a hovered card snapshot), and its centre as a fraction of
// the width — tests/J03.sh's check that the three hover buttons stay centred on the 196 pt
// card (J03e round 2: the row lost the Open button). The band excludes the ⓧ (top-left
// corner), the bottom file-name pill and the rest status line, which all live outside it.

import AppKit

let args = CommandLine.arguments
guard args.count == 2,
      let image = NSImage(contentsOfFile: args[1]),
      let tiff = image.tiffRepresentation,
      let rep = NSBitmapImageRep(data: tiff)
else {
    FileHandle.standardError.write("usage: btncenter <png>\n".data(using: .utf8)!)
    exit(64)
}

let w = rep.pixelsWide, h = rep.pixelsHigh
let y0 = Int(Double(h) * 0.35), y1 = Int(Double(h) * 0.65)
var minX = w, maxX = -1
for y in y0..<max(y0 + 1, y1) {
    for x in 0..<w {
        guard let color = rep.colorAt(x: x, y: y),
              color.redComponent > 0.75, color.greenComponent > 0.75, color.blueComponent > 0.75
        else { continue }
        minX = min(minX, x)
        maxX = max(maxX, x)
    }
}
if maxX < minX {
    print("none")
} else {
    let centre = Double(minX + maxX) / 2
    print(String(format: "bright=%d..%d centre=%.1f offt=%.4f", minX, maxX, centre, centre / Double(w) - 0.5))
}
