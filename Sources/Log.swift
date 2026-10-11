// One line per event, "<ISO-8601 UTC> <message>", appended to the log file (PLAN.md §4).
// Thread-safe via a serial queue, safe to call from any thread, and never writes to stdout:
// a later LaunchAgent may redirect stdout into the same file, and interleaving would corrupt it.

import Foundation

enum Log {
    private static let queue = DispatchQueue(label: "com.lez.cloppy.log")
    private static let formatter = ISO8601DateFormatter()  // e.g. 2026-10-12T08:01:02Z
    private static var handle: FileHandle?                 // only touched on queue

    // Opens the log file for appending, creating it (and its parent) if needed. Call once, at startup.
    static func open(path: String) {
        let fm = FileManager.default
        try? fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent,
                                withIntermediateDirectories: true)
        if !fm.fileExists(atPath: path) {
            fm.createFile(atPath: path, contents: nil)
        }
        queue.sync {
            handle = try? FileHandle(forWritingTo: URL(fileURLWithPath: path))
            _ = try? handle?.seekToEnd()
        }
    }

    // Appends one line and fsyncs it, so lines are on disk even if the process dies abruptly.
    static func write(_ message: String) {
        queue.sync {
            guard let handle = handle,
                  let data = "\(formatter.string(from: Date())) \(message)\n".data(using: .utf8)
            else { return }
            try? handle.write(contentsOf: data)
            try? handle.synchronize()
        }
    }
}
