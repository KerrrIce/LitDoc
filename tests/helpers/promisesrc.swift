// promisesrc — J19 test helper (tests only, never part of the app): the SOURCE of drags that
// carry no file. It writes items onto a NAMED pasteboard (never NSPasteboard(name: .drag),
// never the general one) and — that is the whole point — OWNS them through
// NSPasteboardItemDataProvider, so every data request LitDoc makes lands in a record file:
// that is how tests/J19.sh proves the privacy rule (during a drag LitDoc may read nothing
// but the type list, the promised content type and the promised file name).
//
// Modes:
//   put <pb> <scenario> [flags]    one item with EXACTLY the recorded type list of a real
//                                  Preview page / Safari image drag (PLAN §5.5, recorded in
//                                  ~/Customization/cloppy-qc/dragtypes-2026-10-19b.txt):
//                                    preview  — Preview's page drag (a com.adobe.pdf promise)
//                                    safari   — Safari's image drag (a public.png promise;
//                                               --ct overrides, e.g. public.jpeg for a JPEG)
//                                    rawpng   — one item offering public.png data only
//                                    rawpdf   — one item offering com.adobe.pdf data only
//                                    urltext  — public.url + public.url-name + plain text
//                                  Flags: --ct <uti> (the promised content type),
//                                  --name <n> (the promised file name), --png/--pdf <file>
//                                  (the data served for the image/PDF types; without one the
//                                  provider serves NOTHING), --nodata (never serve image/PDF
//                                  data even with --png/--pdf), --marker (also carry
//                                  com.lez.litdoc.optimised), --extrafile <path> (write a
//                                  SECOND item with just a public.file-url, like pbwrite),
//                                  --record <file>, --stop-file <path>, --seconds <n>.
//                                  Keeps running (serving providers) until the stop file
//                                  appears or <seconds> pass (default 30).
//   deliver <pb> <ct> <name> <file> [flags]
//                                  a REAL NSFilePromiseProvider item whose delegate writes
//                                  <file> when a destination receives the promise — the
//                                  cross-process end-to-end attempt (job req. 5). Same
//                                  record/stop flags.
//   probe <pb>                     read-only: print the pasteboard's items/types and how
//                                  many NSFilePromiseReceiver objects another process can
//                                  read from it (evidence for req. 5; a receivePromisedFiles
//                                  call needs a live drag session, so it is NOT attempted
//                                  here — AppKit raises outside one).
//   writeinto <folder> <name> <what>
//                                  write one file into a received-… folder the app asked
//                                  for: what = file:<path> (a copy), symlink:<path> (a
//                                  symlink, P17) or garbage:<bytes> (junk with a wrong
//                                  signature, P17). No pasteboard, no runloop.
//
// The record file grows as requests happen (append + flush per line), so even a crash leaves
// every request visible. Lines: "requested <type>", "wrote <summary>", "promise write <path>",
// "stopped".

import AppKit
import Foundation
import Security

// MARK: - the recording data provider

final class RecordingProvider: NSObject, NSPasteboardItemDataProvider {
    let recordPath: String?
    let pngData: Data?
    let pdfData: Data?
    let serveData: Bool
    private let lock = NSLock()

    init(recordPath: String?, pngData: Data?, pdfData: Data?, serveData: Bool) {
        self.recordPath = recordPath
        self.pngData = pngData
        self.pdfData = pdfData
        self.serveData = serveData
    }

    private func record(_ line: String) {
        guard let recordPath else { return }
        lock.lock()
        let text = line + "\n"
        if let handle = FileHandle(forWritingAtPath: recordPath) {
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: text.data(using: .utf8)!)
            try? handle.close()
        } else {
            try? text.data(using: .utf8)!.write(to: URL(fileURLWithPath: recordPath))
        }
        lock.unlock()
    }

    // The one required method: a reader (here: the app under test) asked for a type's data.
    // EVERY request is recorded, then the known types are served; everything else — the web
    // address, the page text, the web archive, the TIFF rendition — deliberately yields
    // nothing, so an over-curious reader fails its check instead of getting data silently.
    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem,
                    provideDataForType type: NSPasteboard.PasteboardType) {
        let name = type.rawValue
        record("requested \(name)")
        guard serveData else { return }
        switch name {
        case "public.png":
            if let pngData { item.setData(pngData, forType: type) }
        case "com.adobe.pdf":
            if let pdfData { item.setData(pdfData, forType: type) }
        case "com.apple.pasteboard.promised-file-url":
            // No real promise machinery in `put` mode: there is no file to point at.
            item.setData(Data(), forType: type)
        default:
            break   // nothing served — the request itself is what the record is about
        }
    }
}

// MARK: - the real promise source (req. 5: cross-process end-to-end attempt)

final class PromiseDelegate: NSObject, NSFilePromiseProviderDelegate {
    let name: String
    let fileURL: URL
    let recordPath: String?

    init(name: String, file: String, recordPath: String?) {
        self.name = name
        self.fileURL = URL(fileURLWithPath: file)
        self.recordPath = recordPath
    }

    private func record(_ line: String) {
        guard let recordPath else { return }
        if let handle = FileHandle(forWritingAtPath: recordPath) {
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: (line + "\n").data(using: .utf8)!)
            try? handle.close()
        } else {
            try? (line + "\n").data(using: .utf8)!.write(to: URL(fileURLWithPath: recordPath))
        }
    }

    func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider,
                             fileNameForType fileType: String) -> String {
        record("promise name asked: \(name)")
        return name
    }

    func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider, writePromiseTo url: URL,
                             completionHandler: @escaping (Error?) -> Void) {
        record("promise write \(url.path)")
        do {
            try FileManager.default.copyItem(at: fileURL, to: url)
            completionHandler(nil)
        } catch {
            completionHandler(error)
        }
    }

    func operationQueue(for filePromiseProvider: NSFilePromiseProvider) -> OperationQueue {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.name = "promisesrc.promise"
        return queue
    }
}

// MARK: - argument plumbing

var args = Array(CommandLine.arguments.dropFirst())
if args.isEmpty {
    let usage = [
        "usage: promisesrc put <pb> <scenario> [--ct <uti>] [--name <n>] [--png <f>] [--pdf <f>]",
        "                        [--nodata] [--marker] [--extrafile <path>] [--record <f>]",
        "                        [--stop-file <f>] [--seconds <n>]",
        "       promisesrc deliver <pb> <ct> <name> <file> [--record <f>] [--stop-file <f>] [--seconds <n>]",
        "       promisesrc probe <pb>",
        "       promisesrc writeinto <folder> <name> <what:file:<p>|symlink:<p>|garbage:<bytes>>",
    ].joined(separator: "\n") + "\n"
    FileHandle.standardError.write(usage.data(using: .utf8)!)
    exit(64)
}

func flag(_ name: String) -> String? {
    guard let index = args.firstIndex(of: name), index + 1 < args.count else { return nil }
    let value = args[index + 1]
    args.removeSubrange(index...index + 1)
    return value
}

func boolFlag(_ name: String) -> Bool {
    guard let index = args.firstIndex(of: name) else { return false }
    args.remove(at: index)
    return true
}

let recordPath = flag("--record")
let stopFile = flag("--stop-file")
let seconds = Double(flag("--seconds") ?? "30") ?? 30

func record(_ line: String) {
    guard let recordPath else { return }
    let text = line + "\n"
    if let handle = FileHandle(forWritingAtPath: recordPath) {
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: text.data(using: .utf8)!)
        try? handle.close()
    } else {
        try? text.data(using: .utf8)!.write(to: URL(fileURLWithPath: recordPath))
    }
    fflush(stdout)
}

func runUntilStopped(_ what: String) {
    record("wrote \(what)")
    print("promisesrc: \(what); running \(Int(seconds)) s (stop file: \(stopFile ?? "-"))")
    fflush(stdout)
    let end = Date().addingTimeInterval(seconds)
    while Date() < end {
        if let stopFile, FileManager.default.fileExists(atPath: stopFile) { break }
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.2))
    }
    record("stopped")
    print("promisesrc: stopped")
}

// MARK: - writeinto (no pasteboard at all)

if args.first == "writeinto" {
    guard args.count == 4 else {
        FileHandle.standardError.write("usage: promisesrc writeinto <folder> <name> <what>\n".data(using: .utf8)!)
        exit(64)
    }
    let folder = args[1]
    guard !folder.isEmpty, folder.hasPrefix("/") else {
        // A missing receive folder must fail loudly, never write into the caller's CWD.
        FileHandle.standardError.write("promisesrc: writeinto needs an absolute folder\n".data(using: .utf8)!)
        exit(64)
    }
    let name = (args[2] as NSString).lastPathComponent   // the folder decides; no escapes
    let what = args[3]
    try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    let target = (folder as NSString).appendingPathComponent(name)
    try? FileManager.default.removeItem(atPath: target)
    if what.hasPrefix("file:") {
        try! FileManager.default.copyItem(atPath: String(what.dropFirst(5)), toPath: target)
    } else if what.hasPrefix("symlink:") {
        symlink(String(what.dropFirst("symlink:".count)), target)
    } else if what.hasPrefix("garbage:") {
        let count = Int(what.dropFirst("garbage:".count)) ?? 1024
        let bytes = min(count, 5_000_000)
        var junk = Data(repeating: 0x5a, count: bytes)
        _ = junk.withUnsafeMutableBytes { buffer in
            SecRandomCopyBytes(kSecRandomDefault, bytes, buffer.baseAddress!)
        }
        try! junk.write(to: URL(fileURLWithPath: target))
    } else {
        FileHandle.standardError.write("promisesrc: unknown what: \(what)\n".data(using: .utf8)!)
        exit(64)
    }
    print(target)
    exit(0)
}

// MARK: - probe (read-only evidence for req. 5)

if args.first == "probe" {
    guard args.count == 2 else {
        FileHandle.standardError.write("usage: promisesrc probe <pb>\n".data(using: .utf8)!)
        exit(64)
    }
    let pasteboard = NSPasteboard(name: NSPasteboard.Name(args[1]))
    print("changecount=\(pasteboard.changeCount)")
    for (index, item) in (pasteboard.pasteboardItems ?? []).enumerated() {
        print("item\(index)-types=\(item.types.map(\.rawValue).joined(separator: ","))")
    }
    let receivers = (pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self], options: nil)
        as? [NSFilePromiseReceiver]) ?? []
    print("receivers=\(receivers.count)")
    for (index, receiver) in receivers.enumerated() {
        print("receiver\(index)-fileTypes=\(receiver.fileTypes.joined(separator: ","))"
              + " fileNames=\(receiver.fileNames.joined(separator: ","))")
    }
    print("note=receivePromisedFiles needs a live drag session; not attempted here")
    exit(0)
}

// MARK: - put / deliver (write items, then serve)

let mode = args.removeFirst()
let pasteboardName = args.removeFirst()

// The recorded type lists (dragtypes-2026-10-19b.txt), verbatim.
let previewTypes = [
    "com.apple.NSFilePromiseItemMetaData",
    "com.apple.pasteboard.promised-file-name",
    "com.apple.pasteboard.promised-suggested-file-name",
    "com.apple.pasteboard.promised-file-content-type",
    "com.apple.pasteboard.NSFilePromiseID",
    "dyn.ah62d4rv4gu8yc6durvwwa3xmrvw1gkdusm1044pxqyuha2pxsvw0e55bsmwca7d3sbwu",
    "dyn.ah62d4rv4gu8y6y4usm1044pxqzb085xyqz1hk64uqm10c6xenv61a3k",
    "com.apple.pasteboard.promised-file-url",
    "com.adobe.pdf",
    "public.tiff",
]
let safariTypes = [
    "com.apple.NSFilePromiseItemMetaData",
    "com.apple.pasteboard.promised-file-name",
    "com.apple.pasteboard.promised-suggested-file-name",
    "com.apple.pasteboard.promised-file-content-type",
    "com.apple.pasteboard.NSFilePromiseID",
    "dyn.ah62d4rv4gu8zs3pcnzme2641rf4guzdmsv0gn64uqm10c6xenv61a3k",
    "dyn.ah62d4rv4gu8yc6durvwwaznwmuuha2pxsvw0e55bsmwca7d3sbwu",
    "com.apple.pasteboard.promised-file-url",
    "public.utf8-plain-text",
    "public.url",
    "public.url-name",
    "public.png",
    "public.tiff",
    "com.apple.webarchive",
    "com.apple.WebKit.custom-pasteboard-data",
]

let pngFile = flag("--png")
let pdfFile = flag("--pdf")
let promisedCT = flag("--ct")
let promisedName = flag("--name")
let nodata = boolFlag("--nodata")
let marker = boolFlag("--marker")
let extraFile = flag("--extrafile")

let pasteboard = NSPasteboard(name: NSPasteboard.Name(pasteboardName))
pasteboard.clearContents()

if mode == "deliver" {
    guard args.count >= 3 else {
        FileHandle.standardError.write(
            "usage: promisesrc deliver <pb> <ct> <name> <file> [flags]\n".data(using: .utf8)!)
        exit(64)
    }
    let ct = args[0]
    let name = args[1]
    let file = args[2]
    guard FileManager.default.fileExists(atPath: file) else {
        FileHandle.standardError.write("promisesrc: no such file: \(file)\n".data(using: .utf8)!)
        exit(66)
    }
    let delegate = PromiseDelegate(name: name, file: file, recordPath: recordPath)
    let provider = NSFilePromiseProvider(fileType: ct, delegate: delegate)
    guard pasteboard.writeObjects([provider]) else {
        FileHandle.standardError.write("promisesrc: write failed\n".data(using: .utf8)!)
        exit(1)
    }
    // Keep the delegate alive for the whole run (the provider's delegate is weak).
    withExtendedLifetime(delegate) {
        runUntilStopped("real promise ct=\(ct) name=\(name) file=\(file)")
    }
    exit(0)
}

guard mode == "put" else {
    FileHandle.standardError.write("promisesrc: unknown mode: \(mode)\n".data(using: .utf8)!)
    exit(64)
}
guard let scenario = args.first else {
    FileHandle.standardError.write("promisesrc: put needs a scenario\n".data(using: .utf8)!)
    exit(64)
}

let pngData = pngFile.flatMap { try? Data(contentsOf: URL(fileURLWithPath: $0)) }
let pdfData = pdfFile.flatMap { try? Data(contentsOf: URL(fileURLWithPath: $0)) }
let provider = RecordingProvider(recordPath: recordPath, pngData: pngData, pdfData: pdfData,
                                 serveData: !nodata)

let item = NSPasteboardItem()
var eager: [(String, String)] = []
var lazy: [String] = []
switch scenario {
case "preview", "safari":
    let types = scenario == "preview" ? previewTypes : safariTypes
    let defaultCT = scenario == "preview" ? "com.adobe.pdf" : "public.png"
    let ct = promisedCT ?? defaultCT
    let name = promisedName ?? (scenario == "preview" ? "Dragged page.pdf" : "image.png")
    for type in types {
        switch type {
        case "com.apple.pasteboard.promised-file-name", "com.apple.pasteboard.promised-suggested-file-name":
            eager.append((type, name))
        case "com.apple.pasteboard.promised-file-content-type":
            eager.append((type, ct))
        case "com.apple.pasteboard.NSFilePromiseID":
            eager.append((type, UUID().uuidString))
        case "com.apple.NSFilePromiseItemMetaData":
            eager.append((type, name))
        default:
            lazy.append(type)   // the url/text/archive/image types — served (or not) on request
        }
    }
    if marker { eager.append(("com.lez.litdoc.optimised", "true")) }
case "rawpng":
    lazy = ["public.png"]
    if marker { eager.append(("com.lez.litdoc.optimised", "true")) }
case "rawpdf":
    lazy = ["com.adobe.pdf"]
    if marker { eager.append(("com.lez.litdoc.optimised", "true")) }
case "urltext":
    lazy = ["public.url", "public.url-name", "public.utf8-plain-text"]
default:
    FileHandle.standardError.write("promisesrc: unknown scenario: \(scenario)\n".data(using: .utf8)!)
    exit(64)
}

for (type, value) in eager {
    item.setString(value, forType: NSPasteboard.PasteboardType(type))
}
if !lazy.isEmpty {
    item.setDataProvider(provider, forTypes: lazy.map { NSPasteboard.PasteboardType($0) })
}

var objects: [NSPasteboardWriting] = [item]
if let extraFile {
    let extra = NSPasteboardItem()
    extra.setString(URL(fileURLWithPath: extraFile).absoluteString, forType: .fileURL)
    objects.append(extra)
}
guard pasteboard.writeObjects(objects) else {
    FileHandle.standardError.write("promisesrc: write failed\n".data(using: .utf8)!)
    exit(1)
}
withExtendedLifetime(provider) {
    runUntilStopped("scenario=\(scenario) items=\(objects.count)"
                    + " ct=\(promisedCT ?? "-") name=\(promisedName ?? "-")")
}
exit(0)
