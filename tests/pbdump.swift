// Dumps a named pasteboard for tests/J02.sh: item count, each item's types, and the sha256/size
// of its public.png data, plus the string/fileURL/marker values. Never touches the general
// pasteboard's contents — --general-changecount prints NSPasteboard.general.changeCount only
// (reading the count is not reading the contents, so no privacy prompt).

import AppKit
import CryptoKit

let args = CommandLine.arguments
if args.count == 2, args[1] == "--general-changecount" {
    print(NSPasteboard.general.changeCount)
    exit(0)
}
guard args.count == 2 else {
    FileHandle.standardError.write("usage: pbdump <pasteboard-name> | --general-changecount\n".data(using: .utf8)!)
    exit(64)
}

let pasteboard = NSPasteboard(name: NSPasteboard.Name(args[1]))
print("changecount=\(pasteboard.changeCount)")
let items = pasteboard.pasteboardItems ?? []
print("items=\(items.count)")
for (index, item) in items.enumerated() {
    print("item\(index)-types=\(item.types.map(\.rawValue).sorted().joined(separator: ","))")
    if let png = item.data(forType: .png) {
        print("item\(index)-png-bytes=\(png.count)")
        let digest = SHA256.hash(data: png).map { String(format: "%02x", $0) }.joined()
        print("item\(index)-png-sha256=\(digest)")
    }
    let textTypes: [(label: String, type: NSPasteboard.PasteboardType)] = [
        ("string", .string),
        ("fileurl", .fileURL),
        ("marker", NSPasteboard.PasteboardType("com.lez.litdoc.optimised")),
        ("restored", NSPasteboard.PasteboardType("com.lez.litdoc.restored")),   // J06 r2 §5.7 (litdoc since J17)
    ]
    for textType in textTypes {
        if let value = item.string(forType: textType.type) {
            print("item\(index)-\(textType.label)=\(value)")
        }
    }
}
