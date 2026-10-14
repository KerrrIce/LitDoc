// App lifecycle: the startup log line, and clean shutdown on SIGTERM/SIGINT.
// The app itself is an accessory (no Dock icon); panels/cards arrive with later jobs.

import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let config: Config
    private var watcher: FolderWatcher?
    private var optimizer: PNGOptimizer?
    private var cards: ResultCards?
    private var menuBar: MenuBar?
    private var dropZone: DropZone?
    private var dragMonitor: DragMonitor?
    private var debugCommands: DebugCommands?
    private var signalSources: [DispatchSourceSignal] = []  // kept alive, or their handlers never fire

    init(config: Config) {
        self.config = config
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Log.write("started Cloppy \(Config.version) pid=\(ProcessInfo.processInfo.processIdentifier)"
                  + " watch=\(config.watch ?? "none")"
                  + " optimized=\(config.optimizedDir)"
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
        // One card per result line; cards are main-thread only (PNGOptimizer.emit hops over).
        // J03d round 2: the watcher's accept callback creates the RUNNING card at once, the
        // optimiser's stage callbacks advance its ring, and the result line finalizes it.
        let cards = ResultCards(config: config)
        self.cards = cards
        optimizer.onResult = { [weak cards] event in cards?.show(event) }
        optimizer.onStage = { [weak cards] path, stage in cards?.setStage(path: path, stage: stage) }
        let menuBar = MenuBar(config: config)   // J07: status icon + pause/open-log/quit
        self.menuBar = menuBar
        // J05: the drop zone and its drag monitor. The monitor (the global NSEvent half)
        // always exists — its safety net timer runs even under --debug-no-drag-monitor —
        // but its global monitors are only installed in the normal app. Drops are NOT
        // gated on Pause (§5.5): a drop is a manual action, not automatic optimisation.
        let dropZone = DropZone(config: config, optimizer: optimizer, cards: cards)
        self.dropZone = dropZone
        cards.dropZone = dropZone   // layoutStack keeps the zone above the top card
        let dragMonitor = DragMonitor(config: config, zone: dropZone)
        self.dragMonitor = dragMonitor
        dropZone.monitor = dragMonitor
        if config.debugCommands {
            debugCommands = DebugCommands(cards: cards, menuBar: menuBar,
                                          dragMonitor: dragMonitor, dropZone: dropZone)
        }
        if !config.debugNoDragMonitor {
            dragMonitor.start()
        }
        if let watch = config.watch {
            // The pause item gates the watcher: paused = accept nothing new (in-flight
            // files finish); files added during a pause stay skipped after Resume too.
            let watcher = FolderWatcher(folder: watch, config: config, optimizer: optimizer,
                                        pause: menuBar.pause)
            watcher.onAccepted = { [weak cards] path in cards?.showRunning(path: path) }
            watcher.onRetry = { [weak cards] path in cards?.retryRunning(path: path) }
            watcher.start()
            self.watcher = watcher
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
