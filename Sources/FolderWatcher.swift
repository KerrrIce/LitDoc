// FSEvents watcher for one folder (PLAN.md §4, pattern from dmg-watch.swift): .png items created
// or renamed directly in the folder, not hidden, 50,000–50,000,000 bytes (Clop's filters), not
// already tagged. Each candidate is handed to PNGOptimizer only once its size has stopped
// changing (screenshots and downloads appear progressively). Because an FSEvents event can be
// missed (Clop's watcher once died silently), a safety rescan — at startup and every
// --rescan-interval seconds — picks up untagged PNGs added in the last 10 minutes, and the event
// stream is restarted when FSEvents reports trouble.

import CoreServices
import Foundation

final class FolderWatcher {
    // Restart the stream (and rescan) when FSEvents tells us events were lost or the root changed.
    private static let troubleFlags = Int(kFSEventStreamEventFlagMustScanSubDirs)
        | Int(kFSEventStreamEventFlagUserDropped)
        | Int(kFSEventStreamEventFlagKernelDropped)
        | Int(kFSEventStreamEventFlagRootChanged)
    // Only arrivals count: Created or Renamed into place (a browser finishing a download, or
    // screencapture mv-ing its hidden temp file to the final name). LitDoc's own folder-mode
    // writes land in the optimized dir (never watched — Config refuses --watch ==
    // --optimized-dir), and tagging an original is a plain modification, so neither
    // re-triggers anything.
    private static let appearedFlags = Int(kFSEventStreamEventFlagItemCreated)
        | Int(kFSEventStreamEventFlagItemRenamed)

    static let minBytes = 50_000        // Clop's minImageSizeKB / maxImageSizeMB filters
    static let maxBytes = 50_000_000
    private static let recentWindow: TimeInterval = 10 * 60   // rescan look-back
    private static let pngTrailer = Data([0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44,   // IEND chunk:
                                          0xAE, 0x42, 0x60, 0x82])                          // len+type+CRC

    // FSEventStreamCallback is a C function pointer and cannot capture context. J11:
    // several folders can be monitored at once, so the watchers (one per monitored
    // folder, each with its own stream and queue) park in a registry keyed by their
    // realpath'd folder — used by the `fsevent` debug command, which routes by path
    // onto the OWNING watcher's queue. J13 (audit B02): the real callback no longer
    // routes by path AT ALL — each stream carries its watcher in its context
    // (unretained; the watcher is kept alive until stop() has torn the stream down)
    // and processes only that watcher's own events on that watcher's queue. A nested
    // folder's recursive parent stream delivers child-folder events too; with path
    // routing those landed on the child watcher while running on the parent's queue,
    // tripping the queue precondition (SIGTRAP). Now the parent watcher simply IGNORES
    // deeper paths (processEvent's direct-children check) — the child's own stream
    // delivers them on the child's own queue.
    private static let registryLock = NSLock()
    private static var registry: [String: FolderWatcher] = [:]

    static func register(_ watcher: FolderWatcher, folder: String) {
        registryLock.lock(); defer { registryLock.unlock() }
        registry[folder] = watcher
    }

    static func unregister(folder: String) {
        registryLock.lock(); defer { registryLock.unlock() }
        registry.removeValue(forKey: folder)
    }

    static func watcher(forEventPath path: String) -> FolderWatcher? {
        registryLock.lock(); defer { registryLock.unlock() }
        return registry[(path as NSString).deletingLastPathComponent]
    }

    // J12: the `fsevent <path> [created|removed|renamed,…]` debug command — hands <path>,
    // with the chosen flags (plus the file flag, like a real file event), to exactly the
    // code the FSEvents callback runs (on eventQueue), so a "late" arrival, a removal or
    // a coalesced flag set can be simulated without real FSEvents (tests/J12.sh). False
    // when no watcher owns the path's folder.
    @discardableResult
    static func debugProcessEvent(path: String, flags: Int) -> Bool {
        guard let watcher = FolderWatcher.watcher(forEventPath: path) else { return false }
        watcher.eventQueue.async { _ = watcher.processEvent(path: path, flags: flags) }
        return true
    }

    // J12 r2: the flags word of that command — "created", "removed", "renamed", or a
    // comma-separated combination (FSEvents coalesces flags per path just like that);
    // the file flag is always added. Nil when the word is not a flag list — the caller
    // then treats it as part of the path.
    static func debugFlags(_ word: String) -> Int? {
        var flags = Int(kFSEventStreamEventFlagItemIsFile)
        for part in word.split(separator: ",", omittingEmptySubsequences: false) {
            switch part {
            case "created": flags |= Int(kFSEventStreamEventFlagItemCreated)
            case "removed": flags |= Int(kFSEventStreamEventFlagItemRemoved)
            case "renamed": flags |= Int(kFSEventStreamEventFlagItemRenamed)
            default: return nil
            }
        }
        return flags
    }

    private let folder: String          // realpath'd (Config), like dmg-watch: FSEvents reports /private/…
    private let config: Config
    private let optimizer: PNGOptimizer
    private let settings: Settings        // J11: the PNG output folder is read here at the
                                          // moment a file is processed, so a Settings
                                          // change applies from the next file on
    private let pause: PauseState        // J07: while paused nothing new is accepted; files
                                        // added inside a pause window stay skipped after Resume
    private let since: Date?             // J11: a folder ADDED at runtime handles only PNGs
                                          // arriving after the add - its rescans ignore any
                                          // older "date added" (nil = folders present at
                                          // launch: keep the 10-minute lookback)
    private let eventQueue = DispatchQueue(label: "com.lez.litdoc.watcher")  // serial; owns everything below
    private var pending = Set<String>() // queued or being waited on or being optimised
    private var stream: FSEventStreamRef?
    private var restartScheduled = false
    private var rescanTimer: DispatchSourceTimer?

    // One error line per failure: a file that failed optimisation is remembered by size +
    // modification date and skipped by events and rescans until it actually changes.
    // J12 (audit A12): `recordedAt` orders the memory for its hard cap (1000 records,
    // --debug-failure-cap in tests — the oldest drop first), and records for paths that no
    // longer exist are pruned on every rescan (and on a removed/renamed-out event).
    private struct FailureRecord {
        let size: Int
        let modified: Date
        let recordedAt: Date

        init?(path: String) {
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
                  attributes[.type] as? FileAttributeType == .typeRegular,
                  let size = attributes[.size] as? NSNumber,
                  let modified = attributes[.modificationDate] as? Date else { return nil }
            self.size = size.intValue
            self.modified = modified
            self.recordedAt = Date()
        }
    }
    private var failures: [String: FailureRecord] = [:]

    // The failure-memory cap: 1000 records, or --debug-failure-cap in tests.
    static let failureCapDefault = 1000

    init(folder: String, config: Config, optimizer: PNGOptimizer, pause: PauseState,
         settings: Settings, since: Date? = nil) {
        self.folder = folder
        self.config = config
        self.optimizer = optimizer
        self.pause = pause
        self.settings = settings
        self.since = since
    }

    // J03d round 2 UI callbacks, delivered on the main thread: the card appears the moment a
    // candidate is ACCEPTED — before any stability wait — with its progress ring; a retry
    // (the source changed while the tools ran) sends the same card back to the waiting stage.
    var onAccepted: ((String) -> Void)?
    var onRetry: ((String) -> Void)?

    private func notify(_ callback: ((String) -> Void)?, _ path: String) {
        guard let callback else { return }
        DispatchQueue.main.async { callback(path) }
    }

    func start() {
        // (audit A05) Everything below touches state owned by eventQueue (the stream, the
        // rescan/timer bookkeeping, pending): the stream is started, the FIRST rescan runs
        // and the timer is created ON that queue — never on the calling thread, where an
        // FSEvents delivery could already be racing the startup rescan. The block captures
        // self STRONGLY (J13, audit B02): the stream context points at this watcher, so it
        // must stay alive until stop()'s block has torn the stream down — a weak capture
        // could let it die before that, leaving a live stream with a dangling context.
        eventQueue.async { [self] in
            FolderWatcher.register(self, folder: self.folder)
            if self.config.debugNoFSEvents {
                Log.write("fsevents disabled (--debug-no-fsevents); rescans every \(self.config.rescanInterval) s only")
            } else {
                self.startStream()
            }
            self.rescan()
            let timer = DispatchSource.makeTimerSource(queue: self.eventQueue)
            timer.schedule(deadline: .now() + self.config.rescanInterval, repeating: self.config.rescanInterval)
            timer.setEventHandler { [weak self] in self?.rescan() }
            timer.resume()
            self.rescanTimer = timer
            Log.write("watching \(self.folder)")
        }
    }

    // J11: the folder was removed from the monitored list (or went missing / conflicts
    // with an output folder). Stop the stream and the timer, forget the pending files;
    // files already inside the optimiser finish normally (it owns its own queue) - the
    // completion then finds a nil weak self and simply drops the bookkeeping.
    func stop() {
        // Strong capture (J13, audit B02): keep the watcher alive until ITS stream is
        // stopped, invalidated and released — the stream's context points at it.
        eventQueue.async {
            self.rescanTimer?.cancel()
            self.rescanTimer = nil
            self.stopStream()
            self.pending.removeAll()
            FolderWatcher.unregister(folder: self.folder)
            Log.write("no longer watching \(self.folder)")
        }
    }

    // MARK: - FSEvents (dmg-watch.swift pattern)

    private static let callback: FSEventStreamCallback = { _, contextInfo, count, eventPaths, eventFlags, _ in
        // J13 (audit B02): the stream's own watcher, from the context — never a path
        // lookup. Each watcher then keeps its queue discipline: events for paths it does
        // not own directly (deeper subfolders its recursive stream also reports) are
        // filtered out by processEvent's direct-children check.
        guard let contextInfo else { return }
        let watcher = Unmanaged<FolderWatcher>.fromOpaque(contextInfo).takeUnretainedValue()
        let paths = unsafeBitCast(eventPaths, to: NSArray.self) as! [String]
        for i in 0..<count {
            // Restart only after the whole batch, off the FSEvents callback stack (see
            // scheduleStreamRestart).
            if watcher.processEvent(path: paths[i], flags: Int(eventFlags[i])) {
                watcher.scheduleStreamRestart()
            }
        }
    }

    // One event from the stream; true = trouble flag seen (stream should be restarted).
    // Runs on eventQueue (the stream's own queue). Every method that reads or writes
    // pending/failures/stream/restart state asserts its queue (audit A05) — a violation
    // crashes the tests instead of racing silently.
    private func processEvent(path: String, flags: Int) -> Bool {
        dispatchPrecondition(condition: .onQueue(eventQueue))
        if flags & FolderWatcher.troubleFlags != 0 { return true }
        // J12 (audit A12): when the watcher sees a path GO AWAY — a Removed or Renamed
        // event whose path no longer exists — its failure record is dropped at once
        // instead of waiting for the next rescan's sweep. The existence check is the
        // whole point (r2): FSEvents coalesces flags per path, so a delete + re-create
        // (or a fresh file in a busy folder) can deliver Created|Removed together — an
        // event whose file EXISTS is an arrival, never a removal, or a brand-new
        // screenshot would be dropped until the next rescan.
        if flags & (Int(kFSEventStreamEventFlagItemRemoved) | Int(kFSEventStreamEventFlagItemRenamed)) != 0,
           !FileManager.default.fileExists(atPath: path) {
            failures.removeValue(forKey: path)
            return false
        }
        guard flags & FolderWatcher.appearedFlags != 0,
              flags & Int(kFSEventStreamEventFlagItemIsFile) != 0,
              (path as NSString).deletingLastPathComponent == folder,   // not subfolders
              path.lowercased().hasSuffix(".png"),
              !pending.contains(path),
              !failedUnchanged(path),
              isCandidate(path, logIgnored: true)
        else { return false }
        // J07: while paused, no new screenshot is touched. The pause window also keeps the
        // rescans off it after Resume, so this event is simply dropped (one line, once).
        if pause.isPaused {
            Log.write("ignored \(path): paused")
            return false
        }
        // J12 (audit A07): the SAME pause-window test the rescan uses — a file whose "date
        // added" falls inside a pause window (closed, or still open) is skipped even when
        // its FSEvents event is delivered only after the Resume (the ~0.5 s stream
        // latency; one line, once per event, unlike the rescan's silent skip).
        if let added = addedOn(path), pause.covers(added) {
            Log.write("ignored \(path): added during pause")
            return false
        }
        acceptPending(path)
        return false
    }

    // A candidate has passed every filter: queue it, tell the UI at once (its card appears
    // now, J03d round 2) and hand it over — straight to the optimiser when the file already
    // ends with its IEND chunk at this first check (screenshots appearing at once instead of
    // after another 0.5 s size poll), otherwise into the stability wait.
    private func acceptPending(_ path: String) {
        dispatchPrecondition(condition: .onQueue(eventQueue))
        pending.insert(path)
        notify(onAccepted, path)
        if let size = regularFileSize(path), size > 0, hasPNGEnding(path, size: size) {
            handOff(path)
        } else {
            waitUntilStable(path)
        }
    }

    // Stopping/invalidating/releasing the stream from inside its own event delivery would pull
    // the branch out from under FSEvents' iteration. Instead: finish the callback, then restart
    // once (per batch, even with several trouble flags) on the serial queue.
    private func scheduleStreamRestart() {
        dispatchPrecondition(condition: .onQueue(eventQueue))
        guard !restartScheduled else { return }
        restartScheduled = true
        eventQueue.async { [weak self] in
            guard let self else { return }
            self.restartScheduled = false
            Log.write("event stream trouble on \(self.folder); restarting stream and rescanning")
            self.stopStream()
            self.startStream()
            self.rescan()
        }
    }

    private func startStream() {
        dispatchPrecondition(condition: .onQueue(eventQueue))
        var context = FSEventStreamContext()
        // J13 (audit B02): this stream's owner. passUnretained — the watcher outlives the
        // stream by construction: start()'s and stop()'s blocks capture it strongly until
        // the stream is torn down on this very queue, and the WatchManager holds it while
        // it is registered.
        context.info = Unmanaged.passUnretained(self).toOpaque()
        let flags = kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes
            | kFSEventStreamCreateFlagNoDefer | kFSEventStreamCreateFlagWatchRoot   // RootChanged delivery
        guard let created = FSEventStreamCreate(
            nil, FolderWatcher.callback, &context, [folder] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.5, FSEventStreamCreateFlags(flags)
        ) else {
            Log.write("error \(folder): cannot create FSEvents stream")
            return
        }
        FSEventStreamSetDispatchQueue(created, eventQueue)
        guard FSEventStreamStart(created) else {
            Log.write("error \(folder): cannot start FSEvents stream")
            FSEventStreamInvalidate(created)
            FSEventStreamRelease(created)
            return
        }
        stream = created
    }

    private func stopStream() {
        dispatchPrecondition(condition: .onQueue(eventQueue))
        guard let old = stream else { return }
        FSEventStreamStop(old)
        FSEventStreamInvalidate(old)
        FSEventStreamSetDispatchQueue(old, nil)
        FSEventStreamRelease(old)
        stream = nil
    }

    // MARK: - candidates

    // .png, not hidden, a regular file, within the size window. Tagged files (every original
    // LitDoc has already processed, J02b) are skipped silently — logging them would echo every
    // optimisation back into the log. Vanished paths (the old name of a rename) stay silent too.
    private func isCandidate(_ path: String, logIgnored: Bool) -> Bool {
        func ignore(_ reason: String) -> Bool {
            if logIgnored { Log.write("ignored \(path): \(reason)") }
            return false
        }
        guard !((path as NSString).lastPathComponent.hasPrefix(".")) else { return ignore("hidden") }
        guard let size = regularFileSize(path) else { return false }
        guard size >= FolderWatcher.minBytes else { return ignore("too small (\(size) bytes)") }
        guard size <= FolderWatcher.maxBytes else { return ignore("too large (\(size) bytes)") }
        guard !PNGOptimizer.carriesMarker(path) else { return false }   // no echo noise
                                                                            // (J17: the old
                                                                            // com.lez.cloppy marker
                                                                            // counts too)
        return true
    }

    private func regularFileSize(_ path: String) -> Int? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              attributes[.type] as? FileAttributeType == .typeRegular else { return nil }
        return (attributes[.size] as? NSNumber)?.intValue
    }

    // A complete PNG ends with its IEND chunk; a half-written one does not.
    private func hasPNGEnding(_ path: String, size: Int) -> Bool {
        guard size >= FolderWatcher.pngTrailer.count,
              let handle = try? FileHandle(forReadingFrom: URL(fileURLWithPath: path))
        else { return false }
        defer { try? handle.close() }
        try? handle.seek(toOffset: UInt64(size - FolderWatcher.pngTrailer.count))
        let tail = (try? handle.read(upToCount: FolderWatcher.pngTrailer.count)) ?? nil
        return tail == FolderWatcher.pngTrailer
    }

    // Poll every 0.5 s (dmg-watch's wait-until-size-stable): hand over once the size is non-zero
    // and unchanged between two polls AND the file ends with the IEND chunk — a file still being
    // written can look size-stable between writes. Size-stable but IEND-less for 10 s → hand it
    // over anyway and let pngquant decide; 60 s overall → give up.
    private func waitUntilStable(_ path: String, lastSize: Int? = nil, stableSince: Date? = nil,
                                 startedAt: Date = Date()) {
        dispatchPrecondition(condition: .onQueue(eventQueue))
        eventQueue.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, self.pending.contains(path) else { return }
            guard let size = self.regularFileSize(path) else {
                self.pending.remove(path)   // gone (e.g. the old name of a rename)
                self.failures.removeValue(forKey: path)
                return
            }
            if size > 0, size == lastSize {
                if self.hasPNGEnding(path, size: size) {
                    self.handOff(path)
                } else if let since = stableSince, Date().timeIntervalSince(since) >= 10 {
                    self.handOff(path)
                } else {
                    self.waitUntilStable(path, lastSize: size, stableSince: stableSince ?? Date(),
                                         startedAt: startedAt)
                }
            } else if Date().timeIntervalSince(startedAt) < 60 {
                self.waitUntilStable(path, lastSize: size, stableSince: nil, startedAt: startedAt)
            } else {
                Log.write("gave up waiting on \(path): size never stabilised")
                self.pending.remove(path)
            }
        }
    }

    private func handOff(_ path: String) {
        dispatchPrecondition(condition: .onQueue(eventQueue))
        // J02b: folder mode writes an optimised COPY into --optimized-dir; the original stays
        // untouched in the watched folder (only the marker xattr is added, inside the optimiser).
        optimizer.optimise(path: path, mode: .folderCopy(to: settings.pngOutput)) { [weak self] outcome in
            guard let self else { return }
            self.eventQueue.async { self.finished(path, outcome: outcome) }
        }
    }

    // Optimiser done (any outcome); runs on eventQueue. Only now may the path be queued again.
    private func finished(_ path: String, outcome: PNGOptimizer.Outcome) {
        dispatchPrecondition(condition: .onQueue(eventQueue))
        pending.remove(path)
        switch outcome {
        case .optimised, .alreadyOptimal:
            failures.removeValue(forKey: path)
        case .failed:
            // Remember the failure so events/rescans skip this file until it changes; if it is
            // already gone, forget it instead. The cap then drops the oldest records first
            // (J12, audit A12).
            if let record = FailureRecord(path: path) { failures[path] = record }
            else { failures.removeValue(forKey: path) }
            enforceFailureCap()
        case .retry:
            // The source changed while the tools ran (logged by the optimiser): a fresh
            // wait-until-stable round; pending was removed above, so re-queue it. The card
            // stays running and goes back to the waiting stage (J03d round 2).
            pending.insert(path)
            notify(onRetry, path)
            waitUntilStable(path)
        }
    }

    // True when the file failed before and has not changed since (same size + mtime).
    private func failedUnchanged(_ path: String) -> Bool {
        dispatchPrecondition(condition: .onQueue(eventQueue))
        guard let record = failures[path] else { return false }
        guard let now = FailureRecord(path: path) else {
            failures.removeValue(forKey: path)   // gone: forget the failure
            return false
        }
        return now.size == record.size && now.modified == record.modified
    }

    // J12 (audit A12): a hard cap on the failure memory — when it is exceeded the OLDEST
    // records (by record time) drop first, so a folder that fails everything cannot grow
    // the memory without bound. 1000 by default; --debug-failure-cap lowers it in tests.
    private func enforceFailureCap() {
        dispatchPrecondition(condition: .onQueue(eventQueue))
        let cap = config.debugFailureCap ?? FolderWatcher.failureCapDefault
        while failures.count > cap {
            guard let oldest = failures.min(by: { $0.value.recordedAt < $1.value.recordedAt }) else { break }
            failures.removeValue(forKey: oldest.key)
        }
    }

    // J12 (audit A12): the failure count for `dump`/`settings dump`; hops on the watcher's
    // queue so the dictionary is never read while it can change (the dump runs on the main
    // thread, the failures only on eventQueue).
    var failureCount: Int {
        eventQueue.sync { failures.count }
    }

    // MARK: - safety rescan

    // Untagged candidates added to the folder in the last 10 minutes ("date added" resource
    // value, falling back to the creation date) that are not already pending. Catches files
    // whose FSEvents event never arrived. Files whose "date added" falls inside a pause
    // window are skipped, silently: they arrived while LitDoc was paused and stay untouched
    // after Resume too (J07) — logging would echo them on every rescan for 10 minutes.
    // J11: a folder added at runtime passes `since` — its rescans only ever pick up PNGs
    // that arrived AFTER the add, never the files that were already in it.
    private func rescan() {
        dispatchPrecondition(condition: .onQueue(eventQueue))
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder) else { return }
        // J12 (audit A12): prune failure records for paths that no longer exist — the
        // rescan is the periodic sweep (a failed screenshot the user deleted must not stay
        // in memory for the watcher's whole lifetime). Silent: it is bookkeeping, not an
        // event (and the deleted file's own error line is already in the log).
        if !failures.isEmpty {
            failures = failures.filter { FileManager.default.fileExists(atPath: $0.key) }
        }
        for name in names.sorted() {
            guard name.lowercased().hasSuffix(".png"), !name.hasPrefix(".") else { continue }
            let path = (folder as NSString).appendingPathComponent(name)
            guard !pending.contains(path), !failedUnchanged(path) else { continue }
            guard isCandidate(path, logIgnored: false), let added = addedOn(path),
                  Date().timeIntervalSince(added) <= FolderWatcher.recentWindow,
                  !(since.map { added < $0 } ?? false),   // J11: added before the folder was
                                                          // added to the list? never picked up
                  !pause.covers(added) else { continue }
            // J13 (audit B06): a rescan accepts NOTHING while paused — the CURRENT state,
            // not just the historical pause-window filter above. A file that arrived before
            // the Pause but was only discovered by a rescan during it stays untouched until
            // Resume; then the window filter decides (a pre-pause file is processed, one
            // added during the pause stays skipped forever). Silent like the window filter:
            // logging would repeat the line on every rescan while paused.
            if pause.isPaused { continue }
            Log.write("found by rescan \(path)")
            acceptPending(path)
        }
    }

    private func addedOn(_ path: String) -> Date? {
        let keys: Set<URLResourceKey> = [.addedToDirectoryDateKey, .creationDateKey]
        guard let values = try? URL(fileURLWithPath: path).resourceValues(forKeys: keys) else { return nil }
        return values.addedToDirectoryDate ?? values.creationDate
    }
}
