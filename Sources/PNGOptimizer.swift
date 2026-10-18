// PNG optimisation (PLAN.md §5.1): pngquant with Clop's exact setting, then oxipng, serially,
// one file at a time. The external tools only ever touch copies under <cache>/work/, which are
// deleted afterwards. Both output modes write a COPY (the in-place rewrite with a cache backup
// was removed 2026-10-13, when the user chose "optimised copies in OptimizedPics, the original
// stays untouched" — the original itself is the backup now):
//   - folderCopy: watched folder (§5.2) — the original is only TAGGED (never modified), the
//     optimised copy lands in --optimized-dir and on the clipboard, log tag [folder];
//   - copy: a fresh file in a target folder (--optimise-copy, and the drop zone with
//     forDrop = true: then the "source" line, the clipboard and a dropped-kind card event
//     come along too); log tag [copy].
// Folder-mode logging is TWO grep-able lines so both files can be traced from the log:
//   "source <original>"        the untouched screenshot in the watched folder
//   "optimised|already optimal <copy> … [folder]"   the result written to the optimized dir.

import AppKit
import Foundation

// The marker xattr (PLAN.md §6): present on every file LitDoc has already optimised, so neither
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

    // J13 (audit B03): tag THROUGH a descriptor — the file opened O_NOFOLLOW (read-only)
    // at the start of the pipeline, kept open until now. fsetxattr never follows a symlink
    // and always names the inode the bytes came from; the caller verifies the path still
    // does (lstat vs fstat) first. The descriptor may be O_RDONLY — macOS checks the FILE's
    // permissions, not the open mode: a writable original is tagged fine, a read-only one
    // fails with EACCES "Permission denied", exactly like the old path-based setxattr.
    @discardableResult
    static func set(_ name: String, fd: Int32, value: String = "true") -> String? {
        var value = value
        let code = value.withUTF8 { buffer -> Int32 in
            guard let base = buffer.baseAddress else { return -1 }
            return fsetxattr(fd, name, base, buffer.count, 0, 0)
        }
        return code == 0 ? nil : String(cString: strerror(errno))
    }
}

// Tests only (--debug-fail, audit A06 + B03): make one step of publishing a copy fail on
// demand, so the cleanup after EVERY step can be verified end to end (nothing is ever left
// in the optimized dir, no existing file is ever replaced, the original keeps no marker).
enum DebugFail: String {
    case tagCopy = "tag-copy"            // setting the marker xattr on the temp copy fails
    case publish                          // publishing (exclusively renaming) the temp copy fails
    case tagOriginal = "tag-original"    // tagging the watched original fails (folder mode)
    case replaceBeforeTag = "replace-before-tag"   // B03 tests: swap the source for a NEW file
    case symlinkBeforeTag = "symlink-before-tag"   // B03 tests: swap it for a symlink to a bait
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
        case copy(to: String, forDrop: Bool)   // one-shot / drop zone: "<name>.png", clash → "<name> 2.png";
                                             // forDrop (J05): + "source" line, clipboard, dropped cards
        case batchCopy(to: String)            // J15 (§5.7): a member of a multi-file drop — exactly
                                             // copy(to:, forDrop: true) EXCEPT the clipboard: never a
                                             // per-file write; the drop's DropBatch makes ONE write
                                             // with all results when the last member finishes
        case folderCopy(to: String)            // watched folder (§5.2): + tag the original, clipboard, [folder]
    }

    enum Outcome {
        case optimised(before: Int, after: Int, output: String)
        case alreadyOptimal(output: String, size: Int)
        case failed(String)
        case retry   // folder mode: the source changed while the tools ran — watcher re-queues it
    }

    static let tag = "com.lez.litdoc.optimised"   // xattr on files, type on the pasteboard
    // J17 (PLAN §0): the marker LitDoc writes. The OLD Cloppy marker is still RECOGNISED on
    // existing files (the migration renames the output folder but never re-marks its files)
    // — see carriesMarker(_:); only the new name is ever written.
    static let legacyTag = "com.lez.cloppy.optimised"
    // J06 r2 (§5.7): "Restore original" items carry THIS type instead — they are not
    // optimised files (the original has no marker); a future clipboard watcher must
    // recognise both as LitDoc's own writes.
    static let restoredTag = "com.lez.litdoc.restored"

    // True when the file carries LitDoc's marker OR the old Cloppy one: a file either app
    // produced must never be re-processed (the watcher's candidate filter, the drop zone's
    // re-drop skip) or re-shown (J17, PLAN §0 "the old one is still recognised").
    static func carriesMarker(_ path: String) -> Bool {
        Xattr.has(tag, path: path) || Xattr.has(legacyTag, path: path)
    }

    private let config: Config
    private let queue = DispatchQueue(label: "com.lez.litdoc.optimiser")  // serial: one file at a time
    private var retries: [String: Int] = [:]   // on queue: changed-during-optimisation rounds per path
    private var debugReplaced = Set<String>()  // on queue (tests, audit B03): paths already
                                               // swapped once by the replace-before-tag hooks

    init(config: Config) {
        self.config = config
    }

    // Job J03: set by the app delegate — one event per result line ("optimised" / "already
    // optimal" / "error"), delivered on the main thread, because cards are main-thread only.
    // nil (one-shot --optimise-copy mode) means no UI is watching.
    var onResult: ((ResultEvent) -> Void)?

    // J06 r2 (§5.6/§5.7): the "Copy results to the clipboard" switch, read at the moment a
    // result is ready (the pasteboard write follows the publish, so the flag is checked
    // exactly there). The app delegate points it at Settings; the default (one-shot mode,
    // which has no pasteboard side effects anyway) is on.
    var clipboardEnabled: () -> Bool = { true }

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
        let folderMode: Bool
        if case .folderCopy = mode { folderMode = true } else { folderMode = false }
        // (audit A01) The source must be a REGULAR FILE, opened WITHOUT following symlinks
        // (O_NOFOLLOW) — a symlink used to be copied as a link, and oxipng then rewrote the
        // link's target. And (audit A09) the 50 MB ceiling is re-checked HERE, on the very
        // descriptor the bytes come from: the file may have grown since the watcher first
        // measured it. Either problem fails this one file; nothing is written anywhere.
        // J13 (audit B03): folder mode KEEPS the descriptor open until the original is
        // tagged — the marker goes through it (fsetxattr works on a read-only descriptor;
        // macOS checks the file's permissions, not the open mode, so a read-only original
        // fails at the tag step with exactly the error it always had).
        // J13 (audit B05): O_NONBLOCK so the open itself can never hang — a FIFO named
        // .png (no writer yet) used to block here, before any deadline started; the fstat
        // below rejects it right away. Cleared again before reading. The source is NEVER
        // opened for writing, in any mode — a file LitDoc must never modify.
        let fd = open(sourcePath, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else {
            let reason = errno == ELOOP
                ? "not a regular file (symbolic link)"
                : "cannot read file (\(String(cString: strerror(errno))))"
            return fail(sourcePath, reason)
        }
        defer { close(fd) }   // (audit B03) held open through publication + tagging
        var st = stat()
        guard fstat(fd, &st) == 0 else {
            return fail(sourcePath, "cannot read file (\(String(cString: strerror(errno))))")
        }
        guard (st.st_mode & S_IFMT) == S_IFREG else {
            let kind = PNGOptimizer.fileKindName(st.st_mode)
            return fail(sourcePath, "not a regular file (\(kind))")
        }
        guard Int(clamping: st.st_size) <= FolderWatcher.maxBytes else {
            return fail(sourcePath, "too large (\(st.st_size) bytes)")
        }
        PNGOptimizer.clearNonBlocking(fd: fd)   // (audit B05) reading is blocking again
        // The bytes are read from THIS descriptor and kept in memory: the source path is
        // never read again (the "Already optimal" result below reuses them), and no tool can
        // ever reach the original (audit A01).
        guard let sourceData = PNGOptimizer.readAll(fd: fd), !sourceData.isEmpty else {
            return fail(sourcePath, "cannot read file")
        }
        let before = sourceData.count
        // Snapshot for the changed-during-optimisation guard (folder mode), taken from the
        // same descriptor the bytes came from and compared against a fresh lstat right
        // before the original is tagged: if the file on disk is not exactly this one, someone
        // rewrote it meanwhile — the result is discarded then.
        let sourceStamp = SourceStamp(st)

        // 1. Work copy: the tools never touch anything outside <cache>/work/. in.png is a
        //    brand-new regular file created EXCLUSIVELY from the bytes above (audit A01) —
        //    copyItem would have preserved a symlinked source, letting the tools reach
        //    through it; ours cannot contain anything but the bytes we just read.
        let workDir = URL(fileURLWithPath: config.cacheDir)
            .appendingPathComponent("work/\(UUID().uuidString)")
        defer { try? fm.removeItem(at: workDir) }
        do {
            try fm.createDirectory(at: workDir, withIntermediateDirectories: true)
            let inURL = workDir.appendingPathComponent("in.png")
            if let reason = PNGOptimizer.writeNewFile(at: inURL.path, data: sourceData, mode: 0o600) {
                return fail(sourcePath, "cannot write work file \(inURL.path): \(reason)")
            }

            // 2. pngquant, Clop's exact setting (notes/png-research.md). Never --strip (it drops
            //    the pHYs 144 dpi Retina marker), never a quality ceiling below 100.
            emitStage(sourcePath, .pngquant)
            let qURL = workDir.appendingPathComponent("q.png")
            let quantised = runProcess(pngquant, [
                "--speed", "4", "--quality", "0-100", "--skip-if-larger", "--force",
                "--output", qURL.path, "--", inURL.path,
            ])
            if quantised.timedOut {
                return fail(sourcePath, "\(pngquant.lastPathComponent) timed out after "
                                    + "\(PNGOptimizer.secondsText(config.toolTimeout)) s")
            }
            var current = inURL
            switch quantised.code {
            case 0: current = qURL
            case 98: break                      // not smaller: continue with the unchanged original
            default: return fail(sourcePath, "pngquant exited \(quantised.code)\(detail(quantised.stderr))")
            }

            // 3. oxipng; --strip safe keeps pHYs while removing EXIF/text metadata.
            emitStage(sourcePath, .oxipng)
            let stripped = runProcess(oxipng, ["-o", "2", "--strip", "safe", "--quiet", current.path])
            if stripped.timedOut {
                return fail(sourcePath, "\(oxipng.lastPathComponent) timed out after "
                                    + "\(PNGOptimizer.secondsText(config.toolTimeout)) s")
            }
            guard stripped.code == 0 else {
                return fail(sourcePath, "oxipng exited \(stripped.code)\(detail(stripped.stderr))")
            }
            guard let data = fm.contents(atPath: current.path), !data.isEmpty else {
                return fail(sourcePath, "cannot read optimised work file")
            }

            // 4. Keep the result only when strictly smaller (§5.1 step 4). Not smaller: the
            //    original's bytes (kept in memory, audit A01) are written out unchanged, so
            //    the optimized dir still holds every screenshot ("Already optimal").
            emitStage(sourcePath, .writing)
            let improved = data.count < before
            let result = improved ? data : sourceData

            if case .folderCopy = mode {
                // Folder mode (§5.2, J02b): the source must still be the file the work copy was
                // made of — if someone rewrote it while the tools ran, discard the result and
                // let the watcher retry (up to 3 rounds). An early check (the full stamp)
                // here avoids publishing a copy the authoritative identity check below
                // would only remove again.
                guard unchanged(sourcePath, since: sourceStamp) else { return retryChanged(sourcePath) }
            }
            // Write the copy FIRST (J02b round 2): when the write fails (disk full, no access
            // to the optimized dir yet right after an install) the original keeps NO marker,
            // so a changed file or an app restart retries it — the watcher's failure memory
            // holds the retry loop off until then. Nothing is logged and nothing goes on the
            // clipboard yet: those follow only once every step of the mode has succeeded.
            let written = PNGOptimizer.writeCopy(source: sourcePath, dir: dir(of: mode),
                                                 data: result, debugFail: config.debugFail)
            guard let target = written.target else {
                return fail(sourcePath, written.error ?? "cannot write copy")
            }
            if folderMode {
                // J13 (audit B03): only now, with the copy published, mark the original as
                // handled — through the DESCRIPTOR the bytes came from, and only after
                // confirming the path still names that same inode (lstat dev+ino vs the
                // open-time fstat). A replacement (a new file, or a symlink planted over the
                // path) gets NO marker, the published copy is removed again and the run
                // retries as "changed during optimisation": the replacement deserves its
                // own optimisation, an unrelated symlink target must never be touched, and
                // fsetxattr never follows anything.
                // The two --debug-fail hooks swap the source right here to exercise it —
                // ONCE per path (a real race replaces a file once; every retry after that
                // must process the replacement normally).
                if config.debugFail == .replaceBeforeTag || config.debugFail == .symlinkBeforeTag,
                   !debugReplaced.contains(sourcePath) {
                    debugReplaced.insert(sourcePath)
                    PNGOptimizer.debugReplaceSource(at: sourcePath, with: sourceData,
                                                    asSymlink: config.debugFail == .symlinkBeforeTag)
                }
                var now = stat()
                guard lstat(sourcePath, &now) == 0,
                      now.st_dev == st.st_dev, now.st_ino == st.st_ino else {
                    try? fm.removeItem(atPath: target)
                    return retryChanged(sourcePath)
                }
                // When the marker cannot be set (a read-only file), remove the copy again —
                // nothing may be left in the optimized dir — and fail exactly as before.
                // --debug-fail tag-original fails this step on purpose (tests, audit A06);
                // J13: the injection comes BEFORE the real fsetxattr now, so the simulated
                // failure really leaves the original untagged (tests/J10.sh N6 agrees).
                var tagError: String?
                if config.debugFail == .tagOriginal {
                    tagError = "debug-fail tag-original"
                } else {
                    tagError = Xattr.set(PNGOptimizer.tag, fd: fd)
                }
                if let reason = tagError {
                    try? fm.removeItem(atPath: target)
                    return fail(sourcePath, "cannot set xattr \(PNGOptimizer.tag): \(reason)")
                }
            }
            // Both steps succeeded: the grep-able log (folder mode and drops: "source <original>"
            // before the result line naming the copy), the clipboard, the card event. A dropped
            // file's result event is kind .dropped (J05): a card with NO Restore button — the
            // original was never touched, there is nothing to restore.
            let folder: Bool
            if case .folderCopy = mode { folder = true } else { folder = false }
            let dropped: Bool   // a drop card + "source" line: single drops AND batch members
            if case .copy(_, true) = mode { dropped = true } else if case .batchCopy = mode { dropped = true } else { dropped = false }
            // J15 (§5.7, user 2026-10-17 "All results together"): a multi-file drop NEVER writes
            // per file — its DropBatch makes ONE write with every result when the batch's last
            // member finishes. Single drops and screenshots keep today's immediate write.
            let batchMember: Bool
            if case .batchCopy = mode { batchMember = true } else { batchMember = false }
            let toClipboard = (folder || dropped) && !batchMember
            if folder || dropped { Log.write("source \(sourcePath)") }
            if improved {
                Log.write("optimised \(target) \(before) -> \(result.count) bytes "
                          + "(\(percent(before, result.count))) [\(folder ? "folder" : "copy")]")
                if toClipboard { putOnPasteboard(path: target, data: result) }
                emit(ResultEvent(kind: dropped ? .dropped : .folder, path: target,
                                 status: PNGOptimizer.statusLine(before: before, after: result.count),
                                 source: (folder || dropped) ? sourcePath : nil,
                                 original: folder ? sourcePath : nil))
                return .optimised(before: before, after: result.count, output: target)
            }
            Log.write("already optimal \(target) [\(folder ? "folder" : "copy")]")
            if toClipboard { putOnPasteboard(path: target, data: result) }
            emit(ResultEvent(kind: dropped ? .dropped : .folder, path: target, status: "Already optimal",
                             source: (folder || dropped) ? sourcePath : nil, original: nil))
            return .alreadyOptimal(output: target, size: result.count)
        } catch {
            return fail(sourcePath, "\(error)")
        }
    }

    // MARK: - output modes (§5.2)

    private func dir(of mode: Mode) -> String {
        switch mode {
        case .copy(let dir, _), .batchCopy(let dir), .folderCopy(let dir): return dir
        }
    }

    // Writes <name>.<ext> into dir (clash → "<name> 2.<ext>", the folder created if missing)
    // and tags the copy (audit A02/A06): the bytes go into a hidden temp file in the DESTINATION
    // folder (created exclusively), the marker xattr is set on the temp file, and only then is
    // it published under its final name — renamex_np(RENAME_EXCL) is atomic and NEVER
    // replaces an existing file, whatever else is creating names in that folder at the same
    // moment (EEXIST → try the next name). Any failure removes the temp file: nothing is
    // ever left behind. On failure target is nil and error carries the message for the error
    // card/log line. --debug-fail tag-copy/publish fails that step on purpose (tests).
    // J06: shared with PDFCompressor (its copies publish exactly the same way) — hence
    // internal, the `ext` parameter ("png" keeps the PNG behaviour identical) and the
    // debugFail parameter (the PNG pipeline passes its --debug-fail; PDFs have none).
    static func writeCopy(source: String, dir: String, data: Data, ext: String = "png",
                          debugFail: DebugFail? = nil)
        -> (target: String?, error: String?) {
        let fm = FileManager.default
        do {
            try fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        } catch {
            return (nil, "cannot create \(dir): \(error)")
        }
        let base = ((source as NSString).deletingPathExtension as NSString).lastPathComponent
        let tmp = (dir as NSString).appendingPathComponent(".cloppy-\(UUID().uuidString).tmp")
        if let reason = PNGOptimizer.writeNewFile(at: tmp, data: data, mode: 0o644) {
            try? fm.removeItem(atPath: tmp)
            return (nil, "cannot write into \(dir): \(reason)")
        }
        var tagError = Xattr.set(PNGOptimizer.tag, path: tmp)
        if debugFail == .tagCopy { tagError = "debug-fail tag-copy" }
        if let reason = tagError {
            try? fm.removeItem(atPath: tmp)
            return (nil, "cannot set xattr \(PNGOptimizer.tag): \(reason)")
        }
        // "<name>.png", "<name> 2.png", "<name> 3.png", … (§5.2 naming); every name is
        // CLAIMED atomically, so two concurrent runs can never pick (or overwrite) the same.
        for i in 1...1000 {
            let name = i == 1 ? "\(base).\(ext)" : "\(base) \(i).\(ext)"
            let target = (dir as NSString).appendingPathComponent(name)
            if debugFail == .publish {
                try? fm.removeItem(atPath: tmp)
                return (nil, "cannot publish \(target): debug-fail publish")
            }
            var code = renamex_np(tmp, target, UInt32(RENAME_EXCL))
            if code != 0 && errno == ENOTSUP {
                // A filesystem without RENAME_EXCL (audit A02): link() is just as atomic and
                // also fails with EEXIST when the name is taken.
                code = link(tmp, target)
                if code == 0 { unlink(tmp) }
            }
            if code == 0 { return (target, nil) }
            if errno != EEXIST {
                let reason = String(cString: strerror(errno))
                try? fm.removeItem(atPath: tmp)
                return (nil, "cannot publish \(target): \(reason)")
            }
            // EEXIST: that name is taken — on to the next
        }
        try? fm.removeItem(atPath: tmp)
        return (nil, "cannot pick a free name in \(dir)")
    }

    // (audit A01/A02) A brand-new file, created with O_CREAT|O_EXCL — it can never replace,
    // and never follow, anything that already sits at the path. J14 (audit C05): the
    // failing call's OWN errno is returned (nil = success) — the open's errno when the
    // file cannot be created, the write's errno otherwise — captured BEFORE the cleanup
    // (close/unlink here, removeItem at the caller), so nothing can mask the real cause
    // with a later "No such file or directory".
    static func writeNewFile(at path: String, data: Data, mode: mode_t) -> String? {
        let fd = open(path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, mode)
        guard fd >= 0 else { return String(cString: strerror(errno)) }
        let ok = writeAll(fd: fd, data: data)
        let reason = ok ? nil : String(cString: strerror(errno))   // close() must not touch it
        close(fd)
        if !ok { unlink(path) }
        return reason
    }

    // (audit B05) Opening a source with O_NONBLOCK keeps a FIFO (no writer) from blocking
    // the open; once the fstat has confirmed a REGULAR file the flag is cleared again —
    // reading a regular file is (and must be) blocking.
    static func clearNonBlocking(fd: Int32) {
        let flags = fcntl(fd, F_GETFL)
        if flags >= 0 { _ = fcntl(fd, F_SETFL, flags & ~O_NONBLOCK) }
    }

    private static func writeAll(fd: Int32, data: Data) -> Bool {
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Bool in
            guard let base = raw.baseAddress else { return raw.isEmpty }
            var offset = 0
            while offset < raw.count {
                let written = write(fd, base + offset, raw.count - offset)
                if written > 0 { offset += written; continue }
                if written < 0 && errno == EINTR { continue }
                return false
            }
            return true
        }
    }

    static func readAll(fd: Int32) -> Data? {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 1 << 20)
        while true {
            let readCount = read(fd, &buffer, buffer.count)
            if readCount > 0 { data.append(buffer, count: readCount); continue }
            if readCount == 0 { return data }   // EOF
            if errno == EINTR { continue }
            return nil
        }
    }

    // The lstat kind of a source that is not a regular file (audit A01 error message).
    static func fileKindName(_ mode: mode_t) -> String {
        switch mode & S_IFMT {
        case S_IFDIR: return "directory"
        case S_IFLNK: return "symbolic link"
        case S_IFCHR: return "character device"
        case S_IFBLK: return "block device"
        case S_IFIFO: return "FIFO"
        case S_IFSOCK: return "socket"
        default: return "special file"
        }
    }

    // "2" for 2.0, "2.5" for 2.5 — the timeout error line reads naturally either way.
    static func secondsText(_ seconds: Double) -> String {
        seconds.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(seconds)) : String(seconds)
    }

    // Startup (audit A02): remove temp files an interrupted run left in the optimized dir —
    // a crash between creating the hidden temp and publishing it would otherwise litter the
    // folder forever. ONLY temps whose modification time is more than ten minutes old: a
    // fresh one belongs to a run in progress — this instance's or another process's — and
    // must never be swept out from under it (J10 round 2). Only regular files matching
    // exactly ".cloppy-*.tmp" go, one line each; everything else stays as it is (the temp
    // prefix keeps its old Cloppy-era spelling — an in-flight temp written by the previous
    // app under that name must still be swept, J17).
    static let staleTempAge: TimeInterval = 10 * 60

    static func removeStaleTempCopies(in dir: String) {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: dir) else { return }   // no dir: nothing to do
        for name in names.sorted() where name.hasPrefix(".cloppy-") && name.hasSuffix(".tmp") {
            let path = (dir as NSString).appendingPathComponent(name)
            guard let attributes = try? fm.attributesOfItem(atPath: path),
                  attributes[.type] as? FileAttributeType == .typeRegular,
                  let modified = attributes[.modificationDate] as? Date,
                  Date().timeIntervalSince(modified) > PNGOptimizer.staleTempAge else { continue }
            do {
                try fm.removeItem(atPath: path)
                Log.write("removed leftover temp \(path)")
            } catch {
                Log.write("error cannot remove leftover temp \(path): \(error)")
            }
        }
    }

    // MARK: - pasteboard (§5.1 step 5)

    private func putOnPasteboard(path: String, data: Data) {
        guard clipboardEnabled() else { return }   // §5.6: off → no clipboard write at all
        let name = config.pasteboardName
        DispatchQueue.main.async {
            if !Pasteboard.writeItem(path: path, data: data, name: name) {
                Log.write("error \(path): pasteboard write failed")
            }
        }
    }

    // Card actions (Restore — job J03/J02b) write the very same item; main thread only.
    // J06 r2 (§5.7): the marker type is a parameter — results carry com.lez.litdoc.optimised,
    // "Restore original" carries com.lez.litdoc.restored.
    // J15 (§5.7): the item BUILDERS (pngItem/fileItem) are shared with a multi-file drop's
    // batch write — every item LitDoc puts on the clipboard, single or batched, is built
    // exactly here, so the types always match.
    enum Pasteboard {
        // J06 r2 (§5.7 order proof): with --debug-commands the result writers log the
        // published file's marker state AT THE MOMENT of the clipboard write — the
        // "clipboard write: marker present" line is the test-visible half of "marked
        // before copied" (the marker is set on the temp file before the exclusive rename
        // that publishes it; the write follows the publish by construction). The builders
        // run it, so a batch's items each carry the same proof as a single item.
        static var debugVerifyMarker = false

        private static func verifyMarker(path: String, marker: String) {
            guard debugVerifyMarker, marker == PNGOptimizer.tag else { return }
            Log.write("clipboard write: marker "
                      + (Xattr.has(PNGOptimizer.tag, path: path) ? "present" : "MISSING")
                      + " on \(path)")
        }

        // One PNG item: PNG data + file URL + path string + the marker type (mirrors Clop's
        // copyImageFilePath = true). NSPasteboard(name:) with --pasteboard so tests never touch
        // the user's real clipboard.
        static func pngItem(path: String, data: Data,
                            marker: String = PNGOptimizer.tag) -> NSPasteboardItem {
            verifyMarker(path: path, marker: marker)
            let item = NSPasteboardItem()
            item.setData(data, forType: .png)
            item.setString(URL(fileURLWithPath: path).absoluteString, forType: .fileURL)
            item.setString(path, forType: .string)
            item.setString("true", forType: NSPasteboard.PasteboardType(marker))
            return item
        }

        // A PDF result (§5.7): a FILE item like Finder's copy — file URL + absolute path +
        // the marker type, NO PDF data (the user's clipboard panel reads the file; a normal
        // paste pastes the file reference).
        static func fileItem(path: String,
                             marker: String = PNGOptimizer.tag) -> NSPasteboardItem {
            verifyMarker(path: path, marker: marker)
            let item = NSPasteboardItem()
            item.setString(URL(fileURLWithPath: path).absoluteString, forType: .fileURL)
            item.setString(path, forType: .string)
            item.setString("true", forType: NSPasteboard.PasteboardType(marker))
            return item
        }

        // One write of one or more ready-made items: clearContents + writeObjects — a
        // single result (writeItem/writeFileItem below) and a multi-file drop's ONE batch
        // write (J15, §5.7) both land here. Main thread only.
        @discardableResult
        static func writeItems(_ items: [NSPasteboardItem], name: String?) -> Bool {
            assert(Thread.isMainThread)
            guard !items.isEmpty else { return false }
            let pasteboard = NSPasteboard(name: name.map { NSPasteboard.Name($0) } ?? .general)
            pasteboard.clearContents()
            return pasteboard.writeObjects(items)
        }

        // The single-item writers, unchanged in behaviour since J02/J06.
        @discardableResult
        static func writeItem(path: String, data: Data, name: String?,
                             marker: String = PNGOptimizer.tag) -> Bool {
            writeItems([pngItem(path: path, data: data, marker: marker)], name: name)
        }

        @discardableResult
        static func writeFileItem(path: String, name: String?) -> Bool {
            writeItems([fileItem(path: path)], name: name)
        }
    }

    // MARK: - helpers

    // Tests only (audit B03): swap the source path for a different inode right before the
    // tag step — a brand-new file with the same bytes, or a symlink to a bait file next to
    // it (the bait is NOT .png-suffixed, so no watcher ever picks it up). Exactly the
    // replacement race the descriptor-based tagging must survive; driven with
    // --debug-fail replace-before-tag / symlink-before-tag.
    static func debugReplaceSource(at path: String, with data: Data, asSymlink: Bool) {
        unlink(path)
        if asSymlink {
            let bait = path + ".bait"
            if PNGOptimizer.writeNewFile(at: bait, data: data, mode: 0o644) == nil {
                symlink(bait, path)
                Log.write("debug: source replaced by a symlink right before tagging: \(path)")
            }
        } else {
            _ = PNGOptimizer.writeNewFile(at: path, data: data, mode: 0o644)
            Log.write("debug: source replaced by a new file right before tagging: \(path)")
        }
    }

    private struct ToolRun {
        let code: Int32
        let stderr: String
        let timedOut: Bool
    }

    // Every tool run has a deadline (audit A04): a pngquant/oxipng run longer than
    // --tool-timeout seconds gets SIGTERM, then SIGKILL after 2 more seconds, and fails only
    // ITS file — the serial queue carries on with the next one. stderr is captured up to
    // stderrLimit and drained past it, so a chatty tool can neither block on a full pipe nor
    // grow the error card without bound.
    private static let stderrLimit = 16 * 1024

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
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        do {
            try process.run()
        } catch {
            return ToolRun(code: -1, stderr: " \(error)", timedOut: false)
        }
        // Drain stderr WHILE the tool runs; only the first stderrLimit bytes are kept.
        final class Capture { var data = Data() }   // written by the reader, read after `drained`
        let capture = Capture()
        let drained = DispatchSemaphore(value: 0)
        DispatchQueue(label: "com.lez.litdoc.optimiser.stderr").async {
            let handle = stderrPipe.fileHandleForReading
            while true {
                let chunk = handle.availableData
                if chunk.isEmpty { break }   // EOF (the tool exited or died)
                if capture.data.count < PNGOptimizer.stderrLimit {
                    capture.data.append(chunk.prefix(PNGOptimizer.stderrLimit - capture.data.count))
                }
            }
            drained.signal()
        }
        var timedOut = false
        if done.wait(timeout: .now() + config.toolTimeout) == .timedOut {
            timedOut = true
            process.terminate()   // SIGTERM first …
            if done.wait(timeout: .now() + 2) == .timedOut {
                kill(process.processIdentifier, SIGKILL)   // … SIGKILL after 2 more seconds
                done.wait()   // SIGKILL cannot be ignored; this returns as soon as it is reaped
            }
        }
        drained.wait()   // the pipe hit EOF once the process was gone
        return ToolRun(code: process.terminationStatus,
                       stderr: String(data: capture.data, encoding: .utf8) ?? "",
                       timedOut: timedOut)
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

    // Folder mode: the stamp comes from the very descriptor the bytes were read from (fstat)
    // and is compared against a fresh lstat of the path right before the original is tagged —
    // raw stat fields, not Date (two Dates built by different paths can differ by rounding
    // while printing identically; inode/size/seconds/nanoseconds cannot).
    private struct SourceStamp {
        let inode: UInt64
        let size: Int
        let modifiedSec: Int
        let modifiedNsec: Int

        init(_ st: stat) {
            inode = st.st_ino
            size = Int(clamping: st.st_size)
            modifiedSec = Int(clamping: st.st_mtimespec.tv_sec)
            modifiedNsec = Int(clamping: st.st_mtimespec.tv_nsec)
        }

        func matches(path: String) -> Bool {
            var now = stat()
            guard lstat(path, &now) == 0 else { return false }   // gone/unreadable: changed
            return now.st_ino == inode && Int(clamping: now.st_size) == size
                && Int(clamping: now.st_mtimespec.tv_sec) == modifiedSec
                && Int(clamping: now.st_mtimespec.tv_nsec) == modifiedNsec
        }
    }

    private func unchanged(_ path: String, since stamp: SourceStamp?) -> Bool {
        stamp?.matches(path: path) ?? true   // nothing recorded → nothing to compare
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
