// PNG optimisation (PLAN.md §5.1): pngquant with Clop's exact setting, then oxipng, serially,
// one file at a time. The external tools only ever touch copies under <cache>/work/, which are
// deleted afterwards. Three output modes planned; job J02 implements two:
//   - inPlace: watched folder (§5.2) — backup, tag, then truncate+write the same inode;
//   - copy:    a fresh file in a target folder (--optimized-dir now, the clipboard cache later).
// Each result is one grep-able log line (no cards yet — that is job J03).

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

    // Best-effort removal; false just means it was not there (or is already gone).
    @discardableResult
    static func remove(_ name: String, path: String) -> Bool {
        removexattr(path, name, 0) == 0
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
        case inPlace                       // watched folder (§5.2 "Watched folder")
        case copy(to: String)              // target folder; clash → "<name> 2.png" (§5.2 "Dropped")
    }

    enum Outcome {
        case optimised(before: Int, after: Int, output: String, backup: String?)
        case alreadyOptimal(output: String, size: Int)
        case failed(String)
        case retry   // in place only: the source changed while the tools ran — watcher re-queues it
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
        // Snapshot for the changed-during-optimisation guard (in place mode): the tools take a
        // moment, and if the file on disk is not exactly this one (same inode/size/mtime) when
        // the result is about to be written, someone rewrote it meanwhile — write nothing then.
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

            // 4. Keep the result only when strictly smaller (§5.1 step 4).
            emitStage(sourcePath, .writing)
            if data.count < before {
                switch mode {
                case .inPlace:
                    guard unchanged(sourcePath, since: sourceStamp) else { return retryChanged(sourcePath) }
                    return writeInPlace(sourcePath, data: data, before: before)
                case .copy(let dir): return writeCopy(sourcePath, dir: dir, data: data, before: before, changed: true)
                }
            }
            // Not smaller: the folder file is tagged and left byte-identical; the copy mode
            // still writes an unchanged copy so the target folder holds what was dropped.
            let original = fm.contents(atPath: sourcePath) ?? data
            switch mode {
            case .inPlace:
                guard unchanged(sourcePath, since: sourceStamp) else { return retryChanged(sourcePath) }
                return tagInPlace(sourcePath, data: original)
            case .copy(let dir): return writeCopy(sourcePath, dir: dir, data: original, before: before, changed: false)
            }
        } catch {
            return fail(sourcePath, "\(error)")
        }
    }

    // MARK: - output modes (§5.2)

    private func writeInPlace(_ path: String, data: Data, before: Int) -> Outcome {
        let fm = FileManager.default
        // Back up the original first (§5.2): no backup, no overwrite.
        var backupPath = ""
        do {
            let backupDir = URL(fileURLWithPath: config.cacheDir).appendingPathComponent("backups")
            try fm.createDirectory(at: backupDir, withIntermediateDirectories: true)
            let stamp = backupStamp()
            let name = (((path as NSString).lastPathComponent as NSString).deletingPathExtension)
            let backup = backupDir.appendingPathComponent("\(stamp)-\(name).png")
            try fm.copyItem(at: URL(fileURLWithPath: path), to: backup)
            backupPath = backup.path
        } catch {
            return fail(path, "cannot back up original: \(error)")
        }
        // Tag FIRST, then overwrite the bytes in place (same inode): the creation date (used by
        // screenshot-cleanup) and Finder xattrs (kMDItemIsScreenCapture, …) survive. No
        // replace/rename — that would give the file a new inode and drop them.
        if let reason = Xattr.set(PNGOptimizer.tag, path: path) {
            return fail(path, "cannot set xattr \(PNGOptimizer.tag): \(reason)")
        }
        do {
            let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: path))
            do {
                try handle.truncate(atOffset: 0)
                try handle.write(contentsOf: data)
                try handle.synchronize()
                try? handle.close()
            } catch {
                // A failed write must never leave a damaged screenshot: roll the backup's bytes
                // back into the same inode and drop the tag again (it is not optimised now).
                try? handle.close()
                return fail(path, "cannot write in place: \(error); \(restore(path: path, from: backupPath))")
            }
        } catch {
            return fail(path, "cannot write in place: \(error)")
        }
        Log.write("optimised \(path) \(before) -> \(data.count) bytes (\(percent(before, data.count))) [folder]")
        putOnPasteboard(path: path, data: data)
        emit(ResultEvent(kind: .folder, path: path,
                         status: PNGOptimizer.statusLine(before: before, after: data.count),
                         backup: backupPath))
        return .optimised(before: before, after: data.count, output: path, backup: backupPath)
    }

    // Best-effort rollback after a failed in-place write; returns a short outcome for the log.
    private func restore(path: String, from backup: String) -> String {
        let fm = FileManager.default
        guard let data = fm.contents(atPath: backup) else { return "restore failed: cannot read backup" }
        do {
            let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: path))
            defer { try? handle.close() }
            try handle.truncate(atOffset: 0)
            try handle.write(contentsOf: data)
            try handle.synchronize()
        } catch {
            return "restore failed: \(error)"
        }
        Xattr.remove(PNGOptimizer.tag, path: path)
        return "original restored from backup"
    }

    private func tagInPlace(_ path: String, data: Data) -> Outcome {
        if let reason = Xattr.set(PNGOptimizer.tag, path: path) {
            return fail(path, "cannot set xattr \(PNGOptimizer.tag): \(reason)")
        }
        Log.write("already optimal \(path) [folder]")
        putOnPasteboard(path: path, data: data)
        emit(ResultEvent(kind: .folder, path: path, status: "Already optimal", backup: nil))
        return .alreadyOptimal(output: path, size: data.count)
    }

    private func writeCopy(_ source: String, dir: String, data: Data, before: Int, changed: Bool) -> Outcome {
        let fm = FileManager.default
        do {
            try fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        } catch {
            return fail(source, "cannot create \(dir): \(error)")
        }
        let base = ((source as NSString).deletingPathExtension as NSString).lastPathComponent
        guard let target = firstFreeName(dir: dir, base: base) else {
            return fail(source, "cannot pick a free name in \(dir)")
        }
        do {
            try data.write(to: URL(fileURLWithPath: target), options: .atomic)
        } catch {
            return fail(source, "cannot write \(target): \(error)")
        }
        if let reason = Xattr.set(PNGOptimizer.tag, path: target) {
            return fail(source, "cannot set xattr \(PNGOptimizer.tag) on \(target): \(reason)")
        }
        if changed {
            Log.write("optimised \(target) \(before) -> \(data.count) bytes (\(percent(before, data.count))) [copy]")
            emit(ResultEvent(kind: .folder, path: target,
                             status: PNGOptimizer.statusLine(before: before, after: data.count),
                             backup: nil))
            return .optimised(before: before, after: data.count, output: target, backup: nil)
        }
        Log.write("already optimal \(target) [copy]")
        emit(ResultEvent(kind: .folder, path: target, status: "Already optimal", backup: nil))
        return .alreadyOptimal(output: target, size: data.count)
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

    // Card actions (Copy, Restore — job J03) write the very same item; main thread only.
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

    private func backupStamp() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd'T'HHmmss.SSS"
        formatter.timeZone = TimeZone(identifier: "UTC")
        return formatter.string(from: Date()) + "-" + UUID().uuidString.prefix(6)
    }

    // MARK: - changed-during-optimisation guard

    // In place mode, compared against a fresh stat right before any mutation of the source.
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
        emit(ResultEvent(kind: .error, path: path, status: message, backup: nil))
        return .failed(message)
    }

    // Card "Restore original" (§5.4, job J03): write the backup's bytes back into the file in
    // place — same inode, creation date and Finder xattrs survive, and the optimised tag stays,
    // so the file is never re-optimised. Nil on success; an error message (with the system's
    // reason) on failure, with the file left untouched. Main thread (a card action).
    static func restoreOriginal(path: String, backup: String) -> String? {
        let fm = FileManager.default
        guard let data = fm.contents(atPath: backup) else {
            let reason = fm.fileExists(atPath: backup) ? "cannot read file" : "no such file"
            return "cannot read backup \(backup): \(reason)"
        }
        do {
            let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: path))
            do {
                try handle.truncate(atOffset: 0)
                try handle.write(contentsOf: data)
                try handle.synchronize()
                try? handle.close()
            } catch {
                try? handle.close()
                return "cannot write \(path): \(error)"
            }
        } catch {
            return "cannot write \(path): \(error)"
        }
        Log.write("restored \(path) from \(backup)")
        return nil
    }
}
