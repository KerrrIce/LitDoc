// One line per event, "<ISO-8601 UTC> <message>", appended to the log file (PLAN.md §4).
// Thread-safe via a serial queue, safe to call from any thread, and never writes to stdout:
// a later LaunchAgent may redirect stdout into the same file, and interleaving would corrupt it.

import Foundation

enum Log {
    private static let queue = DispatchQueue(label: "com.lez.cloppy.log")
    private static let formatter = ISO8601DateFormatter()  // e.g. 2026-10-12T08:01:02Z
    private static var handle: FileHandle?                 // only touched on queue

    // Opens the log file for appending, creating it (and its parent) if needed. Call once, at startup.
    // open(O_APPEND), not FileHandle(forWritingTo:)+seekToEnd(): other processes append to the
    // same file (the J07 LaunchAgent redirects the app's stderr there), and a plain writable
    // handle would keep writing at its own stale offset, overwriting their lines. O_CLOEXEC so
    // the external tools later jobs start (pngquant, oxipng, gs) don't inherit the log fd.
    static func open(path: String) {
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent,
                                                 withIntermediateDirectories: true)
        let fd = path.withCString { Darwin.open($0, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0o644) }
        guard fd >= 0 else {
            let reason = String(cString: strerror(errno))
            FileHandle.standardError.write("Cloppy: cannot open log file \(path): \(reason)\n".data(using: .utf8)!)
            exit(73)
        }
        queue.sync { handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true) }
    }

    // Appends one line and fsyncs it, so lines are on disk even if the process dies abruptly.
    // Multi-line messages (e.g. a tool's stderr) are collapsed onto one line with " | ": the
    // log must stay grep-able — one physical line per event.
    static func write(_ message: String) {
        let flattened = message
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " | ")
        queue.sync {
            guard let handle = handle,
                  let data = "\(formatter.string(from: Date())) \(flattened)\n".data(using: .utf8)
            else { return }
            try? handle.write(contentsOf: data)
            try? handle.synchronize()
        }
    }
}
