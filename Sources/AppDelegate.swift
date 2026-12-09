// App lifecycle: the startup log line, and clean shutdown on SIGTERM/SIGINT.
// The app itself is an accessory (no Dock icon); cards/panels/window arrive with later jobs.

import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let config: Config
    private let settings: Settings              // J11: the settings store (file or command line)
    private var watcherManager: WatchManager?
    private var optimizer: PNGOptimizer?
    private var pdfCompressor: PDFCompressor?   // J06: Clop's recipe on its own serial queue
    private var cards: ResultCards?
    private var menuBar: MenuBar?
    private var dropZone: DropZone?
    private var dragMonitor: DragMonitor?
    private var debugCommands: DebugCommands?
    private var settingsUI: SettingsUI?
    private var signalSources: [DispatchSourceSignal] = []  // kept alive, or their handlers never fire
    private var openSettingsObserver: NSObjectProtocol?     // J16: com.lez.litdoc.open-settings

    init(config: Config, settings: Settings) {
        self.config = config
        self.settings = settings
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Log.write("started LitDoc \(Config.version) pid=\(ProcessInfo.processInfo.processIdentifier)"
                  + " watch=\(settings.monitored.isEmpty ? "none" : settings.monitored.joined(separator: "|"))"
                  + " optimized=\(settings.pngOutput)"
                  + " settings=\(settings.modeDescription)"
                  + " cache=\(config.cacheDir)"
                  + " showInScreenshots=\(config.showInScreenshots)"
                  + " tools=\(config.toolsDir ?? "automatic")"
                  + " pasteboard=\(config.pasteboardName ?? "general")"
                  + " rescan=\(config.rescanInterval)s"
                  + " noFSEvents=\(config.debugNoFSEvents)"
                  + " debugCommands=\(config.debugCommands)"
                  + " slowTools=\(config.debugSlowTools)s"
                  + " dryOpen=\(config.debugDryOpen)"
                  + " dragPasteboard=\(config.dragPasteboardName ?? "drag")"
                  + " noDragMonitor=\(config.debugNoDragMonitor)")
        // J16 (§5.6 "Reaching LitDoc without the menu-bar icon"): a second copy started by
        // hand posts com.lez.litdoc.open-settings with its canonical cache dir; when that
        // is OURS, open the Settings window. ALWAYS installed (not debug-only — the
        // hand-launched copy posts it whether or not the running one takes debug commands)
        // and it only ever opens the Settings window. Registered FIRST, before anything
        // below: the debug observer's "debug commands enabled" line — which tests wait
        // for before posting anything — then guarantees this one is in place too.
        let cacheKey = Config.resolving(config.cacheDir)
        openSettingsObserver = DistributedNotificationCenter.default().addObserver(
            forName: SingleInstance.openSettingsNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let self, note.object as? String == cacheKey else { return }
            Log.write("settings opened (second launch)")
            self.settingsUI?.open()
        }
        let optimizer = PNGOptimizer(config: config)
        self.optimizer = optimizer
        // J06: the PDF compressor — its own serial queue, so a long gs run never holds up
        // screenshots or PNG drops (§5.3 step 7). The PDF output folder is read from the
        // Settings store when a file is processed, like the PNG output.
        let pdfCompressor = PDFCompressor(config: config, pdfOutput: { [weak self] in
            self?.settings.pdfOutput ?? self?.config.optimizedDir ?? ""
        })
        self.pdfCompressor = pdfCompressor
        // One card per result line; cards are main-thread only (PNGOptimizer.emit hops over).
        // J03d round 2: the watcher's accept callback creates the RUNNING card at once, the
        // optimiser's stage callbacks advance its ring, and the result line finalizes it.
        let cards = ResultCards(config: config)
        self.cards = cards
        optimizer.onResult = { [weak cards] event in cards?.show(event) }
        optimizer.onStage = { [weak cards] path, stage in cards?.setStage(path: path, stage: stage) }
        // J06 r2 (§5.6): the clipboard switch, read at the moment each result is ready.
        // (settings is a let the delegate outlives; capturing it, not self, keeps the
        // closures cycle-free.)
        let settings = self.settings
        let copyToClipboard = { settings.copyToClipboard }
        optimizer.clipboardEnabled = copyToClipboard
        pdfCompressor.clipboardEnabled = copyToClipboard
        pdfCompressor.onResult = { [weak cards] event in cards?.show(event) }
        pdfCompressor.onStage = { [weak cards] path, stage, pages in
            cards?.setCompressStage(path: path, stage: stage, pages: pages)
        }
        let menuBar = MenuBar(config: config)   // J07: status icon + pause/open-log/quit
        self.menuBar = menuBar
        // J11: the settings store drives the watchers now (Settings ⌘, changes them at
        // runtime); the pause item still gates every watcher: paused = accept nothing new
        // (in-flight files finish); files added during a pause stay skipped after Resume.
        let manager = WatchManager(config: config, settings: settings, optimizer: optimizer,
                                   pause: menuBar.pause, cards: cards)
        watcherManager = manager
        settings.onApplied = { [weak manager] in manager?.evaluate() }
        let settingsUI = SettingsUI(config: config, settings: settings, manager: manager,
                                    menuBar: menuBar)
        self.settingsUI = settingsUI
        menuBar.onSettings = { [weak settingsUI] in settingsUI?.open() }
        // J16: every real Pause/Resume transition — from the menu item, the window's own
        // switch or a debug command — refreshes the switch; the icon follows the same
        // PauseState the other way (one source of truth, both views).
        menuBar.onPauseChanged = { [weak settingsUI] in settingsUI?.pauseStateDidChange() }
        manager.start()
        // J05: the drop zone and its drag monitor. The monitor (the global NSEvent half)
        // always exists — its safety net timer runs even under --debug-no-drag-monitor —
        // but its global monitors are only installed in the normal app. Drops are NOT
        // gated on Pause (§5.5): a drop is a manual action, not automatic optimisation.
        let dropZone = DropZone(config: config, optimizer: optimizer,
                                pdfCompressor: pdfCompressor, cards: cards, settings: settings)
        self.dropZone = dropZone
        cards.dropZone = dropZone   // layoutStack keeps the zone above the top card
        let dragMonitor = DragMonitor(config: config, zone: dropZone)
        self.dragMonitor = dragMonitor
        dropZone.monitor = dragMonitor
        if config.debugCommands {
            PNGOptimizer.Pasteboard.debugVerifyMarker = true
            debugCommands = DebugCommands(cards: cards, menuBar: menuBar,
                                          dragMonitor: dragMonitor, dropZone: dropZone,
                                          settings: settingsUI, watchers: manager,
                                          reopen: { [weak self] in
                                              // J16: exactly the call AppKit makes when
                                              // the user opens the running LitDoc again.
                                              guard let self else { return }
                                              _ = self.applicationShouldHandleReopen(
                                                  NSApplication.shared,
                                                  hasVisibleWindows: NSApplication.shared.windows
                                                      .contains(where: { $0.isVisible }))
                                          })
        }
        if !config.debugNoDragMonitor {
            dragMonitor.start()
        }
    }

    // J16 (§5.6 "Reaching LitDoc without the menu-bar icon", requirement (a)): LaunchServices
    // sends this when the user opens the ALREADY-RUNNING LitDoc again — Spotlight, a
    // double-click in Finder, the Dock. The menu-bar icon may be hidden (notch, menu-bar
    // manager), so this is the way in: bring up the Settings window, with its Pause switch.
    // Returning true keeps AppKit's normal behaviour for a no-window accessory app (nothing
    // else to unhide); the window itself is opened by the same path the Settings… item uses.
    func applicationShouldHandleReopen(_ application: NSApplication,
                                       hasVisibleWindows flag: Bool) -> Bool {
        Log.write("settings opened (reopen)")
        settingsUI?.open()
        return true
    }

    // DispatchSource handlers, not a raw C signal handler: the handler runs as ordinary Swift
    // code on a queue, so it may log and call exit() safely.
    func installSignalHandlers() {
        for sig in [SIGTERM, SIGINT] {
            signal(sig, SIG_IGN)  // hand the signal over to the dispatch source
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler {
                Log.write("stopped (signal \(sig))")
                exit(0)
            }
            source.resume()
            signalSources.append(source)
        }
    }
}
