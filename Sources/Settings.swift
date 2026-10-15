// The settings store and the monitored-folder lifecycle (PLAN.md §5.6, job J11).
//
// Settings — what the user configures in the Settings window:
//   - the monitored folders (a PNG-only watch list, order kept),
//   - the PNG output folder (screenshot copies AND dropped PNGs — it replaces the old
//     fixed --optimized-dir at the moment a file is processed, so a change applies from
//     the next file on),
//   - the PDF output folder (stored and shown; J06 uses it).
// Two modes:
//   - file (the installed app): one pretty-printed JSON file (default
//     ~/Library/Application Support/Cloppy/settings.json), written atomically (a hidden
//     temp file in the SAME folder, then rename). First start writes the defaults; an
//     unreadable/corrupt file is renamed to settings.json.corrupt-<UTC stamp>, the
//     defaults are used and written, and exactly one line is logged. The defaults are
//     built under --debug-default-root instead of the home folder when given, so a test's
//     first start never points at the real ~/Documents.
//   - command line (tests, --watch/--optimized-dir): the store is neither read nor
//     written — not even created; --watch is the monitored folder, --optimized-dir the
//     PNG output, --pdf-dir (or --optimized-dir) the PDF output. Every change is refused.
//
// WatchManager — keeps one FolderWatcher per monitored folder alive (see the note in
// FolderWatcher.swift for why one watcher per folder rather than one shared FSEvents
// stream): folders added at runtime only handle PNGs arriving AFTER the add (FSEvents
// since-now + a rescan floor), removed folders stop being watched (in-flight files finish
// normally), missing folders are logged once and re-checked every rescan interval, and a
// folder that equals an output folder is never watched (state "conflict").

import Foundation

struct SettingsValues: Codable {
    var version: Int
    var monitoredFolders: [String]
    var pngOutputFolder: String
    var pdfOutputFolder: String
    // nil = the key is not in the file yet → ON (§5.6, J06 r2); the next write of the
    // store persists the resolved value, so the key appears then.
    var copyToClipboard: Bool?
}

final class Settings {
    enum Mode: String {
        case file
        case commandLine = "commandline"
    }

    static let currentVersion = 1
    static let corruptStampFormatter: DateFormatter = {
        // "20261014T081502Z" — UTC, one physical line, no colons (kept out of file names)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter
    }()

    private let lock = NSLock()          // guards values/lastError; never held across logs
    private let config: Config
    let mode: Mode
    let file: String?                    // the store's path (file mode); nil in command-line mode
    private var values: SettingsValues
    private var storedError: String?     // the last refusal, shown in the window and `settings dump`

    // Called on the main thread after every APPLIED change (the WatchManager re-evaluates
    // its watchers). Mutations happen on the main thread only (window buttons, debug
    // channel, the load below running before app.run).
    var onApplied: (() -> Void)?

    // MARK: - loading

    init(config: Config) {
        self.config = config
        if config.settingsFromCommandLine {
            // Command-line overrides (tests, PLAN §5.6): the file is not touched at all.
            // J06 r2: the clipboard switch is on unless --no-clipboard says otherwise.
            mode = .commandLine
            file = nil
            values = SettingsValues(
                version: Settings.currentVersion,
                monitoredFolders: config.watch.map { [$0] } ?? [],
                pngOutputFolder: config.optimizedDir,
                pdfOutputFolder: config.pdfDir ?? config.optimizedDir,
                copyToClipboard: !config.noClipboard
            )
            storedError = nil
            return
        }
        mode = .file
        file = config.settingsFile
        let defaults = Settings.defaults(root: config.debugDefaultRoot ?? NSHomeDirectory())
        let fm = FileManager.default
        if !fm.fileExists(atPath: config.settingsFile) {
            values = defaults
            if write(values) {
                Log.write("settings: created \(config.settingsFile) with defaults")
            } else {
                Log.write("settings: cannot create \(config.settingsFile); using defaults")
            }
            storedError = nil
            return
        }
        if let data = try? Data(contentsOf: URL(fileURLWithPath: config.settingsFile)),
           let loaded = Settings.decode(data, fillingFrom: defaults) {
            values = loaded
            Log.write("settings: loaded \(config.settingsFile)")
            storedError = nil
            return
        }
        // Unreadable or corrupt: rename it out of the way, use and write the defaults —
        // one line for the whole event (rename + recreate), so the log stays grep-able.
        let moved = config.settingsFile + ".corrupt-" + Settings.corruptStampFormatter.string(from: Date())
        var renamed = true
        do { try fm.moveItem(atPath: config.settingsFile, toPath: moved) }
        catch { renamed = false }
        values = defaults
        let written = write(values)
        if renamed && written {
            Log.write("settings: \(config.settingsFile) unreadable; renamed to \(moved) and recreated with defaults")
        } else if renamed {
            Log.write("settings: \(config.settingsFile) unreadable; renamed to \(moved) but cannot write defaults")
        } else {
            Log.write("settings: \(config.settingsFile) unreadable and cannot be renamed; using defaults")
        }
        storedError = nil
    }

    // The defaults (PLAN §5.6): one monitored folder, both outputs in CloppyBk. <root> is
    // the home folder, or --debug-default-root in tests.
    static func defaults(root: String) -> SettingsValues {
        let base = URL(fileURLWithPath: (root as NSString).expandingTildeInPath).standardizedFileURL
        return SettingsValues(
            version: Settings.currentVersion,
            monitoredFolders: [base.appendingPathComponent("Documents/ScreenShots").path],
            pngOutputFolder: base.appendingPathComponent("Documents/CloppyBk").path,
            pdfOutputFolder: base.appendingPathComponent("Documents/CloppyBk").path,
            copyToClipboard: true   // §5.6: on by default (user, 2026-10-14)
        )
    }

    // nil when the data is not decodable JSON with the expected shape (or a future
    // version); missing keys are filled from the defaults — a hand-edit that dropped one
    // folder field should not throw the user's settings away.
    private static func decode(_ data: Data, fillingFrom defaults: SettingsValues) -> SettingsValues? {
        struct FileDTO: Codable {
            var version: Int?
            var monitoredFolders: [String]?
            var pngOutputFolder: String?
            var pdfOutputFolder: String?
            var copyToClipboard: Bool?   // absent → on (§5.6)
        }
        guard let dto = try? JSONDecoder().decode(FileDTO.self, from: data) else { return nil }
        if let version = dto.version, version > Settings.currentVersion { return nil }
        return SettingsValues(
            version: Settings.currentVersion,
            monitoredFolders: dto.monitoredFolders ?? defaults.monitoredFolders,
            pngOutputFolder: dto.pngOutputFolder ?? defaults.pngOutputFolder,
            pdfOutputFolder: dto.pdfOutputFolder ?? defaults.pdfOutputFolder,
            copyToClipboard: dto.copyToClipboard   // nil kept: the file gains the key on
                                                   // its next write, not by a rewrite now
        )
    }

    // Read-only peek for --print-config: the values the app would run with, nothing
    // created, nothing logged (an existing file is read; anything else falls back to the
    // defaults under the real home folder unless --debug-default-root says otherwise).
    static func peek(config: Config)
        -> (mode: String, file: String, monitored: [String], png: String, pdf: String) {
        if config.settingsFromCommandLine {
            return ("commandline", "none",
                    config.watch.map { [$0] } ?? [],
                    config.optimizedDir, config.pdfDir ?? config.optimizedDir)
        }
        let defaults = Settings.defaults(root: config.debugDefaultRoot ?? NSHomeDirectory())
        if let data = try? Data(contentsOf: URL(fileURLWithPath: config.settingsFile)),
           let loaded = Settings.decode(data, fillingFrom: defaults) {
            return ("file", config.settingsFile,
                    loaded.monitoredFolders, loaded.pngOutputFolder, loaded.pdfOutputFolder)
        }
        return ("file", config.settingsFile,
                defaults.monitoredFolders, defaults.pngOutputFolder, defaults.pdfOutputFolder)
    }

    // MARK: - reading (any thread; the watcher queues and the drop zone read the PNG
    // output at the moment a file is processed)

    var pngOutput: String {
        lock.lock(); defer { lock.unlock() }
        return values.pngOutputFolder
    }

    var pdfOutput: String {
        lock.lock(); defer { lock.unlock() }
        return values.pdfOutputFolder
    }

    var monitored: [String] {
        lock.lock(); defer { lock.unlock() }
        return values.monitoredFolders
    }

    // The clipboard switch (§5.6/§5.7, J06 r2), read at the moment a result is ready —
    // so a change applies from the next result on. A store without the key means ON.
    var copyToClipboard: Bool {
        lock.lock(); defer { lock.unlock() }
        return values.copyToClipboard ?? true
    }

    var lastError: String? {
        lock.lock(); defer { lock.unlock() }
        return storedError
    }

    var modeDescription: String { mode == .file ? (file ?? "?") : "command-line" }

    /// True when <folder> canonicalises to the same folder as the PNG or the PDF output —
    /// such a monitored folder is never watched (§5.6 rule), whether it came from the file
    /// or (refused at the door) from the window.
    func conflictsWithOutput(_ folder: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        let candidate = Config.resolving(folder)
        return Config.resolving(values.pngOutputFolder) == candidate
            || Config.resolving(values.pdfOutputFolder) == candidate
    }

    // MARK: - changing (main thread)

    enum ChangeResult {
        case applied
        case refused(String)
    }

    @discardableResult
    func addMonitoredFolder(_ raw: String) -> ChangeResult {
        let path = Settings.expand(raw)
        var reason: String?
        lock.lock()
        if mode == .commandLine { reason = "the folders are set by the command line" }
        else if path.isEmpty { reason = "the folder path is empty" }
        else if values.monitoredFolders.contains(where: { Config.resolving($0) == Config.resolving(path) }) {
            reason = "that folder is already monitored"
        } else if Config.resolving(values.pngOutputFolder) == Config.resolving(path)
            || Config.resolving(values.pdfOutputFolder) == Config.resolving(path) {
            reason = "that folder is an output folder"
        }
        guard reason == nil else {
            lock.unlock()
            return refuse(reason!)
        }
        values.monitoredFolders.append(path)
        let saved = writeLocked()
        if !saved { values.monitoredFolders.removeLast() }   // nothing changed after all
        lock.unlock()
        if !saved { return refuse("cannot write \(file!)") }
        Log.write("settings: added monitored folder \(path)")
        clearError()
        onApplied?()
        return .applied
    }

    @discardableResult
    func removeMonitoredFolder(_ raw: String) -> ChangeResult {
        let target = Config.resolving(Settings.expand(raw))
        var reason: String?
        var removed: String?
        lock.lock()
        if mode == .commandLine { reason = "the folders are set by the command line" }
        else if let index = values.monitoredFolders.firstIndex(where: {
            Config.resolving($0) == target
        }) {
            removed = values.monitoredFolders.remove(at: index)
        } else {
            reason = "that folder is not monitored"
        }
        guard reason == nil, let removed else {
            lock.unlock()
            return refuse(reason!)
        }
        let saved = writeLocked()
        if !saved { values.monitoredFolders.insert(removed, at: values.monitoredFolders.count) }
        lock.unlock()
        if !saved { return refuse("cannot write \(file!)") }
        Log.write("settings: removed monitored folder \(removed)")
        clearError()
        onApplied?()
        return .applied
    }

    @discardableResult
    func setPngOutput(_ raw: String) -> ChangeResult { setOutput(raw, png: true) }

    @discardableResult
    func setPdfOutput(_ raw: String) -> ChangeResult { setOutput(raw, png: false) }

    // The clipboard switch (§5.6): saved at once; the log line `settings: copy to clipboard
    // on|off` is what both the checkbox and `settings clipboard on|off` produce.
    @discardableResult
    func setCopyToClipboard(_ on: Bool) -> ChangeResult {
        var reason: String?
        lock.lock()
        if mode == .commandLine { reason = "the switch is set by the command line" }
        guard reason == nil else {
            lock.unlock()
            return refuse(reason!)
        }
        let old = values.copyToClipboard
        values.copyToClipboard = on
        let saved = writeLocked()
        if !saved { values.copyToClipboard = old }
        lock.unlock()
        if !saved { return refuse("cannot write \(file!)") }
        Log.write("settings: copy to clipboard \(on ? "on" : "off")")
        clearError()
        onApplied?()
        return .applied
    }

    private func setOutput(_ raw: String, png: Bool) -> ChangeResult {
        let path = Settings.expand(raw)
        let what = png ? "PNG output" : "PDF output"
        var reason: String?
        lock.lock()
        if mode == .commandLine { reason = "the folders are set by the command line" }
        else if path.isEmpty { reason = "the folder path is empty" }
        else if values.monitoredFolders.contains(where: { Config.resolving($0) == Config.resolving(path) }) {
            reason = "that folder is monitored — pick another output folder"
        }
        guard reason == nil else {
            lock.unlock()
            return refuse(reason!)
        }
        let old = png ? values.pngOutputFolder : values.pdfOutputFolder
        if png { values.pngOutputFolder = path } else { values.pdfOutputFolder = path }
        let saved = writeLocked()
        if !saved {
            if png { values.pngOutputFolder = old } else { values.pdfOutputFolder = old }
        }
        lock.unlock()
        if !saved { return refuse("cannot write \(file!)") }
        Log.write("settings: \(what) \(path)")
        clearError()
        onApplied?()
        return .applied
    }

    // The refusal path: remember the reason (window + `settings dump`), log one line.
    private func refuse(_ reason: String) -> ChangeResult {
        lock.lock()
        storedError = reason
        lock.unlock()
        Log.write("settings refused: \(reason)")
        return .refused(reason)
    }

    private func clearError() {
        lock.lock()
        storedError = nil
        lock.unlock()
    }

    // MARK: - persistence (atomic: hidden temp file in the SAME folder, then rename)

    private func write(_ values: SettingsValues) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return writeLocked()
    }

    /// Caller holds `lock` (or is init, which owns everything exclusively). Writes the
    /// RESOLVED clipboard switch (a file without the key gains it on its next write).
    private func writeLocked() -> Bool {
        guard let file else { return false }
        var writing = values
        writing.copyToClipboard = writing.copyToClipboard ?? true
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
                                                                          // stable, diff-friendly
        guard let data = try? encoder.encode(values) else { return false }
        let fm = FileManager.default
        let dir = (file as NSString).deletingLastPathComponent
        do { try fm.createDirectory(atPath: dir, withIntermediateDirectories: true) }
        catch {
            Log.write("settings: cannot create \(dir): \(error)")
            return false
        }
        let tmp = (dir as NSString).appendingPathComponent(".settings.json.tmp-\(UUID().uuidString)")
        if let reason = PNGOptimizer.writeNewFile(at: tmp, data: data, mode: 0o644) {
            Log.write("settings: cannot write \(tmp): \(reason)")
            return false
        }
        if rename(tmp, file) != 0 {
            let reason = String(cString: strerror(errno))   // captured before the cleanup unlink
            unlink(tmp)
            Log.write("settings: cannot write \(file): \(reason)")
            return false
        }
        return true
    }

    // "~" and relative paths become absolute (no symlink resolution — that is
    // Config.resolving's job, and only for comparisons).
    static func expand(_ path: String) -> String {
        let tilde = (path as NSString).expandingTildeInPath
        return URL(fileURLWithPath: tilde).standardizedFileURL.path
    }
}

// MARK: - the live watchers

/// One FolderWatcher per monitored folder, kept in sync with Settings. Main thread only
/// (settings changes, the debug channel and the re-check timer all arrive there); the
/// watchers themselves do their work on their own serial queues, exactly as before J11.
///
/// Why one watcher (one FSEvents stream, one rescan timer) per folder instead of a single
/// stream with several paths: a stream cannot watch a folder that does not exist, and the
/// J11 lifecycle is per folder — added (FSEvents since-now + a rescan floor at the add
/// time), removed (stop the stream; in-flight files finish normally in the optimiser),
/// missing (no stream at all, re-checked every rescan interval, `watching <folder>` when
/// it reappears). A per-folder watcher models each of those directly, and the existing,
/// audited FolderWatcher code (A05 queue discipline, stability wait, failure memory)
/// carries over unchanged. The user configures a handful of folders, so a few lightweight
/// streams cost nothing.
final class WatchManager {
    private let config: Config
    private let settings: Settings
    private let optimizer: PNGOptimizer
    private let pause: PauseState
    private weak var cards: ResultCards?
    private var watchers: [String: FolderWatcher] = [:]   // canonical folder → watcher
    private var states: [String: String] = [:]            // STORE spelling → state (dump/window)
    private var initialFolders: Set<String> = []          // canonical, monitored
                                                          // CONTINUOUSLY since launch:
                                                          // 10-min rescan lookback applies
    private var knownFolders: Set<String> = []            // canonical, in the monitored list
                                                          // at the LAST evaluate — entries/
                                                          // exits are detected against it
    private var addedAt: [String: Date] = [:]             // canonical → the time it LAST
                                                          // entered the list at runtime; their
                                                          // rescans ignore files that were
                                                          // already in the folder then
    private var timer: DispatchSourceTimer?

    /// Main thread; the Settings window refreshes its rows.
    var onStatesChanged: (() -> Void)?

    init(config: Config, settings: Settings, optimizer: PNGOptimizer, pause: PauseState,
         cards: ResultCards) {
        self.config = config
        self.settings = settings
        self.optimizer = optimizer
        self.pause = pause
        self.cards = cards
    }

    func start() {
        initialFolders = Set(settings.monitored.map { Config.resolving($0) })
        knownFolders = initialFolders
        evaluate()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + config.rescanInterval, repeating: config.rescanInterval)
        timer.setEventHandler { [weak self] in self?.evaluate() }   // missing-folder re-check
        timer.resume()
        self.timer = timer
    }

    /// The per-folder state for the window and `settings dump`: "watching", "missing" or
    /// "conflict" ("" when unknown — a folder nobody evaluated yet).
    func state(of folder: String) -> String { states[folder] ?? "" }

    /// J12 (audit A12): the per-watcher failure counts for `dump` and `settings dump` —
    /// "failures=[<canonical folder>=<n> …]" (empty brackets with no live watcher).
    func failuresLine() -> String {
        let counts = watchers.keys.sorted().map { "\($0)=\(watchers[$0]?.failureCount ?? 0)" }
        return "failures=[\(counts.joined(separator: " "))]"
    }

    /// Brings the live watchers in line with the store. Also the missing-folder
    /// re-check: a missing folder is logged ONCE per disappearance, and watched again
    /// (with `watching <folder>`) once it exists — PNGs arriving after that are handled.
    func evaluate() {
        let monitored = settings.monitored
        let canonical = monitored.map { Config.resolving($0) }
        let live = Set(canonical)

        // Membership transitions against the LAST evaluate (the dictionaries are not
        // mutated while iterated — keys are collected first):
        // - a folder that LEFT the monitored list loses its watcher (in-flight files
        //   finish normally — the optimiser runs on its own queue) AND its add time;
        // - a folder that (RE-)ENTERED the list at runtime records a FRESH add time —
        //   a re-add must not inherit the first add time, or the rescan would pick up
        //   PNGs that arrived while the folder was not monitored (§5.6, S13).
        let gone = knownFolders.subtracting(live)
        for folder in gone {
            watchers.removeValue(forKey: folder)?.stop()
            addedAt.removeValue(forKey: folder)
            // … and it leaves initialFolders too: the launch lookback is only for folders
            // monitored CONTINUOUSLY since launch. A launch folder that is removed and
            // added back must get a fresh add time like any other re-add, or the rescan's
            // 10-minute lookback picks up PNGs from the un-monitored gap (J11 round 3,
            // S14 — for the live app that folder is ~/Documents/ScreenShots).
            initialFolders.remove(folder)
        }
        for folder in live where !knownFolders.contains(folder) && !initialFolders.contains(folder) {
            addedAt[folder] = Date()
        }
        knownFolders = live

        var newStates: [String: String] = [:]
        for (path, canon) in zip(monitored, canonical) {
            if settings.conflictsWithOutput(path) {
                if let watcher = watchers.removeValue(forKey: canon) { watcher.stop() }
                if states[path] != "conflict" {
                    Log.write("settings: monitored folder \(path) conflicts with an output folder; not watched")
                }
                newStates[path] = "conflict"
                continue
            }
            var isDirectory: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: canon, isDirectory: &isDirectory)
                && isDirectory.boolValue
            if exists {
                if watchers[canon] == nil {
                    // A folder added at runtime only handles PNGs arriving AFTER the add
                    // (addedAt was recorded when it entered the list, above): FSEvents
                    // starts since-now and the rescan ignores older "date added". Folders
                    // monitored CONTINUOUSLY since launch keep the 10-minute lookback
                    // (J02's safety rescan for events missed before the app started).
                    let watcher = FolderWatcher(folder: canon, config: config, optimizer: optimizer,
                                                pause: pause, settings: settings,
                                                since: addedAt[canon])
                    watcher.onAccepted = { [weak cards] path in cards?.showRunning(path: path) }
                    watcher.onRetry = { [weak cards] path in cards?.retryRunning(path: path) }
                    watchers[canon] = watcher
                    watcher.start()   // logs "watching <folder>"
                }
                newStates[path] = "watching"
            } else {
                if let watcher = watchers.removeValue(forKey: canon) { watcher.stop() }
                if states[path] != "missing" {
                    Log.write("cannot watch \(path): missing")
                }
                newStates[path] = "missing"
            }
        }
        states = newStates
        onStatesChanged?()
    }
}
