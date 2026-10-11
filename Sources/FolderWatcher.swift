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
    // screencapture mv-ing its hidden temp file to the final name). Our own in-place writes are
    // plain modifications and must not re-trigger anything.
    private static let appearedFlags = Int(kFSEventStreamEventFlagItemCreated)
        | Int(kFSEventStreamEventFlagItemRenamed)

    static let minBytes = 50_000        // Clop's minImageSizeKB / maxImageSizeMB filters
    static let maxBytes = 50_000_000
    private static let recentWindow: TimeInterval = 10 * 60   // rescan look-back

    // FSEventStreamCallback is a C function pointer and cannot capture context; the app has at
    // most one watcher, parked here for the callback to find.
    static var current: FolderWatcher?

    private let folder: String          // realpath'd (Config), like dmg-watch: FSEvents reports /private/…
    private let config: Config
    private let optimizer: PNGOptimizer
    private let eventQueue = DispatchQueue(label: "com.lez.cloppy.watcher")  // serial; owns everything below
    private var pending = Set<String>() // queued or being waited on or being optimised
    private var stream: FSEventStreamRef?
    private var rescanTimer: DispatchSourceTimer?

    init(folder: String, config: Config, optimizer: PNGOptimizer) {
        self.folder = folder
        self.config = config
        self.optimizer = optimizer
    }

    func start() {
        FolderWatcher.current = self
        if config.debugNoFSEvents {
            Log.write("fsevents disabled (--debug-no-fsevents); rescans every \(config.rescanInterval) s only")
        } else {
            startStream()
        }
        rescan()
        let timer = DispatchSource.makeTimerSource(queue: eventQueue)
        timer.schedule(deadline: .now() + config.rescanInterval, repeating: config.rescanInterval)
        timer.setEventHandler { [weak self] in self?.rescan() }
        timer.resume()
        rescanTimer = timer
        Log.write("watching \(folder)")
    }

    // MARK: - FSEvents (dmg-watch.swift pattern)

    private static let callback: FSEventStreamCallback = { _, _, count, eventPaths, eventFlags, _ in
        let paths = unsafeBitCast(eventPaths, to: NSArray.self) as! [String]
        guard let watcher = FolderWatcher.current else { return }
        for i in 0..<count {
            watcher.handleEvent(path: paths[i], flags: Int(eventFlags[i]))
        }
    }

    private func handleEvent(path: String, flags: Int) {
        if flags & FolderWatcher.troubleFlags != 0 {
            Log.write("event stream trouble on \(folder); restarting stream and rescanning")
            stopStream()
            startStream()
            rescan()
            return
        }
        guard flags & FolderWatcher.appearedFlags != 0,
              flags & Int(kFSEventStreamEventFlagItemIsFile) != 0,
              (path as NSString).deletingLastPathComponent == folder,   // not subfolders
              path.lowercased().hasSuffix(".png"),
              !pending.contains(path),
              isCandidate(path, logIgnored: true)
        else { return }
        pending.insert(path)
        waitUntilStable(path)
    }

    private func startStream() {
        var context = FSEventStreamContext()
        let flags = kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes
            | kFSEventStreamCreateFlagNoDefer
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
            return
        }
        stream = created
    }

    private func stopStream() {
        guard let current = stream else { return }
        FSEventStreamStop(current)
        FSEventStreamInvalidate(current)
        FSEventStreamSetDispatchQueue(current, nil)
        stream = nil
    }

    // MARK: - candidates

    // .png, not hidden, a regular file, within the size window, not tagged. Vanished paths (the
    // old name of a rename) stay silent; the rest get an "ignored" line for diagnosability.
    private func isCandidate(_ path: String, logIgnored: Bool) -> Bool {
        func ignore(_ reason: String) -> Bool {
            if logIgnored { Log.write("ignored \(path): \(reason)") }
            return false
        }
        guard !((path as NSString).lastPathComponent.hasPrefix(".")) else { return ignore("hidden") }
        guard let size = regularFileSize(path) else { return false }
        guard size >= FolderWatcher.minBytes else { return ignore("too small (\(size) bytes)") }
        guard size <= FolderWatcher.maxBytes else { return ignore("too large (\(size) bytes)") }
        guard !Xattr.has(PNGOptimizer.tag, path: path) else { return ignore("already optimised") }
        return true
    }

    private func regularFileSize(_ path: String) -> Int? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              attributes[.type] as? FileAttributeType == .typeRegular else { return nil }
        return (attributes[.size] as? NSNumber)?.intValue
    }

    // Poll every 0.5 s; hand over once the size is non-zero and unchanged between two polls
    // (dmg-watch's wait-until-size-stable). Give up after 60 s.
    private func waitUntilStable(_ path: String, lastSize: Int? = nil, startedAt: Date = Date()) {
        eventQueue.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, self.pending.contains(path) else { return }
            guard let size = self.regularFileSize(path) else {
                self.pending.remove(path)   // gone (e.g. the old name of a rename)
                return
            }
            if size > 0, size == lastSize {
                self.handOff(path)
            } else if Date().timeIntervalSince(startedAt) < 60 {
                self.waitUntilStable(path, lastSize: size, startedAt: startedAt)
            } else {
                Log.write("gave up waiting on \(path): size never stabilised")
                self.pending.remove(path)
            }
        }
    }

    private func handOff(_ path: String) {
        optimizer.optimise(path: path, mode: .inPlace) { [weak self] in
            guard let self else { return }
            // Only now may the path be queued again; until then every event/rescan skips it,
            // so a file is never optimised twice at once.
            self.eventQueue.async { self.pending.remove(path) }
        }
    }

    // MARK: - safety rescan

    // Untagged candidates added to the folder in the last 10 minutes ("date added" resource
    // value, falling back to the creation date) that are not already pending. Catches files
    // whose FSEvents event never arrived.
    private func rescan() {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder) else { return }
        for name in names.sorted() {
            guard name.lowercased().hasSuffix(".png"), !name.hasPrefix(".") else { continue }
            let path = (folder as NSString).appendingPathComponent(name)
            guard !pending.contains(path), isCandidate(path, logIgnored: false) else { continue }
            guard addedRecently(path) else { continue }
            Log.write("found by rescan \(path)")
            pending.insert(path)
            waitUntilStable(path)
        }
    }

    private func addedRecently(_ path: String) -> Bool {
        let keys: Set<URLResourceKey> = [.addedToDirectoryDateKey, .creationDateKey]
        guard let values = try? URL(fileURLWithPath: path).resourceValues(forKeys: keys) else { return false }
        let added = values.addedToDirectoryDate ?? values.creationDate ?? .distantPast
        return Date().timeIntervalSince(added) <= FolderWatcher.recentWindow
    }
}
