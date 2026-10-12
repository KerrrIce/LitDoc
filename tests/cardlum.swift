// Mean luminance (0…1, Rec. 601 luma) of the top <fraction> of a card snapshot PNG —
// tests/J03.sh C27. The top band of a card is bare picture at rest (the rest gradient is 0
// above 55 % of the height, the buttons sit below it), so comparing the same band between a
// rest snapshot and a hover snapshot measures exactly the hover veil's darkening.

import AppKit

let args = CommandLine.arguments
guard args.count == 3,
      let fraction = Double(args[2]),
      fraction > 0, fraction < 1,
      let image = NSImage(contentsOfFile: args[1]),
      let tiff = image.tiffRepresentation,
      let rep = NSBitmapImageRep(data: tiff)
else {
    FileHandle.standardError.write("usage: cardlum <png> <top-fraction>\n".data(using: .utf8)!)
    exit(64)
}

let rows = Int(Double(rep.pixelsHigh) * fraction)
var total = 0.0
var count = 0
for y in 0..<rows {
    for x in 0..<rep.pixelsWide {
        guard let color = rep.colorAt(x: x, y: y) else { continue }
        total += 0.299 * color.redComponent
            + 0.587 * color.greenComponent
            + 0.114 * color.blueComponent
        count += 1
    }
}
print(String(format: "%.4f", count > 0 ? total / Double(count) : -1))
