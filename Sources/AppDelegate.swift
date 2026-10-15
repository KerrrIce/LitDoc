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

    init(config: Config, settings: Settings) {
        self.config = config
        self.settings = settings
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Log.write("started Cloppy \(Config.version) pid=\(ProcessInfo.processInfo.processIdentifier)"
                  + " watch=\(settings.monitored.isEmpty ? "none" : settings.monitored.joined(separator: "|"))"
                  + " optimized=\(settings.pngOutput)"
                  + " settings=\(settings.modeDescription)"
                  + " cache=\(config.cacheDir)"
                  + " showInScreenshots=\(config.showInScreenshots)"
                  + " tools=\(config.toolsDir)"
                  + " pasteboard=\(config.pasteboardName ?? "general")"
                  + " rescan=\(config.rescanInterval)s"
                  + " noFSEvents=\(config.debugNoFSEvents)"
                  + " debugCommands=\(config.debugCommands)"
                  + " slowTools=\(config.debugSlowTools)s"
                  + " dryOpen=\(config.debugDryOpen)"
                  + " dragPasteboard=\(config.dragPasteboardName ?? "drag")"
                  + " noDragMonitor=\(config.debugNoDragMonitor)")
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
        let settingsUI = SettingsUI(config: config, settings: settings, manager: manager)
        self.settingsUI = settingsUI
        menuBar.onSettings = { [weak settingsUI] in settingsUI?.open() }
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
                                          settings: settingsUI, watchers: manager)
        }
        if !config.debugNoDragMonitor {
            dragMonitor.start()
        }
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
