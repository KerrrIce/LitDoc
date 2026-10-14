// Composites snapshot PNGs (the cacheDisplay renders of the cards and the drop zone) into
// one picture for the supervisor: /tmp/cloppy-J05/snap/zone-above-two-cards.png — the zone
// drawn directly above two stacked cards with the same 8 pt gap and right edge as on screen.
// usage: zonecompose <output.png> <canvas-w-pt> <canvas-h-pt> <image,x,y>…
// (points, bottom-left origin like AppKit; each image draws at its own point size).

import AppKit

func fail(_ message: String) -> Never {
    FileHandle.standardError.write("zonecompose: \(message)\n".data(using: .utf8)!)
    exit(64)
}

let args = CommandLine.arguments
guard args.count >= 5 else {
    fail("usage: zonecompose <output.png> <w> <h> <img,x,y>…")
}
let output = args[1]
guard let width = Double(args[2]), let height = Double(args[3]), width > 0, height > 0 else {
    fail("bad canvas size: \(args[2]) \(args[3])")
}

let canvas = NSImage(size: NSSize(width: width, height: height))
canvas.lockFocus()
for spec in args.dropFirst(4) {
    let parts = spec.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
    guard parts.count == 3, let x = Double(parts[1]), let y = Double(parts[2]) else {
        fail("bad spec: \(spec)")
    }
    guard let image = NSImage(contentsOfFile: parts[0]) else {
        fail("cannot load \(parts[0])")
    }
    image.draw(in: NSRect(x: x, y: y, width: image.size.width, height: image.size.height))
}
canvas.unlockFocus()

guard let tiff = canvas.tiffRepresentation,
      let rep = NSBitmapImageRep(data: tiff),
      let png = rep.representation(using: .png, properties: [:]) else {
    fail("cannot encode the composite PNG")
}
do {
    try png.write(to: URL(fileURLWithPath: output))
    print("wrote \(output)")
} catch {
    fail("cannot write \(output): \(error)")
}
