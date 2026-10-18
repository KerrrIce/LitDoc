// Menu-bar icon + menu (PLAN.md §4 "MenuBar", job J07): an NSStatusItem with a small
// template SF Symbol and a menu with "Pause automatic optimisation" (toggles to "Resume
// automatic optimisation"; the icon changes while paused), "Open log" and "Quit LitDoc".
// Pausing gates the FolderWatcher only — files already running when Pause is pressed
// finish normally. Files that ARRIVE while paused stay untouched after Resume too: their
// "date added" falls inside a pause window remembered by PauseState, and BOTH the safety
// rescans and a delayed FSEvents event (one delivered only after the Resume, J12 audit
// A07) skip them; a file added after a Resume is processed normally. The state lives in
// <cache>/pause.json and survives a restart (J12).
// DebugCommands drives the very same code paths with `menu` commands (tests/J07.sh).

import AppKit

// Thread-safe pause bookkeeping, shared by the menu bar (main thread) and the FolderWatcher
// (its serial event queue). J12 (audit A07): the state survives a restart — stored in
// <cache>/pause.json, written atomically on every Pause/Resume: whether LitDoc is paused
// plus the pause windows that ended within the last 10 minutes (the rescan's look-back;
// older ones are pruned — they can never match a file the rescan still considers). On
// start the file is loaded: a paused LitDoc comes back paused (the menu item and the icon
// show it, nothing new is touched) and the open window continues; the loaded windows keep
// the startup rescan off files that arrived during them. A missing file means "not
// paused"; an unreadable one means the same, with the reason inside the one restored line.
final class PauseState {
    static let windowKeep: TimeInterval = 10 * 60   // the rescan's look-back (FolderWatcher)

    private let lock = NSLock()
    private var openStart: Date?                         // nil = not paused
    private var windows: [(start: Date, end: Date)] = [] // completed pauses (recent ones)
    private let file: String?                            // <cache>/pause.json; nil = don't persist

    init(file: String? = nil) {
        self.file = file
    }

    // The JSON in pause.json: the paused flag, the open window's start (nil = running)
    // and the kept (already pruned) closed windows. ISO-8601 dates, second precision —
    // plenty for 10-minute windows.
    private struct Snapshot: Codable {
        struct Window: Codable { var start: Date; var end: Date }
        var paused: Bool
        var openStart: Date?
        var windows: [Window]
    }

    var isPaused: Bool {
        lock.lock(); defer { lock.unlock() }
        return openStart != nil
    }

    // Pauses if not already paused; returns the pause start, nil when it already was.
    func begin() -> Date? {
        lock.lock(); defer { lock.unlock() }
        guard openStart == nil else { return nil }
        let start = Date()
        openStart = start
        persistLocked()
        return start
    }

    // Resumes if paused; returns the closed window, nil when it already was running.
    func end() -> (start: Date, end: Date)? {
        lock.lock(); defer { lock.unlock() }
        guard let start = openStart else { return nil }
        let finish = Date()
        windows.append((start, finish))
        openStart = nil
        persistLocked()
        return (start, finish)
    }

    // True when a file with this "date added" arrived while LitDoc was paused (inside any
    // pause window, including the one still open): it must never be picked up by a rescan,
    // even long after the Resume.
    func covers(_ date: Date) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if let start = openStart, date >= start { return true }
        return windows.contains { date >= $0.start && date < $0.end }
    }

    // MARK: - persistence (J12, audit A07)

    // Loads <cache>/pause.json (call once, at start, before any watcher runs). Missing
    // file: not paused, no windows. Unreadable/undecodable: the same, with the reason in
    // the restored line — pause.json is a cache, never a reason not to start. The restored
    // windows are pruned against NOW (the app may have been down for a while), and a
    // paused flag without an openStart falls back to "paused since the load" — the file
    // is ours, so that cannot normally happen.
    func restore() {
        lock.lock(); defer { lock.unlock() }
        guard let file else { return }
        var snapshot: Snapshot?
        var unreadable = false
        if let data = try? Data(contentsOf: URL(fileURLWithPath: file)) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            if let decoded = try? decoder.decode(Snapshot.self, from: data) { snapshot = decoded }
            else { unreadable = true }
        }
        openStart = nil
        windows = (snapshot?.windows ?? []).map { (start: $0.start, end: $0.end) }
        if let snapshot, snapshot.paused { openStart = snapshot.openStart ?? Date() }
        pruneWindowsLocked()
        let state = openStart != nil ? "paused" : "running"
        let reason = unreadable ? "; \(file) unreadable" : ""
        Log.write("pause state restored (\(state), \(windows.count) windows\(reason))")
    }

    // Caller holds `lock`. Prunes closed windows that ended more than 10 minutes ago —
    // files added during them are older than the rescan's look-back and can never match.
    private func pruneWindowsLocked() {
        let cutoff = Date().addingTimeInterval(-PauseState.windowKeep)
        windows.removeAll { $0.end < cutoff }
    }

    // Caller holds `lock`. Atomic like the settings store: a hidden temp file in the SAME
    // folder, then rename. A write failure logs one line and changes nothing — the pause
    // still works in memory, it just will not survive this particular restart. J14 (audit
    // C05): each failure reports its OWN errno, captured before the cleanup unlink.
    private func persistLocked() {
        pruneWindowsLocked()
        guard let file else { return }
        let snapshot = Snapshot(paused: openStart != nil, openStart: openStart,
                                windows: windows.map { .init(start: $0.start, end: $0.end) })
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(snapshot) else { return }
        let dir = (file as NSString).deletingLastPathComponent
        let tmp = (dir as NSString).appendingPathComponent(".pause.json.tmp-\(UUID().uuidString)")
        if let reason = PNGOptimizer.writeNewFile(at: tmp, data: data, mode: 0o644) {
            Log.write("error cannot write \(file): \(reason)")
        } else if rename(tmp, file) != 0 {
            let reason = String(cString: strerror(errno))   // captured before the cleanup unlink
            unlink(tmp)
            Log.write("error cannot write \(file): \(reason)")
        }
    }
}

// Owns the status item, the pause state and the Open-log/Quit actions.
final class MenuBar {
    static let activeIcon = "leaf.fill"      // template SF Symbol (J17, PLAN §0): the icon's
                                              // leaf, legible small, light and dark
    static let pausedIcon = "pause.circle"

    private let config: Config
    private let statusItem: NSStatusItem     // retained here or the icon vanishes at once
    private let settingsItem: NSMenuItem     // J11: Settings… (Cmd-,), above Pause (PLAN §5.6)
    private let pauseItem: NSMenuItem
    private let openLogItem: NSMenuItem
    private let quitItem: NSMenuItem

    let pause: PauseState                     // shared with the FolderWatcher (AppDelegate
                                             // wires it); restored from <cache>/pause.json

    // J11: the Settings item's action — AppDelegate wires it to SettingsUI.open().
    var onSettings: (() -> Void)?

    // J16 (§5.6): fired on every real Pause/Resume transition (whichever side caused it —
    // the menu item, the Settings window's switch or a debug command; they all run
    // setPaused). AppDelegate wires it to the Settings window so its switch follows, and
    // the icon follows the other way: one PauseState, two views of it.
    var onPauseChanged: (() -> Void)?

    init(config: Config) {
        self.config = config
        pause = PauseState(file: (config.cacheDir as NSString).appendingPathComponent("pause.json"))
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        settingsItem = NSMenuItem(title: "Settings…",
                                  action: #selector(openSettingsAction), keyEquivalent: ",")
        pauseItem = NSMenuItem(title: "Pause automatic optimisation",
                                action: #selector(togglePause), keyEquivalent: "")
        openLogItem = NSMenuItem(title: "Open log", action: #selector(openLogAction), keyEquivalent: "")
        quitItem = NSMenuItem(title: "Quit LitDoc", action: #selector(quitAction), keyEquivalent: "")
        for item in [settingsItem, pauseItem, openLogItem, quitItem] { item.target = self }

        let menu = NSMenu()
        menu.addItem(settingsItem)
        menu.addItem(pauseItem)
        menu.addItem(openLogItem)
        menu.addItem(.separator())
        menu.addItem(quitItem)
        statusItem.menu = menu
        statusItem.button?.toolTip = "LitDoc"
        // J12 (audit A07): restore the persisted pause state BEFORE the watchers start (the
        // AppDelegate wires them after this init) — a paused LitDoc comes back paused, with
        // the open window and the kept closed windows of the last 10 minutes. The item's
        // title follows (refreshPausedAppearance logs nothing — only transitions do).
        pause.restore()
        refreshPausedAppearance()
        applyIcon()
    }

    // MARK: - actions (menu items and debug commands share these)

    @objc private func openSettingsAction() { openSettings() }

    // The Settings… item and the `menu settings` debug command share this.
    func openSettings() { onSettings?() }

    @objc private func togglePause() { setPaused(!pause.isPaused) }

    // Only real state transitions log ("paused"/"resumed") and flip the appearance; a
    // repeated pause/resume (debug command) is a no-op.
    func setPaused(_ paused: Bool) {
        if paused {
            if pause.begin() != nil {
                Log.write("paused")
                refreshPausedAppearance()
                onPauseChanged?()
            }
        } else if pause.end() != nil {
            Log.write("resumed")
            refreshPausedAppearance()
            onPauseChanged?()
        }
    }

    private func refreshPausedAppearance() {
        pauseItem.title = pause.isPaused ? "Resume automatic optimisation"
                                         : "Pause automatic optimisation"
        applyIcon()
    }

    @objc private func openLogAction() { openLog() }

    // Opens the log with its default app; with --debug-dry-open it only logs the open
    // (tests; same convention as the card clicks in ResultCards).
    func openLog() {
        if config.debugDryOpen {
            Log.write("open \(config.logFile)")
        } else {
            Log.write("open \(config.logFile) with default app")
            NSWorkspace.shared.open(URL(fileURLWithPath: config.logFile))
        }
    }

    @objc private func quitAction() { quit() }

    // "Quit stays quit": exit 0, which the LaunchAgent's KeepAlive {SuccessfulExit: false}
    // does not restart (a crash, exit != 0, is).
    func quit() {
        Log.write("stopped (quit)")
        exit(0)
    }

    // MARK: - debug channel (DebugCommands hands `menu …` over)

    func handle(_ command: String) {
        switch command {
        case "menu": dump()
        case "menu settings": openSettings()
        case "menu pause": setPaused(true)
        case "menu resume": setPaused(false)
        case "menu open-log": openLog()
        case "menu quit": quit()
        default: Log.write("debug: unknown command: \(command)")
        }
    }

    // The items with their titles/states plus the icon name (tests/J07.sh M1 parses this).
    private func dump() {
        Log.write("menu icon=\(iconName) paused=\(pause.isPaused ? "yes" : "no")")
        for (index, item) in [settingsItem, pauseItem, openLogItem, quitItem].enumerated() {
            Log.write("menu item \(index) title=\"\(item.title)\" enabled=\(item.isEnabled ? 1 : 0)")
        }
    }

    // MARK: - icon

    private var iconName: String { pause.isPaused ? MenuBar.pausedIcon : MenuBar.activeIcon }

    private func applyIcon() {
        if let image = NSImage(systemSymbolName: iconName, accessibilityDescription: "LitDoc") {
            image.isTemplate = true   // adapts to light/dark menu bars
            statusItem.button?.image = image
        } else {
            statusItem.button?.title = "LitDoc"   // unreachable on this macOS; never icon-less
        }
    }
}
