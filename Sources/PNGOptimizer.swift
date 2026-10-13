// PNG optimisation (PLAN.md §5.1): pngquant with Clop's exact setting, then oxipng, serially,
// one file at a time. The external tools only ever touch copies under <cache>/work/, which are
// deleted afterwards. Both output modes write a COPY (the in-place rewrite with a cache backup
// was removed 2026-10-13, when the user chose "optimised copies in OptimizedPics, the original
// stays untouched" — the original itself is the backup now):
//   - folderCopy: watched folder (§5.2) — the original is only TAGGED (never modified), the
//     optimised copy lands in --optimized-dir and on the clipboard, log tag [folder];
//   - copy: a fresh file in a target folder (--optimise-copy now, the drop zone later), no
//     pasteboard side effects, log tag [copy].
// Folder-mode logging is TWO grep-able lines so both files can be traced from the log:
//   "source <original>"        the untouched screenshot in the watched folder
//   "optimised|already optimal <copy> … [folder]"   the result written to the optimized dir.

import AppKit
import Foundation

// The marker xattr (PLAN.md §6): present on every file Cloppy has already optimised, so neither
// the FolderWatcher nor a later job ever re-processes its own output.
enum Xattr {
    static func has(_ name: String, path: String) -> Bool {
        getxattr(path, name, nil, 0, 0, 0) >= 0
    }

    // Nil on success; on failure the system's reason ("Permission denied", …) so callers can
    // log cannot-set-xattr errors with a cause (job J03, requirement 5).
    @discardableResult
    static func set(_ name: String, path: String, value: String = "true") -> String? {
        var value = value
        let code = value.withUTF8 { buffer -> Int32 in
            guard let base = buffer.baseAddress else { return -1 }
            return setxattr(path, name, base, buffer.count, 0, 0)
        }
        return code == 0 ? nil : String(cString: strerror(errno))
    }
}

final class PNGOptimizer {
    // The pipeline's stages (J03d round 2): the watcher waits for the file (or hands a complete
    // one over at once), then pngquant runs, then oxipng, then the result is written. The
    // running card's progress ring estimates its progress by stage.
    enum Stage {
        case waiting
        case pngquant
        case oxipng
        case writing
    }

    enum Mode {
        case copy(to: String)              // one-shot / drop zone: "<name>.png", clash → "<name> 2.png"
        case folderCopy(to: String)        // watched folder (§5.2): + tag the original, clipboard, [folder]
    }

    enum Outcome {
        case optimised(before: Int, after: Int, output: String)
        case alreadyOptimal(output: String, size: Int)
        case failed(String)
        case retry   // folder mode: the source changed while the tools ran — watcher re-queues it
    }

    static let tag = "com.lez.cloppy.optimised"   // xattr on files, type on the pasteboard

    private let config: Config
    private let queue = DispatchQueue(label: "com.lez.cloppy.optimiser")  // serial: one file at a time
    private var retries: [String: Int] = [:]   // on queue: changed-during-optimisation rounds per path

    init(config: Config) {
        self.config = config
    }

    // Job J03: set by the app delegate — one event per result line ("optimised" / "already
    // optimal" / "error"), delivered on the main thread, because cards are main-thread only.
    // nil (one-shot --optimise-copy mode) means no UI is watching.
    var onResult: ((ResultEvent) -> Void)?

    // J03d round 2: stage transitions for the running card ("waiting" is the watcher's), also
    // on the main thread. The card jumps its progress ring forward when a stage ends early.
    var onStage: ((String, Stage) -> Void)?

    private func emit(_ event: ResultEvent) {
        guard onResult != nil else { return }
        DispatchQueue.main.async { [weak self, event] in self?.onResult?(event) }
    }

    private func emitStage(_ path: String, _ stage: Stage) {
        guard onStage != nil else { return }
        DispatchQueue.main.async { [weak self, path, stage] in self?.onStage?(path, stage) }
    }

    // "487 KB → 134 KB (−73 %)" — ByteCountFormatter .file style, true-minus sign (§5.4).
    static func statusLine(before: Int, after: Int) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        let percent = before > 0
            ? Int((Double(before - after) / Double(before) * 100).rounded())
            : 0
        return "\(formatter.string(fromByteCount: Int64(before))) → \(formatter.string(fromByteCount: Int64(after)))"
            + " (−\(percent) %)"
    }

    // Watcher entry (folder mode): enqueues on the serial queue; the completion fires once the
    // file is fully done — any outcome, including errors and retries — so the watcher can react
    // (failure memory, re-queue) and only then consider the path free again.
    func optimise(path: String, mode: Mode, completion: @escaping (Outcome) -> Void) {
        queue.async {
            let outcome = self.run(sourcePath: path, mode: mode)
            completion(outcome)
        }
    }

    // One-shot entry (--optimise-copy): synchronous, no pasteboard side effects.
    func optimiseSync(path: String, mode: Mode) -> Outcome {
        queue.sync { run(sourcePath: path, mode: mode) }
    }

    // MARK: - the pipeline (§5.1)

    private func run(sourcePath: String, mode: Mode) -> Outcome {
        let outcome = pipeline(sourcePath: sourcePath, mode: mode)
        if case .retry = outcome {} else { retries.removeValue(forKey: sourcePath) }  // fresh count next time
        return outcome
    }

    private func pipeline(sourcePath: String, mode: Mode) -> Outcome {
        // A missing or non-executable tool is an error for this file only: log it, keep running,
        // leave the source untouched (PLAN.md §4). Checked per run so --tools-dir tests work.
        let pngquant = URL(fileURLWithPath: config.toolsDir).appendingPathComponent("pngquant")
        let oxipng = URL(fileURLWithPath: config.toolsDir).appendingPathComponent("oxipng")
        for tool in [pngquant, oxipng] {
            guard FileManager.default.isExecutableFile(atPath: tool.path) else {
                return fail(sourcePath, "tool not found or not executable: \(tool.path)")
            }
        }

        let fm = FileManager.default
        guard let attributes = try? fm.attributesOfItem(atPath: sourcePath),
              let before = (attributes[.size] as? NSNumber)?.intValue else {
            return fail(sourcePath, "cannot read file")
        }
        // Snapshot for the changed-during-optimisation guard (folder mode): the tools take a
        // moment, and if the file on disk is not exactly this one (same inode/size/mtime) when
        // the result is about to be written, someone rewrote it meanwhile — discard it then.
        let sourceStamp = SourceStamp(attributes: attributes)

        // 1. Work copy: the tools never touch anything outside <cache>/work/.
        let workDir = URL(fileURLWithPath: config.cacheDir)
            .appendingPathComponent("work/\(UUID().uuidString)")
        defer { try? fm.removeItem(at: workDir) }
        do {
            try fm.createDirectory(at: workDir, withIntermediateDirectories: true)
            let inURL = workDir.appendingPathComponent("in.png")
            try fm.copyItem(at: URL(fileURLWithPath: sourcePath), to: inURL)
            // A copy of a read-only original (444) would be unwritable, and oxipng edits its
            // input in place — the work copy is ours, make it read-write.
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: inURL.path)

            // 2. pngquant, Clop's exact setting (notes/png-research.md). Never --strip (it drops
            //    the pHYs 144 dpi Retina marker), never a quality ceiling below 100.
            emitStage(sourcePath, .pngquant)
            let qURL = workDir.appendingPathComponent("q.png")
            let quantised = runProcess(pngquant, [
                "--speed", "4", "--quality", "0-100", "--skip-if-larger", "--force",
                "--output", qURL.path, "--", inURL.path,
            ])
            var current = inURL
            switch quantised.code {
            case 0: current = qURL
            case 98: break                      // not smaller: continue with the unchanged original
            default: return fail(sourcePath, "pngquant exited \(quantised.code)\(detail(quantised.stderr))")
            }

            // 3. oxipng; --strip safe keeps pHYs while removing EXIF/text metadata.
            emitStage(sourcePath, .oxipng)
            let stripped = runProcess(oxipng, ["-o", "2", "--strip", "safe", "--quiet", current.path])
            guard stripped.code == 0 else {
                return fail(sourcePath, "oxipng exited \(stripped.code)\(detail(stripped.stderr))")
            }
            guard let data = fm.contents(atPath: current.path), !data.isEmpty else {
                return fail(sourcePath, "cannot read optimised work file")
            }

            // 4. Keep the result only when strictly smaller (§5.1 step 4). Not smaller: the
            //    original's bytes are written out unchanged, so the optimized dir still holds
            //    every screenshot ("Already optimal").
            emitStage(sourcePath, .writing)
            let improved = data.count < before
            let result = improved ? data : (fm.contents(atPath: sourcePath) ?? data)

            if case .folderCopy = mode {
                // Folder mode (§5.2, J02b): the source must still be the file the work copy was
                // made of — if someone rewrote it while the tools ran, discard the result and
                // let the watcher retry (up to 3 rounds).
                guard unchanged(sourcePath, since: sourceStamp) else { return retryChanged(sourcePath) }
            }
            // Write the copy FIRST (J02b round 2): when the write fails (disk full, no access
            // to the optimized dir yet right after an install) the original keeps NO marker,
            // so a changed file or an app restart retries it — the watcher's failure memory
            // holds the retry loop off until then. Nothing is logged and nothing goes on the
            // clipboard yet: those follow only once every step of the mode has succeeded.
            let written = writeCopy(source: sourcePath, dir: dir(of: mode), data: result)
            guard let target = written.target else {
                return fail(sourcePath, written.error ?? "cannot write copy")
            }
            if case .folderCopy = mode {
                // Only now, with the copy safely in the optimized dir, mark the original as
                // handled: it is never modified, this only adds the marker xattr (§5.2). When
                // the marker cannot be set (a read-only file), remove the copy again —
                // nothing may be left in the optimized dir — and fail exactly as before.
                if let reason = Xattr.set(PNGOptimizer.tag, path: sourcePath) {
                    try? FileManager.default.removeItem(atPath: target)
                    return fail(sourcePath, "cannot set xattr \(PNGOptimizer.tag): \(reason)")
                }
            }
            // Both steps succeeded: the grep-able log (folder mode: "source <original>"
            // before the result line naming the copy), the clipboard, the card event.
            let folder: Bool
            if case .folderCopy = mode { folder = true } else { folder = false }
            if folder { Log.write("source \(sourcePath)") }
            if improved {
                Log.write("optimised \(target) \(before) -> \(result.count) bytes "
                          + "(\(percent(before, result.count))) [\(folder ? "folder" : "copy")]")
                if folder { putOnPasteboard(path: target, data: result) }
                emit(ResultEvent(kind: .folder, path: target,
                                 status: PNGOptimizer.statusLine(before: before, after: result.count),
                                 source: folder ? sourcePath : nil,
                                 original: folder ? sourcePath : nil))
                return .optimised(before: before, after: result.count, output: target)
            }
            Log.write("already optimal \(target) [\(folder ? "folder" : "copy")]")
            if folder { putOnPasteboard(path: target, data: result) }
            emit(ResultEvent(kind: .folder, path: target, status: "Already optimal",
                             source: folder ? sourcePath : nil, original: nil))
            return .alreadyOptimal(output: target, size: result.count)
        } catch {
            return fail(sourcePath, "\(error)")
        }
    }

    // MARK: - output modes (§5.2)

    private func dir(of mode: Mode) -> String {
        switch mode {
        case .copy(let dir), .folderCopy(let dir): return dir
        }
    }

    // Writes <name>.png into dir (clash → "<name> 2.png", the folder created if missing) and
    // tags the copy — nothing else (J02b round 2): the caller logs, puts the copy on the
    // pasteboard and emits the card only once every step of its mode has succeeded. On
    // failure target is nil and error carries the message for the error card/log line.
    private func writeCopy(source: String, dir: String, data: Data) -> (target: String?, error: String?) {
        let fm = FileManager.default
        do {
            try fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        } catch {
            return (nil, "cannot create \(dir): \(error)")
        }
        let base = ((source as NSString).deletingPathExtension as NSString).lastPathComponent
        guard let target = firstFreeName(dir: dir, base: base) else {
            return (nil, "cannot pick a free name in \(dir)")
        }
        do {
            try data.write(to: URL(fileURLWithPath: target), options: .atomic)
        } catch {
            return (nil, "cannot write \(target): \(error)")
        }
        if let reason = Xattr.set(PNGOptimizer.tag, path: target) {
            return (nil, "cannot set xattr \(PNGOptimizer.tag) on \(target): \(reason)")
        }
        return (target, nil)
    }

    // "<name>.png", "<name> 2.png", "<name> 3.png", … (§5.2 drop-zone naming).
    private func firstFreeName(dir: String, base: String) -> String? {
        let fm = FileManager.default
        let first = (dir as NSString).appendingPathComponent("\(base).png")
        if !fm.fileExists(atPath: first) { return first }
        for i in 2...1000 {
            let candidate = (dir as NSString).appendingPathComponent("\(base) \(i).png")
            if !fm.fileExists(atPath: candidate) { return candidate }
        }
        return nil
    }

    // MARK: - pasteboard (§5.1 step 5)

    private func putOnPasteboard(path: String, data: Data) {
        let name = config.pasteboardName
        DispatchQueue.main.async {
            if !Pasteboard.writeItem(path: path, data: data, name: name) {
                Log.write("error \(path): pasteboard write failed")
            }
        }
    }

    // Card actions (Restore — job J03/J02b) write the very same item; main thread only.
    enum Pasteboard {
        // One item: PNG data + file URL + path string + the marker type (mirrors Clop's
        // copyImageFilePath = true). NSPasteboard(name:) with --pasteboard so tests never touch
        // the user's real clipboard.
        @discardableResult
        static func writeItem(path: String, data: Data, name: String?) -> Bool {
            assert(Thread.isMainThread)
            let pasteboard = NSPasteboard(name: name.map { NSPasteboard.Name($0) } ?? .general)
            pasteboard.clearContents()
            let item = NSPasteboardItem()
            item.setData(data, forType: .png)
            item.setString(URL(fileURLWithPath: path).absoluteString, forType: .fileURL)
            item.setString(path, forType: .string)
            item.setString("true", forType: NSPasteboard.PasteboardType(PNGOptimizer.tag))
            return pasteboard.writeObjects([item])
        }
    }

    // MARK: - helpers

    private struct ToolRun {
        let code: Int32
        let stderr: String
    }

    private func runProcess(_ tool: URL, _ arguments: [String]) -> ToolRun {
        if config.debugSlowTools > 0 {
            // Tests only (--debug-slow-tools): stretch each stage so the running card's ring
            // can be observed; the ring's own estimate stays based on the real durations.
            Thread.sleep(forTimeInterval: config.debugSlowTools)
        }
        let process = Process()
        process.executableURL = tool
        process.arguments = arguments
        let stderrPipe = Pipe()
        process.standardError = stderrPipe
        // stdout goes to the null device, not a pipe: nothing needs it, and a chatty tool would
        // fill a pipe nobody drains until after waitUntilExit and deadlock.
        process.standardOutput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return ToolRun(code: -1, stderr: " \(error)")
        }
        // Drain stderr before waiting, so the tool cannot block on a full error pipe either.
        let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return ToolRun(code: process.terminationStatus,
                       stderr: String(data: stderrData, encoding: .utf8) ?? "")
    }

    private func detail(_ message: String) -> String {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "" : ": \(trimmed)"
    }

    private func percent(_ before: Int, _ after: Int) -> String {
        guard before > 0 else { return "-0%" }
        return "-\(Int((Double(before - after) / Double(before) * 100).rounded()))%"
    }

    // MARK: - changed-during-optimisation guard

    // Folder mode: compared against a fresh stat right before the original is tagged.
    private struct SourceStamp {
        let inode: UInt64
        let size: Int
        let modified: Date

        init?(attributes: [FileAttributeKey: Any]) {
            guard let inodeNumber = attributes[.systemFileNumber] as? NSNumber,
                  let size = attributes[.size] as? NSNumber,
                  let modified = attributes[.modificationDate] as? Date else { return nil }
            self.inode = inodeNumber.uint64Value
            self.size = size.intValue
            self.modified = modified
        }

        func matches(_ other: SourceStamp) -> Bool {
            inode == other.inode && size == other.size && modified == other.modified
        }
    }

    private func unchanged(_ path: String, since stamp: SourceStamp?) -> Bool {
        guard let stamp else { return true }   // nothing recorded → nothing to compare
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let now = SourceStamp(attributes: attributes) else { return false }  // gone/unreadable: changed
        return stamp.matches(now)
    }

    // At most 3 rounds of "changed during optimisation", then one error line; the watcher turns
    // .retry into a fresh wait-until-stable cycle (the file is still settling).
    private func retryChanged(_ path: String) -> Outcome {
        let count = (retries[path] ?? 0) + 1
        if count <= 3 {
            retries[path] = count
            Log.write("changed during optimisation, retrying \(path)")
            return .retry
        }
        return fail(path, "changed \(count - 1) times during optimisation, giving up")
    }

    private func fail(_ path: String, _ message: String) -> Outcome {
        Log.write("error \(path): \(message)")
        emit(ResultEvent(kind: .error, path: path, status: message, source: nil, original: nil))
        return .failed(message)
    }
}
