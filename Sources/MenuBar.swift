// Menu-bar icon + menu (PLAN.md §4 "MenuBar", job J07): an NSStatusItem with a small
// template SF Symbol and a menu with "Pause automatic optimisation" (toggles to "Resume
// automatic optimisation"; the icon changes while paused), "Open log" and "Quit Cloppy".
// Pausing gates the FolderWatcher only — files already running when Pause is pressed
// finish normally. Files that ARRIVE while paused stay untouched after Resume too: their
// "date added" falls inside a pause window remembered by PauseState (in memory), and the
// safety rescans skip them; a file added after a Resume is processed normally.
// DebugCommands drives the very same code paths with `menu` commands (tests/J07.sh).

import AppKit

// Thread-safe pause bookkeeping, shared by the menu bar (main thread) and the FolderWatcher
// (its serial event queue). Windows are kept in memory only: a restart forgets them, which
// is fine — the safety rescan only looks back 10 minutes anyway.
final class PauseState {
    private let lock = NSLock()
    private var openStart: Date?                         // nil = not paused
    private var windows: [(start: Date, end: Date)] = [] // completed pauses since launch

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
        return start
    }

    // Resumes if paused; returns the closed window, nil when it already was running.
    func end() -> (start: Date, end: Date)? {
        lock.lock(); defer { lock.unlock() }
        guard let start = openStart else { return nil }
        let finish = Date()
        windows.append((start, finish))
        openStart = nil
        return (start, finish)
    }

    // True when a file with this "date added" arrived while Cloppy was paused (inside any
    // pause window, including the one still open): it must never be picked up by a rescan,
    // even long after the Resume.
    func covers(_ date: Date) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if let start = openStart, date >= start { return true }
        return windows.contains { date >= $0.start && date < $0.end }
    }
}

// Owns the status item, the pause state and the Open-log/Quit actions.
final class MenuBar {
    static let activeIcon = "photo"          // template SF Symbols: legible small, light and dark
    static let pausedIcon = "pause.circle"

    private let config: Config
    private let statusItem: NSStatusItem     // retained here or the icon vanishes at once
    private let settingsItem: NSMenuItem     // J11: Settings… (Cmd-,), above Pause (PLAN §5.6)
    private let pauseItem: NSMenuItem
    private let openLogItem: NSMenuItem
    private let quitItem: NSMenuItem

    let pause = PauseState()                 // shared with the FolderWatcher (AppDelegate wires it)

    // J11: the Settings item's action — AppDelegate wires it to SettingsUI.open().
    var onSettings: (() -> Void)?

    init(config: Config) {
        self.config = config
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        settingsItem = NSMenuItem(title: "Settings…",
                                  action: #selector(openSettingsAction), keyEquivalent: ",")
        pauseItem = NSMenuItem(title: "Pause automatic optimisation",
                                action: #selector(togglePause), keyEquivalent: "")
        openLogItem = NSMenuItem(title: "Open log", action: #selector(openLogAction), keyEquivalent: "")
        quitItem = NSMenuItem(title: "Quit Cloppy", action: #selector(quitAction), keyEquivalent: "")
        for item in [settingsItem, pauseItem, openLogItem, quitItem] { item.target = self }

        let menu = NSMenu()
        menu.addItem(settingsItem)
        menu.addItem(pauseItem)
        menu.addItem(openLogItem)
        menu.addItem(.separator())
        menu.addItem(quitItem)
        statusItem.menu = menu
        statusItem.button?.toolTip = "Cloppy"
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
            }
        } else if pause.end() != nil {
            Log.write("resumed")
            refreshPausedAppearance()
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
        if let image = NSImage(systemSymbolName: iconName, accessibilityDescription: "Cloppy") {
            image.isTemplate = true   // adapts to light/dark menu bars
            statusItem.button?.image = image
        } else {
            statusItem.button?.title = "Cloppy"   // unreachable on this macOS; never icon-less
        }
    }
}
