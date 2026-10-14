// Writes items to a NAMED pasteboard for tests/J05.sh (the drag test pasteboard). Never
// touches the real drag pasteboard NSPasteboard(name: .drag) or the general one — the name
// is always explicit. `pbwrite --clear <name>` (J06) just clears one. Each argument is one
// item, written as one pasteboard item:
//   file=<path>        a file URL item (what a dragged file provides)
//   text=<string>      a plain-text item (a text selection drag)
//   marker             the marker type as its own item
// and ",marker" appended to a file=/text= item adds Cloppy's com.lez.cloppy.optimised type
// to THAT item — what a card's drag-out carries (file URL + marker).

import AppKit

let args = CommandLine.arguments
if args.count == 3, args[1] == "--clear" {
    NSPasteboard(name: NSPasteboard.Name(args[2])).clearContents()
    exit(0)
}
guard args.count >= 2 else {
    FileHandle.standardError.write(
        "usage: pbwrite <pasteboard-name> <item>… (file=<path>|text=<s>[,marker]|marker)\n"
            .data(using: .utf8)!
    )
    exit(64)
}
let pasteboard = NSPasteboard(name: NSPasteboard.Name(args[1]))
let markerType = NSPasteboard.PasteboardType("com.lez.cloppy.optimised")
var items: [NSPasteboardItem] = []
for spec in args.dropFirst(2) {
    let item = NSPasteboardItem()
    var body = spec
    let addMarker = body.hasSuffix(",marker")
    if addMarker { body = String(body.dropLast(",marker".count)) }
    if body == "marker" {
        item.setString("true", forType: markerType)
    } else if body.hasPrefix("file=") {
        item.setString(URL(fileURLWithPath: String(body.dropFirst(5))).absoluteString, forType: .fileURL)
        if addMarker { item.setString("true", forType: markerType) }
    } else if body.hasPrefix("text=") {
        item.setString(String(body.dropFirst(5)), forType: .string)
        if addMarker { item.setString("true", forType: markerType) }
    } else {
        FileHandle.standardError.write("pbwrite: unknown item spec: \(spec)\n".data(using: .utf8)!)
        exit(64)
    }
    items.append(item)
}
pasteboard.clearContents()
guard items.isEmpty || pasteboard.writeObjects(items) else {
    FileHandle.standardError.write("pbwrite: write failed\n".data(using: .utf8)!)
    exit(1)
}
