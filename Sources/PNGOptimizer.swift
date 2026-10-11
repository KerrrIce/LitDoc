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

    @discardableResult
    static func set(_ name: String, path: String, value: String = "true") -> Bool {
        var value = value
        return value.withUTF8 { buffer in
            guard let base = buffer.baseAddress else { return false }
            return setxattr(path, name, base, buffer.count, 0, 0) == 0
        }
    }
}

final class PNGOptimizer {
    enum Mode {
        case inPlace                       // watched folder (§5.2 "Watched folder")
        case copy(to: String)              // target folder; clash → "<name> 2.png" (§5.2 "Dropped")
    }

    enum Outcome {
        case optimised(before: Int, after: Int, output: String)
        case alreadyOptimal(output: String, size: Int)
        case failed(String)
    }

    static let tag = "com.lez.cloppy.optimised"   // xattr on files, type on the pasteboard

    private let config: Config
    private let queue = DispatchQueue(label: "com.lez.cloppy.optimiser")  // serial: one file at a time

    init(config: Config) {
        self.config = config
    }

    // Watcher entry (folder mode): enqueues on the serial queue; the completion fires once the
    // file is fully done — any outcome, including errors — so the watcher may consider it again.
    func optimise(path: String, mode: Mode, completion: (() -> Void)? = nil) {
        queue.async {
            _ = self.run(sourcePath: path, mode: mode)
            completion?()
        }
    }

    // One-shot entry (--optimise-copy): synchronous, no pasteboard side effects.
    func optimiseSync(path: String, mode: Mode) -> Outcome {
        queue.sync { run(sourcePath: path, mode: mode) }
    }

    // MARK: - the pipeline (§5.1)

    private func run(sourcePath: String, mode: Mode) -> Outcome {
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
            let stripped = runProcess(oxipng, ["-o", "2", "--strip", "safe", "--quiet", current.path])
            guard stripped.code == 0 else {
                return fail(sourcePath, "oxipng exited \(stripped.code)\(detail(stripped.stderr))")
            }
            guard let data = fm.contents(atPath: current.path), !data.isEmpty else {
                return fail(sourcePath, "cannot read optimised work file")
            }

            // 4. Keep the result only when strictly smaller (§5.1 step 4).
            if data.count < before {
                switch mode {
                case .inPlace: return writeInPlace(sourcePath, data: data, before: before)
                case .copy(let dir): return writeCopy(sourcePath, dir: dir, data: data, before: before, changed: true)
                }
            }
            // Not smaller: the folder file is tagged and left byte-identical; the copy mode
            // still writes an unchanged copy so the target folder holds what was dropped.
            let original = fm.contents(atPath: sourcePath) ?? data
            switch mode {
            case .inPlace: return tagInPlace(sourcePath, data: original)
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
        do {
            let backupDir = URL(fileURLWithPath: config.cacheDir).appendingPathComponent("backups")
            try fm.createDirectory(at: backupDir, withIntermediateDirectories: true)
            let stamp = backupStamp()
            let name = (((path as NSString).lastPathComponent as NSString).deletingPathExtension)
            let backup = backupDir.appendingPathComponent("\(stamp)-\(name).png")
            try fm.copyItem(at: URL(fileURLWithPath: path), to: backup)
        } catch {
            return fail(path, "cannot back up original: \(error)")
        }
        // Tag FIRST, then overwrite the bytes in place (same inode): the creation date (used by
        // screenshot-cleanup) and Finder xattrs (kMDItemIsScreenCapture, …) survive. No
        // replace/rename — that would give the file a new inode and drop them.
        guard Xattr.set(PNGOptimizer.tag, path: path) else {
            return fail(path, "cannot set xattr \(PNGOptimizer.tag)")
        }
        do {
            let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: path))
            defer { try? handle.close() }
            try handle.truncate(atOffset: 0)
            try handle.write(contentsOf: data)
            try handle.synchronize()
        } catch {
            return fail(path, "cannot write in place: \(error)")
        }
        Log.write("optimised \(path) \(before) -> \(data.count) bytes (\(percent(before, data.count))) [folder]")
        putOnPasteboard(path: path, data: data)
        return .optimised(before: before, after: data.count, output: path)
    }

    private func tagInPlace(_ path: String, data: Data) -> Outcome {
        guard Xattr.set(PNGOptimizer.tag, path: path) else {
            return fail(path, "cannot set xattr \(PNGOptimizer.tag)")
        }
        Log.write("already optimal \(path) [folder]")
        putOnPasteboard(path: path, data: data)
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
        guard Xattr.set(PNGOptimizer.tag, path: target) else {
            return fail(source, "cannot set xattr \(PNGOptimizer.tag) on \(target)")
        }
        if changed {
            Log.write("optimised \(target) \(before) -> \(data.count) bytes (\(percent(before, data.count))) [copy]")
            return .optimised(before: before, after: data.count, output: target)
        }
        Log.write("already optimal \(target) [copy]")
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

    // MARK: - pasteboard (§5.1 step 5, folder mode only for now)

    // One item: PNG data + file URL + path string + the marker type (mirrors Clop's
    // copyImageFilePath = true). Always on the main thread; NSPasteboard(name:) with
    // --pasteboard so tests never touch the user's real clipboard.
    private func putOnPasteboard(path: String, data: Data) {
        let name = config.pasteboardName.map { NSPasteboard.Name($0) } ?? .general
        let url = URL(fileURLWithPath: path)
        DispatchQueue.main.async {
            let pasteboard = NSPasteboard(name: name)
            pasteboard.clearContents()
            let item = NSPasteboardItem()
            item.setData(data, forType: .png)
            item.setString(url.absoluteString, forType: .fileURL)
            item.setString(path, forType: .string)
            item.setString("true", forType: NSPasteboard.PasteboardType(PNGOptimizer.tag))
            if !pasteboard.writeObjects([item]) {
                Log.write("error \(path): pasteboard write failed")
            }
        }
    }

    // MARK: - helpers

    private struct ToolRun {
        let code: Int32
        let stderr: String
    }

    private func runProcess(_ tool: URL, _ arguments: [String]) -> ToolRun {
        let process = Process()
        process.executableURL = tool
        process.arguments = arguments
        let stderrPipe = Pipe()
        let stdoutPipe = Pipe()
        process.standardError = stderrPipe
        process.standardOutput = stdoutPipe
        do {
            try process.run()
        } catch {
            return ToolRun(code: -1, stderr: " \(error)")
        }
        // Read before waiting, so a chatty tool cannot fill the pipe and deadlock.
        let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        _ = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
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

    private func fail(_ path: String, _ message: String) -> Outcome {
        Log.write("error \(path): \(message)")
        return .failed(message)
    }
}
