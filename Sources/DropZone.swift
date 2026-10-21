// The drop zone (PLAN.md §5.5, jobs J05+J06): while a drag anywhere on the Mac holds at
// least one PNG or PDF file, a "Drag to optimize" panel appears in the cards' bottom-right
// corner; dropped files are handled by type, in order — each PNG is optimised into a copy
// in the PNG output folder (§5.2), each PDF is compressed into a copy in the PDF output
// folder (§5.3); anything else is ignored. Originals are completely untouched; a dropped
// file that already carries LitDoc's marker xattr is SKIPPED (§5.5, J06): nothing is
// written, a short "Already optimised by LitDoc" card, one log line. One card per file.
// The clipboard (J15, §5.7, user 2026-10-17 "All results together"): a drop of ONE file
// is written the moment it is done, as always; a drop of SEVERAL files never writes per
// file — when the whole batch has finished, ONE write puts every successful result on the
// clipboard together, like ⌘C on several files in Finder (DropBatch below).
// Two parts, like Clop's dragMonitor (Clop/ClopApp.swift, method described in PLAN §5.5):
//   DragMonitor — global NSEvent monitors for .leftMouseDragged / .leftMouseUp. A drag
//     event only acts when the drag pasteboard's changeCount CHANGED since the last one
//     seen; the items are read on a BACKGROUND queue (pasteboard reads can block for
//     30 s+ when the pasteboard server is slow) and the zone shows only when at least one
//     item is a file URL to an existing regular .png or .pdf file (J06). A drag carrying
//     LitDoc's marker type (a card's own drag-out) never shows it. Mouse-up hides the zone
//     again unless a drop is in progress; a safety net hides it when no drag event arrived
//     for 2 s and no mouse button is pressed, so a missed mouse-up can never leave it on
//     screen forever.
//   DropZone — the panel itself: borderless, non-activating, all Spaces, floating, hidden
//     from screenshots unless --show-in-screenshots — everything the cards are — 196×120 pt,
//     rounded, dark translucent, a dashed outline, a photo symbol and "Drag to optimize";
//     highlighted (brighter fill + accent outline) while an accepting drag is over it. It
//     sits on the screen the pointer is on when the drag is detected, bottom-right like
//     the cards, directly above the top card when the card stack is on that screen, and
//     fades in/out in ≤ 0.15 s.
// Tests drive the very same code paths through --debug-commands (drag-moved / drag-up /
// drop-sim / drop-hover / drop-exit / promise-hover / promise-drop — the last four call
// the zone view's REAL draggingEntered / performDragOperation with a test NSDraggingInfo;
// promise-hover / promise-drop run them against the CURRENT contents of the named drag
// pasteboard, which a separate test helper — tests/helpers/promisesrc.swift — loaded with
// promise / raw-data items it owns through NSPasteboardItemDataProvider, recording every
// data request) while --debug-no-drag-monitor keeps any monitor from being installed,
// --drag-pasteboard points the monitor at a NAMED pasteboard, --debug-mouse-buttons-up
// fakes released buttons and --debug-slow-drag-read stretches the background read. The
// installed app has none of these and reads the real NSPasteboard(name: .drag).
//
// J19 (PLAN §5.5 "Drags that carry no file", DECISIONS #38): drags that promise a file
// (a Preview page, a Safari image) or carry raw PNG/PDF data count too. Detection reads
// ONLY type names, the promised content type and the promised file name — never the web
// address or image bytes; the promised content type ALONE decides (a Safari JPEG with a
// PNG rendition next to it does not count). On drop a promise is received
// (NSFilePromiseReceiver, the receive starting inside performDragOperation as Apple
// requires) into <cache>/work/received-…/, with the item's own PNG/PDF data as the
// fallback (no promise, promise failed, or the 60 s / --debug-promise-timeout deadline);
// what lands is validated (inside the folder, regular file, real signature, size limit)
// and handled exactly like a dropped file of that type. A received PDF that cannot be made
// smaller is published UNCHANGED — the card and the clipboard always point at a real file
// in the output folder (DECISIONS #38b). The received folder is deleted once its item is
// done; nothing stays in the cache.
//
// J20 (the 2026-10-21 live failure): a real Preview page and a real Safari image BOTH
// failed — the reader fired at once with an error AND a URL, PromiseReaderBox stored both,
// and receiveItem checked the URL first, so the failed promise was taken as a success with
// a meaningless (empty) URL: the error was never logged and the data fallback never ran.
// Now the error ALWAYS wins (the header: "When NSError is non-nil, fileURL should be
// ignored"), a success URL that is empty, not a file URL or outside the receive folder is a
// failure too, every failure is logged once as "promise failed: <domain> <code>: <desc>"
// (paths and web addresses redacted — never leak where a file came from), and an empty or
// whitespace-only promised name counts as no name (the sanitised fallback name; the error
// card and the log never show an empty one). The zone also hides only AFTER the promise
// receives have been started (Apple's drop-target samples keep the destination view alive
// through performDragOperation), the destination URL is built isDirectory: true like
// Apple's samples, receivers are matched to promise items by DECLARED CONTENT TYPE (a drag
// may carry promises LitDoc refused), and each drop logs its receivers' fileTypes/fileNames
// and destination so the next real attempt can be diagnosed from the log alone. Tests feed
// reader outcomes through --debug-commands "promise-outcome <what>" (the real receive
// cannot run outside a drag session — the J19 finding).

import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - what one dragged item is (J19, PLAN §5.5 "Drags that carry no file")

// One counted item of a drag, in drag order. File URLs win (an item offering one is judged
// only as a file URL); otherwise an item counts when its promise DECLARES a content type
// conforming to public.png / com.adobe.pdf (the declared type decides — the promise's
// NSPasteboardItem is kept for the drop-time data fallback), or, with no promise, when it
// offers public.png / com.adobe.pdf DATA (the type alone decides during the drag; the
// bytes are only read at drop time, for the fallback — they are private until then).
enum DraggedKind {
    case file(URL)                                                     // an existing regular .png/.pdf
    case promise(isPDF: Bool, name: String?, item: NSPasteboardItem)   // declares a matching promise
    case data(isPDF: Bool, item: NSPasteboardItem)                     // no promise; offers PNG/PDF data
}

extension NSPasteboard.PasteboardType {
    // Apple's file-promise keys (recorded from real Preview / Safari drags,
    // ~/Customization/cloppy-qc/dragtypes-2026-10-19b.txt). The CONTENT TYPE alone decides
    // whether a promise counts; the NAME is read for the received file's name. Both are
    // metadata strings — reading them never wakes an image provider (PLAN §5.5 privacy).
    static let promisedFileContentType =
        NSPasteboard.PasteboardType("com.apple.pasteboard.promised-file-content-type")
    static let promisedFileName =
        NSPasteboard.PasteboardType("com.apple.pasteboard.promised-file-name")
}

// MARK: - DragMonitor (the global-event half)

final class DragMonitor {
    static let safetyNetAfter: TimeInterval = 2       // no drag event this long + no button → hide
    static let safetyNetInterval: TimeInterval = 0.1   // the tolerance: hides land within 2.1 s

    private let config: Config
    private let zone: DropZone
    private var dragMonitor: Any?
    private var upMonitor: Any?
    private var safetyTimer: Timer?      // ONLY while the zone is visible (J05 r2: the app
                                        // must not wake up several times a second all day)
    private var lastChangeCount: Int
    private var lastDragEventAt = Date.distantPast
    private(set) var reads = 0          // pasteboard reads dispatched (the dump's reads= counter)

    init(config: Config, zone: DropZone) {
        self.config = config
        self.zone = zone
        self.lastChangeCount = DragMonitor.dragPasteboard(config: config).changeCount
    }

    deinit {
        if let dragMonitor { NSEvent.removeMonitor(dragMonitor) }
        if let upMonitor { NSEvent.removeMonitor(upMonitor) }
        safetyTimer?.invalidate()
    }

    // The normal app installs the monitors (AppDelegate skips this with --debug-no-drag-
    // monitor, so a test instance never reacts to the user's own drags).
    func start() {
        dragMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDragged]) {
            [weak self] _ in self?.handleDragEvent()
        }
        upMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp]) {
            [weak self] _ in self?.handleMouseUp()
        }
        Log.write("drag monitor started (pasteboard=\(config.dragPasteboardName ?? "drag"))")
    }

    // The .leftMouseDragged handler — and the `drag-moved` debug command, which calls
    // exactly this. Main thread (that is where NSEvent delivers global mouse events).
    func handleDragEvent() {
        lastDragEventAt = Date()
        // The screen the pointer is on NOW is where the zone will appear (§5.5); captured
        // here, before the read — the pointer may move while it runs.
        let screen = ResultCards.pointerScreen()
        let pasteboard = DragMonitor.dragPasteboard(config: config)
        let count = pasteboard.changeCount
        guard count != lastChangeCount else { return }   // same drag as before: no new read
        lastChangeCount = count
        reads += 1
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.readDraggedFiles(screen: screen, dispatchedAt: count)
        }
    }

    // The .leftMouseUp handler — and `drag-up`. Hides the zone unless the drop on it is in
    // progress (that release is the drop's; performDragOperation hides it itself).
    func handleMouseUp() {
        guard !zone.dropInProgress else { return }
        zone.hide(reason: "mouse-up")
    }

    // The drag pasteboard: the real one, or the named test one with --drag-pasteboard.
    static func dragPasteboard(config: Config) -> NSPasteboard {
        if let name = config.dragPasteboardName {
            return NSPasteboard(name: NSPasteboard.Name(name))
        }
        return NSPasteboard(name: .drag)
    }

    // Reads the dragged items on the background queue (J19: also drags that carry no
    // file, PLAN §5.5). Shows the zone when at least one item counts:
    //   • a real file URL — judged exactly as today (file URLs win when both exist);
    //   • otherwise a promise whose DECLARED content type conforms to public.png or
    //     com.adobe.pdf — the declared type alone decides (a Safari JPEG that also carries
    //     a PNG rendition does not count);
    //   • an item with no promise that offers public.png / com.adobe.pdf data (its TYPE —
    //     the bytes are only ever read at drop time, for the fallback).
    // Privacy (the whole point of these rules): during a drag LitDoc reads NOTHING but the
    // type lists, the promised content type and the promised file name — never the web
    // address, page text, web archive or the image/PDF bytes (the address of a web image
    // is private-browsing data). The canonical NSURL read runs only when some item
    // actually offers public.file-url, so nothing else is ever asked for data.
    // J13 (audit B08): a completed read stores a SNAPSHOT (changeCount + classified items);
    // the destination callbacks reuse it for the same drag instead of reading again on the
    // main thread. Stale-drag rejection: the snapshot is stored (and the zone shown) only
    // when the pasteboard's changeCount still matches the count the read was dispatched
    // for — a drag that changed mid-read is discarded, exactly like before.
    private func readDraggedFiles(screen: NSScreen?, dispatchedAt count: Int) {
        if config.debugSlowDragRead > 0 {
            // Tests only: prove the main thread stays responsive while a read is pending.
            Thread.sleep(forTimeInterval: config.debugSlowDragRead)
        }
        let pasteboard = DragMonitor.dragPasteboard(config: config)
        // A drag carrying LitDoc's marker — or the OLD Cloppy one (J17: a card dragged out
        // before the rename, or the installed app mid-upgrade) — never shows the zone.
        // Types are metadata only — no data is fetched, so no sandbox machinery wakes up.
        let ownMarkers: Set<NSPasteboard.PasteboardType> = [
            NSPasteboard.PasteboardType(PNGOptimizer.tag),
            NSPasteboard.PasteboardType(PNGOptimizer.legacyTag),
        ]
        if !((pasteboard.types ?? []).filter(ownMarkers.contains).isEmpty) {
            DispatchQueue.main.async { [weak self] in
                self?.logIgnoredDrag("own marker")
            }
            return
        }
        for item in pasteboard.pasteboardItems ?? [] where !item.types.filter(ownMarkers.contains).isEmpty {
            DispatchQueue.main.async { [weak self] in
                self?.logIgnoredDrag("own marker")
            }
            return
        }
        let items = DropZone.classifyDragItems(from: pasteboard, logOthers: false)
        DispatchQueue.main.async { [weak self] in
            guard pasteboard.changeCount == count else {
                self?.logIgnoredDrag("pasteboard changed during the read")   // stale drag
                return
            }
            self?.dragSnapshot = DragSnapshot(count: count, items: items)
            guard !items.isEmpty else {
                self?.logIgnoredDrag("no PNG or PDF in drag")
                return
            }
            self?.zone.show(on: screen)
        }
    }

    // J14 (supervisor, live-log noise): the per-drag "drag ignored (…)" lines are
    // test/QC diagnostics — the installed app logs nothing for a drag it simply ignores
    // (dozens of "no PNG or PDF" lines a day for nothing), while tests (always with
    // --debug-commands) keep seeing them. The "zone shown/hidden" and drop lines stay
    // unconditional. Main thread only (called from the main hops above).
    private func logIgnoredDrag(_ why: String) {
        guard config.debugCommands else { return }
        Log.write("drag ignored (\(why))")   // the ONLY "drag ignored" write (J14/C6)
    }

    // The last completed background read: the drag pasteboard's changeCount when it was
    // dispatched plus the items it validated. Main thread only (stored on the main hop in
    // readDraggedFiles); read by the DropZone's destination callbacks.
    struct DragSnapshot {
        let count: Int
        let items: [DraggedKind]   // J19: file URLs, promises and raw-data items, drag order

        // The file URLs among them (every pre-J19 caller wanted exactly these).
        var urls: [URL] {
            items.compactMap { if case .file(let url) = $0 { return url } else { return nil } }
        }
    }

    private var dragSnapshot: DragSnapshot?

    // The snapshot for the drag now on the pasteboard, nil when there is none for that
    // changeCount (no read completed for it — or the drag changed since).
    func snapshotFor(currentCount: Int) -> DragSnapshot? {
        guard let snapshot = dragSnapshot, snapshot.count == currentCount else { return nil }
        return snapshot
    }

    // "An existing regular .png or .pdf file": lstat, so a folder or a symlink is NOT
    // regular. The drop itself re-checks more leniently (DropZone.isDroppablePath) — a
    // symlink to a PNG/PDF can be dropped, and the optimiser's own audit-A01 guard refuses
    // it with the error card.
    static func isRegularDraggable(_ path: String) -> Bool {
        var st = stat()
        guard lstat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { return false }
        let ext = (path as NSString).pathExtension.lowercased()
        return ext == "png" || ext == "pdf"
    }

    // The 2 s safety net (§5.5): no drag event for 2 s and no mouse button pressed → hide.
    // --debug-mouse-buttons-up treats the buttons as released without reading the mouse.
    // The timer runs ONLY while the zone is visible (J05 r2) — started by zoneBecameVisible,
    // stopped by zoneBecameHidden — and it works under --debug-no-drag-monitor all the same:
    // `drag-moved` drives the same handlers. It only ever hides an already-visible zone.
    var safetyTimerOn: Bool { safetyTimer != nil }

    func zoneBecameVisible() {
        guard safetyTimer == nil else { return }
        safetyTimer = Timer.scheduledTimer(
            withTimeInterval: DragMonitor.safetyNetInterval, repeats: true
        ) { [weak self] _ in self?.safetyCheck() }
    }

    func zoneBecameHidden() {
        safetyTimer?.invalidate()
        safetyTimer = nil
    }

    private func safetyCheck() {
        guard zone.isVisibleNow else { return }
        let buttons = config.debugMouseButtonsUp ? 0 : NSEvent.pressedMouseButtons
        guard Date().timeIntervalSince(lastDragEventAt) > DragMonitor.safetyNetAfter, buttons == 0
        else { return }
        zone.hide(reason: "safety net: no drag event for \(Int(DragMonitor.safetyNetAfter)) s"
                        + " and no mouse button pressed")
    }
}

// MARK: - DropZone (the panel half)

final class DropZone {
    static let width: CGFloat = ResultCards.cardWidth   // 196 pt, the cards' width (§5.5)
    static let height: CGFloat = 120
    static let fadeDuration: TimeInterval = 0.12        // ≤ 0.15 s in and out (§5.5)

    private let config: Config
    private let optimizer: PNGOptimizer
    private let pdfCompressor: PDFCompressor   // J06: dropped PDFs (§5.3)
    private let cards: ResultCards
    private let settings: Settings      // J11: the PNG output folder, read per drop
    let panel: NSPanel
    let view: DropZoneView
    private let model = DropZoneModel()
    weak var monitor: DragMonitor?          // set by AppDelegate; the dump line reads its counter
    private var fadeGeneration = 0          // a stale fade-out must not order out a re-shown zone
    private var zoneScreenID: CGDirectDisplayID?
    private(set) var dropInProgress = false // a drop is mid-flight: mouse-up must not hide yet
    private var lastTestDrag: TestDraggingInfo?
    private(set) var destReads = 0          // pasteboard reads the DESTINATION itself
                                            // dispatches (audit B08's fallback paths:
                                            // the drop's guarded read and, since J14
                                            // (audit C03), the hover's background
                                            // validation — a reused snapshot is not a
                                            // read, and nothing ever runs on main)
    private var enteredDrag: (sequence: Int, accepts: Bool)?   // the ONE acceptance decision
                                            // per drag (J05 r2) — draggingUpdated must not
                                            // re-read the pasteboard at ~60 Hz while hovering
    private let dropQueue = DispatchQueue(label: "com.lez.litdoc.drop", qos: .userInitiated)
                                            // J13 (audit B08): the drop's URL read and the
                                            // per-file validation (lstat/marker checks) run
                                            // here, never on the main thread
    private let promiseQueue: OperationQueue = {
        // J19: the queue NSFilePromiseReceiver writes the promised files on (the header's
        // "reader runs on the supplied operationQueue") — off the main thread, serial.
        let queue = OperationQueue()
        queue.name = "com.lez.litdoc.promise.receive"
        queue.maxConcurrentOperationCount = 1
        return queue
    }()
    private let receiveQueue = DispatchQueue(label: "com.lez.litdoc.promise", qos: .userInitiated)
                                            // J19: one promise / raw-data item at a time —
                                            // a slow promise must never block the drop queue
                                            // (or the main thread) while it is being waited for

    init(config: Config, optimizer: PNGOptimizer, pdfCompressor: PDFCompressor,
         cards: ResultCards, settings: Settings) {
        self.config = config
        self.optimizer = optimizer
        self.pdfCompressor = pdfCompressor
        self.cards = cards
        self.settings = settings
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: DropZone.width, height: DropZone.height),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isOpaque = false                 // rounded corners need a transparent window
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false     // DropZone owns the panel, it never "closes"
        panel.sharingType = config.showInScreenshots ? .readOnly : .none   // hidden from screenshots
        self.panel = panel
        let view = DropZoneView()
        let hosting = NSHostingView(rootView: DropZoneContent(model: model))
        hosting.frame = NSRect(x: 0, y: 0, width: DropZone.width, height: DropZone.height)
        hosting.autoresizingMask = [.width, .height]
        view.addSubview(hosting)
        panel.contentView = view
        self.view = view
        view.zone = self
    }

    var isVisibleNow: Bool { panel.isVisible }

    // Shows the zone on the given screen (the pointer's when the drag was detected), fading
    // in quickly. Already visible (a second PNG drag began without a mouse-up between):
    // just re-anchor, no second fade.
    func show(on screen: NSScreen?) {
        guard let screen else { return }
        zoneScreenID = ResultCards.screenID(of: screen)
        if panel.isVisible {
            position(on: screen)
            return
        }
        position(on: screen)
        fadeGeneration += 1
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        monitor?.zoneBecameVisible()   // the safety net watches only while the zone is up
        NSAnimationContext.runAnimationGroup { context in
            context.duration = DropZone.fadeDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
        }
        Log.write("zone shown screen=\(zoneScreenID.map(String.init) ?? "?")")
    }

    func hide(reason: String) {
        guard panel.isVisible else { return }
        monitor?.zoneBecameHidden()   // going away — the safety net can stop watching
        fadeGeneration += 1
        let generation = fadeGeneration
        model.highlighted = false
        dropInProgress = false
        // The fade-out's completion can be LOST when the main thread stalls right
        // through the animation (seen once under heavy load, J11 round 2: "zone hidden"
        // logged, the panel nevertheless visible forever and every later dump reporting
        // it) — so the same guarded orderOut also runs unconditionally shortly after the
        // fade should have ended. Normally the completion has already done it (orderOut
        // is idempotent); a re-shown zone bumped fadeGeneration and both no-op.
        let fadeDone = { [weak self] in
            guard let self, self.fadeGeneration == generation else { return }
            self.panel.orderOut(nil)
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = DropZone.fadeDuration
            panel.animator().alphaValue = 0
        }, completionHandler: fadeDone)
        DispatchQueue.main.asyncAfter(
            deadline: .now() + DropZone.fadeDuration + 0.15, execute: fadeDone
        )
        Log.write("zone hidden (\(reason))")
    }

    // Bottom-right with the cards' margins; directly above the top card (same 8 pt gap)
    // when the card stack is on this screen (§5.5).
    private func position(on screen: NSScreen) {
        let visible = screen.visibleFrame
        let x = visible.maxX - DropZone.width - ResultCards.edgeMargin
        var y = visible.minY + ResultCards.edgeMargin
        if let id = ResultCards.screenID(of: screen), let top = cards.topCardFrame(on: id) {
            y = NSMaxY(top) + ResultCards.gap
        }
        panel.setFrame(
            NSRect(x: x, y: y, width: DropZone.width, height: DropZone.height), display: true
        )
    }

    // ResultCards.layoutStack() calls this: cards coming and going while the zone is up must
    // never leave it floating where the stack used to be.
    func cardsChanged() {
        guard panel.isVisible, let id = zoneScreenID,
              let screen = NSScreen.screens.first(where: { ResultCards.screenID(of: $0) == id })
        else { return }
        position(on: screen)
    }

    // MARK: - the dragging destination (the view forwards everything here)

    // The acceptance decision is made ONCE per drag (J05 r2) and, since J13 (audit B08),
    // WITHOUT reading the drag pasteboard on the main thread whenever the DragMonitor's
    // background snapshot for this very drag (same changeCount) is available: its URLs are
    // already validated (existing regular .png/.pdf files), so hovering stays cheap even
    // with a slow pasteboard server. J14 (audit C03): when there is no snapshot yet, the
    // main thread does NO work either — the answer comes from the pasteboard TYPES only
    // (provisionally accepting a drag that offers a file URL) and the real validation runs
    // on the drop queue, CORRECTING the cached decision (and the highlight) when it lands;
    // performDragOperation filters the actual files off main either way.
    @discardableResult
    func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let accepts: Bool
        let sequence = sender.draggingSequenceNumber
        if let decided = enteredDrag, decided.sequence == sequence {
            accepts = decided.accepts
        } else if let snapshot = monitor?.snapshotFor(currentCount: sender.draggingPasteboard.changeCount) {
            accepts = !snapshot.items.isEmpty    // reused: no read, no filesystem checks
            enteredDrag = (sequence, accepts)
        } else {
            // No snapshot for this drag (the monitor's read has not completed — or this is
            // a synthetic test drag). Provisional, types-only acceptance; the validation
            // read is kicked onto the drop queue (the monitor's own background read may
            // already be in flight for this drag — whoever lands first wins nothing: the
            // decision is only ever corrected towards the validated truth).
            destReads += 1
            let pasteboard = sender.draggingPasteboard
            let count = pasteboard.changeCount
            accepts = DropZone.typesOfferDroppable(pasteboard)
            enteredDrag = (sequence, accepts)
            dropQueue.async { [weak self] in
                guard let self else { return }
                guard pasteboard.changeCount == count else { return }   // a newer drag won
                let items = self.destinationRead(from: pasteboard, logOthers: false)
                DispatchQueue.main.async {
                    guard pasteboard.changeCount == count,               // still the same drag
                          let decided = self.enteredDrag, decided.sequence == sequence
                    else { return }                                       // hover over / dropped / superseded
                    // J14 r2: dropInProgress follows the VALIDATED result too, not just
                    // enteredDrag/highlighted — a provisional accept that the read
                    // corrects away must release the mouse-up again, or a plain mouse-up
                    // after hovering a non-PNG/PDF file no longer hides the zone (it
                    // lingered until the 2 s safety net).
                    let accepts = !items.isEmpty
                    self.enteredDrag = (sequence, accepts)
                    self.model.highlighted = accepts
                    self.dropInProgress = accepts
                }
            }
        }
        model.highlighted = accepts
        if accepts { dropInProgress = true }   // this release is the drop's, not a plain mouse-up
        return accepts ? .copy : []
    }

    @discardableResult
    func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        draggingEntered(sender)
    }

    func draggingExited() {
        model.highlighted = false
        dropInProgress = false                 // released elsewhere: mouse-up hides the zone
        enteredDrag = nil
    }

    @discardableResult
    func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        // The acceptance for THIS drag was decided in draggingEntered (same sequence);
        // the return value stays truthful without reading anything here.
        let accepted = enteredDrag?.accepts ?? true
        enteredDrag = nil
        model.highlighted = false
        dropInProgress = false
        let pasteboard = sender.draggingPasteboard
        let count = pasteboard.changeCount
        // J13 (audit B08): reuse the monitor's snapshot when it covers this drag — then the
        // drop performs NO pasteboard read and NO per-file filesystem check on the main
        // thread at all (a marker or non-file drag is rejected from the same snapshot).
        // J19: a test drag (the --debug-commands channel, TestDraggingInfo) must not start
        // an NSFilePromiseReceiver receive — AppKit allows that only inside a real drag
        // session's callbacks (it raises NSInternalInconsistencyException otherwise); the
        // test helper delivers the promised file into the folder the app logs instead.
        // J20: the zone hides only AFTER the receives have been STARTED (the hide() calls
        // below). Apple's drop-target samples keep the destination view — and its window —
        // alive through performDragOperation while receivePromisedFiles runs; ordering the
        // panel out first was the one structural difference at the 2026-10-21 failed real
        // drops (unverifiable headlessly — no real drag can be simulated — so the hide now
        // matches the samples: a few statements later, same main-thread turn, no mouse-up
        // can slip in between; the "zone hidden (drop)" line is unchanged).
        if let snapshot = monitor?.snapshotFor(currentCount: count) {
            guard !snapshot.items.isEmpty else {
                hide(reason: "drop")
                return false
            }
            beginDrop(snapshot.items, pasteboard: pasteboard, count: count,
                      realSession: !(sender is TestDraggingInfo))
            hide(reason: "drop")
            return true
        }
        hide(reason: "drop")
        // No snapshot for this drag: ONE read (AppKit hands the data at drop time) — but
        // off the main thread, with the validation, so a slow pasteboard server cannot
        // stall menus, cards and Pause. J14 (audit C02): the read is tied to THIS drop by
        // the pasteboard's changeCount, captured on the main thread at drop time. If the
        // pasteboard changed before the read began or while it ran, what it holds now
        // belongs to a DIFFERENT drag — the result is discarded (one log line, no files
        // processed): a pending read can never optimise a file that was never dropped.
        // J19: this fallback path classifies promises too, but can no longer START their
        // receives (that must happen during performDragOperation) — such items fall back
        // to their own dragged data, or fail after the timeout.
        destReads += 1
        dropQueue.async { [weak self] in
            guard let self else { return }
            guard pasteboard.changeCount == count else {
                Log.write("drop ignored (pasteboard changed before the drop read)")
                return
            }
            let items = self.destinationRead(from: pasteboard, logOthers: true)
            guard pasteboard.changeCount == count else {
                Log.write("drop ignored (pasteboard changed during the drop read)")
                return
            }
            self.processDropItems(items, receiveFolder: nil, boxes: [:])
        }
        return accepted
    }

    // The drag's counted items, in drag order (J19, PLAN §5.5). File URLs win as today: an
    // item offering public.file-url is judged ONLY by its URL — right extension, existing
    // regular file (a folder, a .txt or a symlink is ignored, one log line each when this
    // is the actual drop). An item with no file URL counts when its promise DECLARES a
    // content type conforming to public.png / com.adobe.pdf (the declared type decides —
    // a Safari JPEG that also carries a PNG rendition does not count), or, without a
    // promise, when it offers public.png / com.adobe.pdf DATA (the type alone; the bytes
    // are read only at drop time, for the fallback — during the drag they are private).
    // The file URLs are read the canonical way (readObjects(NSURL) at the PASTEBOARD level
    // — per-item .fileURL string reads made the pasteboard server emit
    // "sandbox_extension_consume failed" on stderr; the level read returns the URLs in
    // item order, so each item offering one consumes the next) and only when some item
    // actually offers public.file-url at all.
    static func classifyDragItems(from pasteboard: NSPasteboard, logOthers: Bool) -> [DraggedKind] {
        let items = pasteboard.pasteboardItems ?? []
        var fileURLs: [NSURL] = []
        if items.contains(where: { $0.types.contains(.fileURL) }) {
            fileURLs = (pasteboard.readObjects(forClasses: [NSURL.self],
                                               options: [.urlReadingFileURLsOnly: true]) as? [NSURL]) ?? []
        }
        var nextURL = 0
        var result: [DraggedKind] = []
        for item in items {
            let types = item.types
            if types.contains(.fileURL) {
                if nextURL < fileURLs.count {
                    let url = fileURLs[nextURL]
                    nextURL += 1
                    if DragMonitor.isRegularDraggable(url.path ?? "") {
                        result.append(.file(url as URL))
                    } else if logOthers {
                        Log.write("ignored \(url.path ?? ""): not a PNG or PDF")
                    }
                }
                continue   // a file URL is judged only as a file URL (§5.5: file URLs win)
            }
            if types.contains(.promisedFileContentType) {
                let declared = item.string(forType: .promisedFileContentType) ?? ""
                if let type = UTType(declared), type.conforms(to: .png) || type.conforms(to: .pdf) {
                    // J20: an empty or whitespace-only promised name is NO name (the live
                    // 2026-10-21 drops promised ""; the sanitised fallback name takes over
                    // and no log line or card ever shows an empty name).
                    let rawName = item.string(forType: .promisedFileName)
                    let name = rawName.flatMap {
                        $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0
                    }
                    result.append(.promise(isPDF: type.conforms(to: .pdf), name: name, item: item))
                } else if logOthers {
                    let name = ((item.string(forType: .promisedFileName) ?? "?") as NSString)
                        .lastPathComponent
                    Log.write("ignored promised file \(name): not a PNG or PDF")
                }
                continue
            }
            if types.contains(.png) {
                result.append(.data(isPDF: false, item: item))
                continue
            }
            if types.contains(.pdf) {
                result.append(.data(isPDF: true, item: item))
                continue
            }
            if logOthers {
                Log.write("ignored non-file item: not a PNG or PDF")
            }
        }
        return result
    }

    // A destination-side read (audit B08's fallback paths only): the same classification
    // with the --debug-slow-dest-read test hook in front, so a test can prove the
    // snapshot path (which never calls this) is what keeps the main thread responsive.
    private func destinationRead(from pasteboard: NSPasteboard, logOthers: Bool) -> [DraggedKind] {
        if config.debugSlowDestRead > 0 {
            Thread.sleep(forTimeInterval: config.debugSlowDestRead)
        }
        return DropZone.classifyDragItems(from: pasteboard, logOthers: logOthers)
    }

    // TYPES only (J14, audit C03 + J19): whether the drag provisionally counts — a file
    // URL, a file PROMISE, or public.png / com.adobe.pdf data offered anywhere. Metadata
    // the pasteboard serves without fetching data (no providers wake up) and without any
    // filesystem access; the main thread answers hovering from this alone, and the real
    // validation (a JPEG promise, a .txt file URL) runs on the drop queue and corrects
    // the cached decision — exactly as before.
    static func typesOfferDroppable(_ pasteboard: NSPasteboard) -> Bool {
        func offers(_ types: [NSPasteboard.PasteboardType]) -> Bool {
            types.contains(.fileURL) || types.contains(.promisedFileContentType)
                || types.contains(.png) || types.contains(.pdf)
        }
        if offers(pasteboard.types ?? []) { return true }
        for item in pasteboard.pasteboardItems ?? [] where offers(item.types) {
            return true
        }
        return false
    }

    // ".png" or ".pdf" (case-insensitive) pointing at an existing REGULAR file — a folder
    // named *.png is not one, and since J13 (audit B05) neither is a FIFO or a symlink
    // (lstat, no symlink following): special files could never be optimised anyway, and a
    // symlink is refused by the optimiser's own O_NOFOLLOW guard. Dropped symlinks are
    // therefore ignored at the door (one log line, like other non-droppable items), like
    // the monitor's isRegularDraggable has always done on its side.
    static func isDroppablePath(_ path: String) -> Bool {
        let ext = (path as NSString).pathExtension.lowercased()
        guard ext == "png" || ext == "pdf" else { return false }
        var st = stat()
        guard lstat(path, &st) == 0 else { return false }
        return (st.st_mode & S_IFMT) == S_IFREG
    }

    // MARK: - the drop

    // What a drop does (§5.2 "Dropped on the drop zone" + §5.3 + §5.5's no-file items):
    // one card per file AT ONCE — the running card with the progress ring, exactly like a
    // screenshot (J03d) — then, per type and in drag order: each PNG through the optimiser's
    // existing .copy(to:) mode, each PDF through PDFCompressor (its OWN serial queue — a
    // long gs run never holds the PNGs up), so every §5.1/§5.3 safety rule applies
    // unchanged: symlinks are refused with an error card, the name is claimed exclusively
    // ("<name> 2.pdf" on a clash), nothing is left behind on failure. The original is never
    // modified and gets NO marker xattr (unlike screenshots). Pause does NOT gate drops —
    // a drop is a manual action, not automatic optimisation (§5.5).
    // J19: items that carry no file (promises, raw PNG/PDF data) are received into a fresh
    // <cache>/work/received-<UUID>/ folder first (beginDrop below), and the file that lands
    // there is handled by exactly this code — card only once the file exists, output
    // folder from Settings, clipboard, batch.
    // The clipboard (J15, §5.7, user 2026-10-17 "All results together"): a batch of 1 keeps
    // today's behaviour — its copy goes on the clipboard the moment it is done. A batch of
    // ≥ 2 accepted items NEVER writes per file: each member reports its outcome to a
    // DropBatch, and when the LAST member has finished — optimised, already optimal, error,
    // skipped, or a promise that failed — ONE write puts every successful result there
    // together, in drop order.
    // J06 re-drop skip (§5.5, user 2026-10-14 "Skip it"): a dropped file that already carries
    // LitDoc's marker xattr (one of LitDoc's own results, e.g. from the output folder) is
    // skipped entirely — nothing is written, a short "Already optimised by LitDoc" card
    // (Close, Show in Finder), one log line, and it contributes nothing to the batch write.
    // J13 (audit B08): the per-file filesystem checks (the marker xattr) run on the drop
    // queue, never on the main thread; only the cards hop back to main.

    // The snapshot path's drop entry (MAIN thread — called from performDragOperation):
    // the promise receives MUST start here, everything else runs off the main thread.
    private func beginDrop(_ items: [DraggedKind], pasteboard: NSPasteboard, count: Int,
                           realSession: Bool) {
        // J19: Apple requires the receive to be started DURING performDragOperation —
        // NSFilePromiseReceiver.receivePromisedFiles raises NSInternalInconsistencyException
        // outside the drag callbacks (verified on this machine) — and every receiver of one
        // drag must name the SAME destination folder, so one fresh received-… folder is
        // created per drop and shared by its promise items. That makes the receiver read +
        // the receive calls the ONE unavoidable piece of main-thread pasteboard work at drop
        // time; NO image/PDF data is ever read here (that happens off main, at fallback
        // time only, see receiveItem). Test drags (TestDraggingInfo, the --debug-commands
        // channel) skip the receive on purpose — they drive no real drag session, so the
        // call would raise; their promised file is written into the logged folder by the
        // test helper instead, and the app validates it like any other.
        var receiveFolder: URL?
        var boxes: [Int: PromiseReaderBox] = [:]
        let hasPromise = items.contains { item in
            if case .promise = item { return true } else { return false }
        }
        let needsFolder = items.contains { item in
            if case .file = item { return false } else { return true }
        }
        if needsFolder {
            // J20: the receive destination must be an EXISTING DIRECTORY and the URL must
            // SAY so — isDirectory: true on every component, exactly how Apple's drop-target
            // sample code builds it (FileManager.default.temporaryDirectory
            // .appendingPathComponent(…, isDirectory: true); the header names the parameter
            // destinationDir). A file-style URL (no trailing slash, hasDirectoryPath=false)
            // leaves the (sandboxed) source to guess whether the URL is the file or the
            // folder it must be granted and written into.
            let folder = URL(fileURLWithPath: config.cacheDir, isDirectory: true)
                .appendingPathComponent("work/received-\(UUID().uuidString)", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            receiveFolder = folder
            Log.write("promise receive \(folder.path)")   // the test helper's delivery target
        }
        // J20 tests ("promise-outcome <what>"): the outcome the NEXT promise-drop's boxes
        // are seeded with, as if the reader callback had fired — the real receive cannot
        // run outside a drag session, but receiveItem's outcome logic runs UNCHANGED on a
        // seeded box. Main thread only (the debug channel and beginDrop both run there);
        // one-shot — consumed by the first drop that has a promise item.
        let seededOutcome = debugPromiseOutcome
        debugPromiseOutcome = nil
        if hasPromise {
            let destination = receiveFolder ?? FileManager.default.temporaryDirectory
            if realSession, pasteboard.changeCount == count {
                // J20: the receivers are read from the dragging pasteboard of THIS drop
                // (sender.draggingPasteboard, handed in above) — never from a cached or
                // snapshot pasteboard: the promises must be called in on the very drag the
                // user released. readObjects returns them in item order, but items are
                // matched by DECLARED CONTENT TYPE, not position — a drag may also carry
                // promises LitDoc refused (e.g. a Safari JPEG rendition) whose receivers
                // must not be paired with a PNG/PDF item.
                let receivers = (pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self],
                                                        options: nil) as? [NSFilePromiseReceiver]) ?? []
                if receivers.isEmpty {
                    Log.write("promise drag without a readable NSFilePromiseReceiver "
                            + "(the items fall back to their dragged data)")
                }
                var unused = Set(receivers.indices)
                for (index, item) in items.enumerated() {
                    guard case .promise(let isPDF, _, _) = item else { continue }
                    guard let match = unused.first(where: { position in
                        receivers[position].fileTypes.contains { type in
                            guard let uti = UTType(type) else { return false }
                            return isPDF ? uti.conforms(to: .pdf) : uti.conforms(to: .png)
                        }
                    }) else {
                        // A promise item with no receiver of its own declared type — the
                        // data fallback decides (J20 diagnostics: names and types only).
                        let offered = receivers.map { $0.fileTypes.joined(separator: ",") }
                            .joined(separator: ";")
                        Log.write("promise item \(index) has no receiver of its type "
                                + "(fileTypes=\(offered)); using the dragged data")
                        continue
                    }
                    unused.remove(match)
                    let receiver = receivers[match]
                    let box = PromiseReaderBox()
                    boxes[index] = box
                    // J20 diagnostics — one line per promise (names and types only, plus
                    // the receive folder itself): enough to diagnose the next real attempt.
                    Log.write("promise receiver fileTypes=\(receiver.fileTypes.joined(separator: ",")) "
                            + "fileNames=\(receiver.fileNames.joined(separator: ",")) "
                            + "destination=\(destination.path)")
                    // The reader block runs on the promise queue (off the main thread) once
                    // per promised file when the source wrote it — or failed; the header:
                    // "When NSError is non-nil, fileURL should be ignored", so the box keeps
                    // the ERROR and drops the URL (first callback wins — a legacy
                    // multi-file promise fires the reader per file, one item = one file in
                    // every app that matters here).
                    receiver.receivePromisedFiles(
                        atDestination: destination, options: [:], operationQueue: promiseQueue
                    ) { url, error in
                        box.set(fileURL: url, error: error as NSError?)
                    }
                }
            } else {
                // A test drag (the --debug-commands channel) or a pasteboard that changed
                // mid-drop: no receive can be started (AppKit requires a real drag
                // session) — the seeded outcome below (J20 tests) or the test helper's
                // folder delivery (J19) stands in for the source.
                Log.write("promise drop without a real drag session "
                        + "(no receive started; the test channel delivers instead)")
            }
            if let what = seededOutcome {   // tests only (see promise-outcome above)
                for (index, item) in items.enumerated() {
                    guard case .promise = item else { continue }
                    let box = boxes[index] ?? PromiseReaderBox()
                    DropZone.seed(box, debugOutcome: what)
                    boxes[index] = box
                }
                Log.write("debug: promise outcome '\(what)' fed to \(boxes.count) promise item(s)")
            }
        }
        dropQueue.async { [weak self, items, pasteboard, count, receiveFolder, boxes] in
            guard pasteboard.changeCount == count else {
                Log.write("drop ignored (pasteboard changed before the drop's items ran)")
                return
            }
            self?.processDropItems(items, receiveFolder: receiveFolder, boxes: boxes)
        }
    }

    // The drop queue's half: validate + enqueue; cards hop to the main thread.
    private func processDropItems(_ items: [DraggedKind], receiveFolder: URL?,
                                  boxes: [Int: PromiseReaderBox]) {
        let fileCount = items.reduce(0) { total, item in
            if case .file = item { return total + 1 } else { return total }
        }
        if fileCount == items.count {
            Log.write("dropped \(fileCount) file(s)")
        } else {
            Log.write("dropped \(items.count) item(s): \(fileCount) file(s), "
                      + "\(items.count - fileCount) without a file")
        }
        var folder = receiveFolder
        let needsFolder = items.contains { item in
            if case .file = item { return false } else { return true }
        }
        if needsFolder, folder == nil {
            // The no-snapshot path (no receive could be started there): the folder is made
            // here, on the drop queue, and the promise items fall back to their own data.
            // J20: isDirectory: true, like the receive destination in beginDrop.
            let dir = URL(fileURLWithPath: config.cacheDir, isDirectory: true)
                .appendingPathComponent("work/received-\(UUID().uuidString)", isDirectory: true)
            if (try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)) != nil {
                folder = dir
                Log.write("promise receive \(dir.path) (not started: no snapshot for this drag)")
            }
        }
        // J15 (§5.7): ≥ 2 accepted items → one batch, ONE clipboard write at the end. The
        // batch's members report from four places now (the PNG queue, the PDF queue, the
        // drop queue for skipped files, the receive queue for promise/data items);
        // DropBatch is lock-guarded, so the order of the reports does not matter — only
        // the last one triggers the write. A promise that fails counts as a finished
        // member (§5.5: the batch is never held hostage by it).
        var keys: [String] = []
        for (index, item) in items.enumerated() {
            switch item {
            case .file(let url): keys.append(url.path)
            case .promise, .data: keys.append("item-\(index)")
            }
        }
        let batch: DropBatch?
        if items.count >= 2 {
            let settings = self.settings
            batch = DropBatch(order: keys, pasteboardName: config.pasteboardName,
                              clipboardEnabled: { settings.copyToClipboard })
        } else {
            batch = nil
        }
        var group: ReceiveGroup?
        if let folder, needsFolder {
            group = ReceiveGroup(folder: folder,
                                 pending: items.count - fileCount)
        }
        for (index, item) in items.enumerated() {
            switch item {
            case .file(let url):
                handleDroppedFile(url, batch: batch)
            case .promise(let isPDF, let name, let pasteboardItem):
                let box = boxes[index]
                let key = keys[index]
                let groupRef = group
                let batchRef = batch
                receiveQueue.async { [weak self] in
                    self?.receiveItem(.promise(isPDF: isPDF, name: name, item: pasteboardItem),
                                      key: key, box: box, group: groupRef, batch: batchRef,
                                      folder: folder)
                }
            case .data(let isPDF, let pasteboardItem):
                let key = keys[index]
                let groupRef = group
                let batchRef = batch
                receiveQueue.async { [weak self] in
                    self?.receiveItem(.data(isPDF: isPDF, item: pasteboardItem),
                                      key: key, box: nil, group: groupRef, batch: batchRef,
                                      folder: folder)
                }
            }
        }
    }

    // One dropped FILE (today's path, unchanged): marker skip, running card, per-type
    // pipeline, batch report.
    private func handleDroppedFile(_ url: URL, batch: DropBatch?) {
        let path = url.path
        if PNGOptimizer.carriesMarker(path) {
            Log.write("skipped \(path): already optimised by LitDoc")
            DispatchQueue.main.async { [weak self] in
                self?.cards.show(ResultEvent(kind: .skipped, path: path,
                                             status: "Already optimised by LitDoc",
                                             source: nil, original: nil))
            }
            batch?.memberFinished(source: path, output: nil, pdf: false)   // done, left out
            return
        }
        let isPDF = (path as NSString).pathExtension.lowercased() == "pdf"
        DispatchQueue.main.async { [weak self] in
            self?.cards.showRunning(path: path, pdf: isPDF)
        }
        if isPDF {
            // The PDF output folder comes from the Settings store at drop time (J11/J06).
            pdfCompressor.compress(path: path, forDrop: true, batch: batch != nil) { outcome in
                // A compressed copy joins the batch write; everything else (error,
                // "Already optimal" — no copy) is left out.
                if case .compressed(_, _, _, let output, _) = outcome {
                    batch?.memberFinished(source: path, output: output, pdf: true)
                } else {
                    batch?.memberFinished(source: path, output: nil, pdf: false)
                }
            }
        } else {
            // J11: the PNG output folder comes from the Settings store at drop time.
            // Batch members run .batchCopy — the same pipeline without the per-file
            // clipboard write (§5.7); their result reaches the batch through the
            // completion below (both .optimised and .alreadyOptimal publish a copy).
            let mode: PNGOptimizer.Mode = batch != nil
                ? .batchCopy(to: settings.pngOutput)
                : .copy(to: settings.pngOutput, forDrop: true)
            optimizer.optimise(path: path, mode: mode) { outcome in
                switch outcome {
                case .optimised(_, _, let output), .alreadyOptimal(let output, _):
                    batch?.memberFinished(source: path, output: output, pdf: false)
                default:
                    batch?.memberFinished(source: path, output: nil, pdf: false)
                }
            }
        }
    }

    // One promise / raw-data item of a drop (the receive queue, off the main thread; one at
    // a time so a slow promise never piles work onto the drop queue). §5.5: wait for the
    // promised file — real drags: the NSFilePromiseReceiver reader callback fired; test
    // drags: the helper writes the file straight into the logged folder — and fall back to
    // the item's OWN public.png / com.adobe.pdf data when the promise does not arrive
    // within --debug-promise-timeout seconds (default 60) or fails, or when the item never
    // promised a file at all. The data is read NOW, at drop time, and only here (during
    // the drag it would be a privacy violation). Whatever landed is validated and then
    // handled exactly like a dropped file of that type; the received-… folder goes when
    // the item is finished, however it finished.
    private func receiveItem(_ kind: DraggedKind, key: String, box: PromiseReaderBox?,
                             group: ReceiveGroup?, batch: DropBatch?, folder: URL?) {
        let isPDF: Bool
        let promisedName: String?
        let pasteboardItem: NSPasteboardItem
        let isPromise: Bool
        switch kind {
        case .promise(let pdf, let name, let item):
            isPDF = pdf; promisedName = name; pasteboardItem = item; isPromise = true
        case .data(let pdf, let item):
            isPDF = pdf; promisedName = nil; pasteboardItem = item; isPromise = false
        case .file:
            return
        }
        let sanitised = DropZone.sanitisedReceivedName(promised: promisedName, isPDF: isPDF)
        // J20: the name shown in the log and on the error card is NEVER empty — an empty
        // or whitespace-only promised name counts as no name and the sanitised fallback
        // name ("Dragged image <date> at <time>.png" / "Dragged PDF …") takes over.
        let displayName = (promisedName?.trimmingCharacters(in: .whitespacesAndNewlines))
            .flatMap { $0.isEmpty ? nil : ($0 as NSString).lastPathComponent } ?? sanitised
        let app = dragSourceAppName()
        // No promise and no data, a promise that never arrives, or a file that fails
        // validation: ONE error card (§5.5) + one log line; the batch member is finished.
        func giveUp(_ reason: String) {
            Log.write("error \(displayName): could not receive the file from \(app) (\(reason))")
            DispatchQueue.main.async { [weak self] in
                self?.cards.show(ResultEvent(kind: .error, path: displayName,
                                             status: "Could not receive the file from \(app)",
                                             source: nil, original: nil))
            }
            batch?.memberFinished(source: key, output: nil, pdf: false)
            group?.finish()
        }
        guard let folder else {
            giveUp("cannot create the receive folder")
            return
        }
        var received: String?
        var promiseFailed = false   // a reader outcome said the promise FAILED (J20)
        if isPromise {
            let deadline = Date().addingTimeInterval(max(config.debugPromiseTimeout, 0.1))
            var sizes: [String: (size: Int, rounds: Int)] = [:]
            while Date() < deadline {
                if let box {
                    let outcome = box.outcome
                    // J20: the ERROR always wins — the header: "When NSError is non-nil,
                    // fileURL should be ignored". J19 checked the URL first, so a failed
                    // promise (the 2026-10-21 live drops: the reader fired at once with an
                    // error AND a URL) was taken as a success with a meaningless URL and
                    // the error was never logged. Logged exactly once, with paths and web
                    // addresses redacted; then the DATA FALLBACK decides below.
                    if let error = outcome.problem {
                        Log.write("promise failed: \(DropZone.promiseFailureText(error))")
                        promiseFailed = true
                        break   // the data fallback decides below
                    }
                    if let url = outcome.fileURL {
                        // A success URL must name a file DIRECTLY inside the receive folder —
                        // empty, not a file URL or outside is a logged failure too (J20).
                        if let problem = DropZone.readerURLProblem(url, in: folder) {
                            Log.write("promise failed: \(problem)")
                            promiseFailed = true
                            break   // the data fallback decides below
                        }
                        received = url.path   // coordinated: ready to read (header docs)
                        break
                    }
                }
                // Files the source (a real promise mid-write) or the test helper put into
                // the folder: count one once its size has been stable for two polls.
                if let found = stableReceivedFile(in: folder, names: [promisedName, sanitised],
                                                  sizes: &sizes) {
                    received = found
                    break
                }
                Thread.sleep(forTimeInterval: 0.1)
            }
        }
        if let received {
            Log.write("promise received \(received)")
        } else {
            // The fallback: the item's own public.png / com.adobe.pdf data (drop time only).
            let type: NSPasteboard.PasteboardType = isPDF ? .pdf : .png
            guard let data = pasteboardItem.data(forType: type), !data.isEmpty else {
                giveUp(promiseFailed
                       ? "the promise failed and the drag carried no data"
                       : isPromise
                       ? "promise not delivered within "
                           + "\(PNGOptimizer.secondsText(config.debugPromiseTimeout)) s "
                           + "and no data in the drag"
                       : "no data in the drag")
                return
            }
            let path = folder.appendingPathComponent(sanitised).path
            if let problem = PNGOptimizer.writeNewFile(at: path, data: data, mode: 0o600) {
                giveUp("cannot write \(sanitised): \(problem)")
                return
            }
            Log.write("promise fell back to dragged data \(path)")
            received = path
        }
        if let problem = DropZone.validateReceivedFile(received!, in: folder, isPDF: isPDF) {
            giveUp(problem)
            return
        }
        handleReceivedFile(received!, isPDF: isPDF, key: key, batch: batch, group: group)
    }

    // A file that appeared in the receive folder and whose size has been stable across two
    // polls (the source may still be writing). Only names this item could own match — its
    // promised name (raw or sanitised); another item of the same drop may own the rest. A
    // SYMLINK is reported like any other entry ("stable"): the validation refuses it.
    private func stableReceivedFile(in folder: URL, names: [String?],
                                    sizes: inout [String: (size: Int, rounds: Int)]) -> String? {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(atPath: folder.path) else { return nil }
        for name in entries.sorted() where names.contains(name) {
            let path = folder.appendingPathComponent(name).path
            var st = stat()
            guard lstat(path, &st) == 0,
                  (st.st_mode & S_IFMT) == S_IFREG || (st.st_mode & S_IFMT) == S_IFLNK else { continue }
            let size = Int(clamping: st.st_size)
            let rounds = sizes[name]?.size == size ? (sizes[name]?.rounds ?? 0) + 1 : 1
            sizes[name] = (size, rounds)
            if rounds >= 2 { return path }
        }
        return nil
    }

    // A validated received file is handled EXACTLY like a dropped file of its type (§5.5,
    // DECISIONS #38): the marker re-drop skip, the running card (only NOW — the file has
    // just arrived, never before), the per-type pipeline with the output folder from
    // Settings, the batch report, and the received-… folder goes once the item is done.
    private func handleReceivedFile(_ path: String, isPDF: Bool, key: String,
                                    batch: DropBatch?, group: ReceiveGroup?) {
        if PNGOptimizer.carriesMarker(path) {
            Log.write("skipped \(path): already optimised by LitDoc")
            DispatchQueue.main.async { [weak self] in
                self?.cards.show(ResultEvent(kind: .skipped, path: path,
                                             status: "Already optimised by LitDoc",
                                             source: nil, original: nil))
            }
            batch?.memberFinished(source: key, output: nil, pdf: false)
            group?.finish()
            return
        }
        DispatchQueue.main.async { [weak self] in
            self?.cards.showRunning(path: path, pdf: isPDF)
        }
        if isPDF {
            // received: true — a received PDF that cannot be made smaller is published
            // UNCHANGED (DECISIONS #38b): unlike a dropped file, a dragged page has no
            // original on disk, so the card and the clipboard must point at a real file.
            pdfCompressor.compress(path: path, forDrop: true, batch: batch != nil, received: true) {
                outcome in
                switch outcome {
                case .compressed(_, _, _, let output, _), .alreadyOptimalCopy(_, let output, _):
                    batch?.memberFinished(source: key, output: output, pdf: true)
                default:
                    batch?.memberFinished(source: key, output: nil, pdf: false)
                }
                group?.finish()
            }
        } else {
            let mode: PNGOptimizer.Mode = batch != nil
                ? .batchCopy(to: settings.pngOutput)
                : .copy(to: settings.pngOutput, forDrop: true)
            optimizer.optimise(path: path, mode: mode) { outcome in
                switch outcome {
                case .optimised(_, _, let output), .alreadyOptimal(let output, _):
                    batch?.memberFinished(source: key, output: output, pdf: false)
                default:
                    batch?.memberFinished(source: key, output: nil, pdf: false)
                }
                group?.finish()
            }
        }
    }

    // The name of a file LitDoc writes into the receive folder itself (the data fallback):
    // the promised file name — sanitised: no "/" (only the last path component), no ":",
    // no leading ".", at most 200 bytes, the extension matching the type — or, without one,
    // "Dragged image <yyyy-MM-dd> at <HH.mm.ss>.png" / "Dragged PDF <…>.pdf" (§5.5).
    static func sanitisedReceivedName(promised: String?, isPDF: Bool, at date: Date = Date()) -> String {
        let ext = isPDF ? "pdf" : "png"
        var base = ((promised ?? "") as NSString).lastPathComponent
        base = base.replacingOccurrences(of: ":", with: "-")
        while base.hasPrefix(".") { base = String(base.dropFirst()) }
        base = (base as NSString).deletingPathExtension   // the extension is re-added right
        while (base + "." + ext).utf8.count > 200, !base.isEmpty {
            base = String(base.dropLast())
        }
        if base.isEmpty {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
            base = (isPDF ? "Dragged PDF " : "Dragged image ") + formatter.string(from: date)
        }
        return "\(base).\(ext)"
    }

    // The received file must pass the same source checks a dropped file faces (§5.5):
    // DIRECTLY inside its received-… folder (resolved and compared — anything that resolves
    // outside is refused), a regular file (lstat, so a symlink is refused), starting with
    // the PNG signature / %PDF-, and (PNGs only) within FolderWatcher's size limit.
    static func validateReceivedFile(_ path: String, in folder: URL, isPDF: Bool) -> String? {
        var st = stat()
        guard lstat(path, &st) == 0 else { return "the received file is gone" }
        guard (st.st_mode & S_IFMT) == S_IFREG else {
            return "the received file is not a regular file (\(PNGOptimizer.fileKindName(st.st_mode)))"
        }
        guard let resolvedFolder = realpath(folder.path, nil) else {
            return "cannot resolve the receive folder"
        }
        let folderReal = String(cString: resolvedFolder)
        free(resolvedFolder)
        guard let resolvedFile = realpath(path, nil) else { return "cannot resolve the received file" }
        let fileReal = String(cString: resolvedFile)
        free(resolvedFile)
        guard fileReal.hasPrefix(folderReal + "/"),
              !fileReal.dropFirst(folderReal.count + 1).contains("/") else {
            return "the received file is outside the receive folder"
        }
        if !isPDF, Int(clamping: st.st_size) > FolderWatcher.maxBytes {
            return "too large (\(st.st_size) bytes)"
        }
        // The signature: PNGs start with 89 50 4E 47 0D 0A 1A 0A, PDFs with %PDF-.
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return "cannot read the received file" }
        defer { close(fd) }
        var head = [UInt8](repeating: 0, count: 8)
        var got = 0
        let wanted = head.count
        while got < wanted {
            let readCount = head.withUnsafeMutableBytes { buffer -> Int in
                guard let base = buffer.baseAddress else { return 0 }
                return read(fd, base + got, wanted - got)
            }
            if readCount <= 0 {
                if readCount < 0 && errno == EINTR { continue }
                break   // too short: the signature check below refuses it
            }
            got += readCount
        }
        if isPDF {
            guard Array("%PDF-".utf8).prefix(5) == head.prefix(5) else {
                return "not a PDF (wrong signature)"
            }
        } else {
            let pngSignature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
            guard head == pngSignature else { return "not a PNG (wrong signature)" }
        }
        return nil
    }

    // The reader outcome's error text (J20): "<domain> <code>: <localizedDescription>" —
    // logged once per failed promise. Anything that looks like a path or a web address is
    // REDACTED first: the log never leaks where a dragged file came from or a browsing
    // address (the receive folder's own path is already public in the "promise receive"
    // line and never appears in an error description).
    static func promiseFailureText(_ error: NSError) -> String {
        let redacted = error.localizedDescription
            .components(separatedBy: .whitespacesAndNewlines)
            .map { token -> String in
                if token.contains("://") || token.hasPrefix("www.") { return "<address>" }
                if token.hasPrefix("/") { return "<path>" }
                return token
            }
            .joined(separator: " ")
        return "\(error.domain) \(error.code): \(redacted)"
    }

    // A successful reader URL must name a file DIRECTLY inside the receive folder (J20):
    // empty, not a file URL, or resolving elsewhere is a logged FAILURE, and the data
    // fallback decides — never an error card straight away, never a file outside the
    // folder. Resolution like validateReceivedFile (realpath both sides); a file the
    // reader hands over exists, but a realpath failure still gets the lexical check.
    static func readerURLProblem(_ url: URL, in folder: URL) -> String? {
        guard url.isFileURL else { return "the reader returned a URL that is not a file URL" }
        let path = url.path
        guard !path.isEmpty else { return "the reader returned an empty URL" }
        var fileReal: String?
        if let resolved = realpath(path, nil) {
            fileReal = String(cString: resolved)
            free(resolved)
        }
        var folderReal: String?
        if let resolved = realpath(folder.path, nil) {
            folderReal = String(cString: resolved)
            free(resolved)
        }
        if let file = fileReal, let dir = folderReal {
            guard file.hasPrefix(dir + "/"), !file.dropFirst(dir.count + 1).contains("/") else {
                return "the reader returned a URL outside the receive folder"
            }
        } else {
            let file = url.standardizedFileURL.path
            let dir = folder.standardizedFileURL.path
            guard file.hasPrefix(dir + "/"), !file.dropFirst(dir.count + 1).contains("/") else {
                return "the reader returned a URL outside the receive folder"
            }
        }
        return nil
    }

    // The error fed to a box by the `promise-outcome` debug hook (tests only): its
    // description deliberately carries a fake path and a fake web address, so the suite
    // proves the "promise failed:" line redacts both.
    private static let debugPromiseError = NSError(
        domain: "com.lez.litdoc.debug", code: 1,
        userInfo: [NSLocalizedDescriptionKey:
            "the promise source failed (tried /Users/secret/plan.pdf from https://tracking.example/leak)"]
    )

    // `promise-outcome <error-url|error|url-outside>` (tests only): seed a box with the
    // outcome a real reader callback would have delivered — receiveItem then runs its
    // UNCHANGED outcome logic on it (J20; the receive itself needs a live drag session,
    // which no test can drive — the J19 finding).
    static func seed(_ box: PromiseReaderBox, debugOutcome what: String) {
        switch what {
        case "error-url":   // the live 2026-10-21 shape: an error AND a URL that must lose
            box.set(fileURL: URL(fileURLWithPath: "received-but-failed.pdf"),
                    error: DropZone.debugPromiseError)
        case "error":
            box.set(fileURL: nil, error: DropZone.debugPromiseError)
        case "url-outside":   // a "success" pointing outside the receive folder
            box.set(fileURL: URL(fileURLWithPath: "/var/tmp/litdoc-promise-outside.png"), error: nil)
        default:
            break
        }
    }

    // The error card names the app the drag came from: NSDraggingInfo.draggingSource is
    // always nil across processes; during a REAL drag the source app is the frontmost one
    // (you drag out of the app you are working in). Debug-channel drags (tests) stay
    // deterministic: "the other app".
    private func dragSourceAppName() -> String {
        if config.debugCommands { return "the other app" }
        return NSWorkspace.shared.frontmostApplication?.localizedName ?? "the other app"
    }

    // Startup sweep (J19): remove received-… folders an interrupted run left under
    // <cache>/work/ — a crash or SIGTERM mid-receive would otherwise keep them forever
    // (§5.5: nothing stays in the cache). ONLY folders older than ten minutes: a fresh one
    // belongs to a drop in progress (this instance's or — impossible per the single-instance
    // lock, but harmless — another's).
    static let staleReceiveAge: TimeInterval = 10 * 60

    static func removeStaleReceiveFolders(in cacheDir: String) {
        let workDir = (cacheDir as NSString).appendingPathComponent("work")
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: workDir) else { return }
        for name in names.sorted() where name.hasPrefix("received-") {
            let path = (workDir as NSString).appendingPathComponent(name)
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue,
                  let attributes = try? fm.attributesOfItem(atPath: path),
                  let modified = attributes[.modificationDate] as? Date,
                  Date().timeIntervalSince(modified) > DropZone.staleReceiveAge else { continue }
            try? fm.removeItem(atPath: path)
            Log.write("removed leftover receive folder \(path)")
        }
    }

    // MARK: - debug channel (tests only; the installed app never runs these)

    // `drop-sim <path>…`: writes the file URLs to the NAMED test pasteboard, then calls the
    // zone view's REAL draggingEntered(_:) and performDragOperation(_:) with a test
    // NSDraggingInfo — the same reading and filtering a real drop takes, never the drop
    // handling directly. Paths must not contain spaces (the command is space-split); tests
    // drop space-free copies.
    func debugDropSim(paths: [String]) {
        guard let name = testPasteboardName(what: "drop-sim") else { return }
        let info = TestDraggingInfo(paths: paths, pasteboardName: name, window: panel)
        _ = view.draggingEntered(info)
        _ = view.performDragOperation(info)
    }

    // `promise-hover` / `promise-drop` (J19): the zone view's REAL draggingEntered(_:) /
    // performDragOperation(_:) against the --drag-pasteboard's CURRENT contents — the test
    // helper (tests/helpers/promisesrc.swift) put promise / raw-data items there and OWNS
    // them through NSPasteboardItemDataProvider, recording every data request. Nothing is
    // written here, unlike drop-sim / drop-hover: rewriting would bump the changeCount
    // (killing the snapshot reuse) and replace the helper's provider-backed items.
    //
    // `promise-outcome <what>` (J20): the reader outcome the NEXT promise-drop's boxes are
    // seeded with — error-url (an error plus a URL that must lose, the live 2026-10-21
    // shape), error, or url-outside (a "success" outside the receive folder). The real
    // receive cannot run outside a drag session; this feeds the SAME receiveItem code a
    // reader outcome. Main thread only (the debug channel and beginDrop both run there).
    var debugPromiseOutcome: String?

    func debugSetPromiseOutcome(_ what: String) {
        switch what {
        case "error-url", "error", "url-outside":
            debugPromiseOutcome = what
            Log.write("debug: the next promise-drop's reader outcome is '\(what)'")
        default:
            Log.write("debug: promise-outcome needs error-url, error or url-outside (got: \(what))")
        }
    }

    func debugPromiseDrop() {
        guard let name = testPasteboardName(what: "promise-drop") else { return }
        let info = TestDraggingInfo(pasteboardName: name, window: panel)
        _ = view.draggingEntered(info)
        _ = view.performDragOperation(info)
    }

    func debugPromiseHover() {
        guard let name = testPasteboardName(what: "promise-hover") else { return }
        lastTestDrag = TestDraggingInfo(pasteboardName: name, window: panel)
        _ = view.draggingEntered(lastTestDrag!)
    }

    // `drop-hover <path>…` / `drop-exit`: only draggingEntered / draggingExited.
    func debugDropHover(paths: [String]) {
        guard let name = testPasteboardName(what: "drop-hover") else { return }
        lastTestDrag = TestDraggingInfo(paths: paths, pasteboardName: name, window: panel)
        _ = view.draggingEntered(lastTestDrag!)
    }

    func debugDropExit() {
        view.draggingExited(nil)
    }

    // `drop-update <n>` (J05 r2, tests): call the zone view's REAL draggingUpdated(_:)
    // n times with the last test drag (from drop-hover / drop-sim) — the per-drag cache
    // must keep every one of them off the pasteboard.
    func debugDropUpdate(count: Int) {
        guard let info = lastTestDrag else {
            Log.write("debug: drop-update needs a drop-hover/drop-sim first (no test drag pending)")
            return
        }
        guard count >= 1, count <= 1000 else {
            Log.write("debug: drop-update needs a count between 1 and 1000")
            return
        }
        for _ in 0..<count {
            _ = view.draggingUpdated(info)
        }
    }

    private func testPasteboardName(what: String) -> NSPasteboard.Name? {
        guard let name = config.dragPasteboardName else {
            Log.write("debug: \(what) needs --drag-pasteboard (a test never touches the real drag pasteboard)")
            return nil
        }
        return NSPasteboard.Name(name)
    }

    // The `dump` zone line (tests): visible / highlighted / frame / screen / sharingType,
    // the monitor's read counter (D3: an unchanged changeCount must not read again), the
    // safety timer's state (D14: it runs only while the zone is visible) and the
    // destination's pasteboard reads (D15: draggingUpdated must not re-read).
    func dumpLine() -> String {
        let frame = panel.frame
        let rect = "\(Int(frame.minX.rounded())),\(Int(frame.minY.rounded())),"
            + "\(Int(frame.width.rounded())),\(Int(frame.height.rounded()))"
        let sharing = panel.sharingType == .readOnly ? "readOnly" : "none"
        return "zone visible=\(panel.isVisible ? 1 : 0)"
            + " highlighted=\(model.highlighted ? 1 : 0)"
            + " frame=\(rect)"
            + " screen=\(zoneScreenID.map(String.init) ?? "0")"
            + " sharingType=\(sharing)"
            + " reads=\(monitor?.reads ?? 0)"
            + " safetyTimer=\(monitor?.safetyTimerOn == true ? "on" : "off")"
            + " destReads=\(destReads)"
    }

    // `snapshot <folder>` also renders the zone (cacheDisplay, like the cards — no screen
    // recording permission needed) as <folder>/zone.png, whatever state it is in.
    func debugSnapshot(to folder: String) {
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        guard let content = panel.contentView, !content.bounds.isEmpty,
              let rep = content.bitmapImageRepForCachingDisplay(in: content.bounds) else {
            Log.write("snapshot \(folder)/zone.png failed: cannot render")
            return
        }
        content.cacheDisplay(in: content.bounds, to: rep)
        let path = "\(folder)/zone.png"
        guard let data = rep.representation(using: .png, properties: [:]) else {
            Log.write("snapshot \(path) failed: cannot render")
            return
        }
        do {
            try data.write(to: URL(fileURLWithPath: path))
            Log.write("snapshot \(path)")
        } catch {
            Log.write("snapshot \(path) failed: cannot write: \(error)")
        }
    }
}

// MARK: - one drop's receive bookkeeping (J19)

// The drop's shared received-… folder (Apple: every NSFilePromiseReceiver of one drag must
// receive into the same destination) disappears when the LAST of its items has finished —
// success or failure, §5.5: nothing stays in the cache. Reports may arrive from the PNG
// queue, the PDF queue or the receive queue, hence the lock.
final class ReceiveGroup {
    let folder: URL
    private let lock = NSLock()
    private var pending: Int

    init(folder: URL, pending: Int) {
        self.folder = folder
        self.pending = pending
    }

    func finish() {
        lock.lock()
        pending -= 1
        let done = pending <= 0
        lock.unlock()
        if done {
            try? FileManager.default.removeItem(at: folder)   // idempotent; late writes lose
        }
    }
}

// The reader callback NSFilePromiseReceiver fires on the promise queue when the source
// wrote its file (or failed). J20: the header is explicit — "When NSError is non-nil,
// fileURL should be ignored" — so a FAILED receive keeps ONLY the NSError and drops the
// URL. J19 stored both and the wait loop checked the URL first, which turned the failed
// 2026-10-21 live promises into "successes" with meaningless URLs and hid the errors. The
// per-item wait picks the first outcome under the lock; a legacy multi-file promise fires
// the reader once PER FILE and simply loses its extra callbacks (one item = one file in
// every app that matters here).
final class PromiseReaderBox {
    private let lock = NSLock()
    private var fileURL: URL?
    private var problem: NSError?   // the reader's error — it ALWAYS wins over the URL

    var outcome: (fileURL: URL?, problem: NSError?) {
        lock.lock()
        defer { lock.unlock() }
        return (fileURL, problem)
    }

    func set(fileURL: URL?, error: NSError?) {
        lock.lock()
        if self.fileURL == nil, self.problem == nil {   // first callback wins
            if let error {
                self.problem = error   // the URL is IGNORED on error (header docs, J20)
            } else {
                self.fileURL = fileURL
            }
        }
        lock.unlock()
    }
}

// MARK: - a multi-file drop's single clipboard write (J15, §5.7)

// One drop batch: the ACCEPTED files of one performDragOperation, in drop order. A batch
// of 1 never comes here (its copy is written the moment it is done, as before); a batch
// of ≥ 2 NEVER writes the clipboard per file — every member reports its outcome, and
// when the LAST one has finished (any outcome: optimised, already optimal, error,
// skipped as already optimised by LitDoc) ONE write puts every successful result there
// together, like ⌘C on several files in Finder: one clearContents + writeObjects with one
// NSPasteboardItem per result, in drop order, each built exactly like today's single item
// (PNG: image data + file URL + path + marker type; PDF: a file item without data).
// Failed files, skipped files and "Already optimal" PDFs (no copy) are left out; none
// left → no write at all; exactly one left → that single item. The write happens only
// after every included file was published and marked — each member reports AFTER its
// publish, so §5.7's ordering holds for every item — and respects the "Copy results to
// the clipboard" switch read at that moment (off → no write, no line). A screenshot
// finishing meanwhile is written as usual and then replaced by the batch write
// (DECISIONS #29). PNGs and PDFs keep running on their own queues; the batch simply
// completes when the slower one's last member reports. Reports arrive on three queues
// (the optimiser's, the PDF queue and the drop queue for skipped files), so everything
// is under a lock; the PNG bytes are read on whichever queue reports, and the main
// thread only builds and writes the items — exactly like the single-file writers.
final class DropBatch {
    private struct MemberResult {
        let output: String
        let pngData: Data?   // nil → a PDF file item (or an unreadable copy: no data types)
    }

    private let lock = NSLock()
    private let order: [String]                     // the accepted source paths, drop order
    private var pending: Set<String>
    private var results: [String: MemberResult] = [:]
    private let pasteboardName: String?
    private let clipboardEnabled: () -> Bool        // §5.6, read at the moment of the write

    init(order: [String], pasteboardName: String?, clipboardEnabled: @escaping () -> Bool) {
        self.order = order
        self.pasteboardName = pasteboardName
        self.clipboardEnabled = clipboardEnabled
        pending = Set(order)
    }

    // One member finished (exactly once per member, on that member's queue). output = the
    // published copy it contributes to the batch write (a PNG copy — optimised or already
    // optimal, both publish one — or a compressed PDF copy); nil when this member is left
    // out (error, skipped, "Already optimal" PDF).
    func memberFinished(source: String, output: String?, pdf: Bool) {
        var pngData: Data?
        if let output, !pdf {
            // The copy is published and marked by now; reading its bytes here (off the main
            // thread) is what the single-file writers already hold in memory at this point.
            pngData = try? Data(contentsOf: URL(fileURLWithPath: output))
        }
        var ready = false
        lock.lock()
        guard pending.remove(source) != nil else {   // a member never reports twice
            lock.unlock()
            return
        }
        if let output { results[source] = MemberResult(output: output, pngData: pngData) }
        if pending.isEmpty { ready = true }
        lock.unlock()
        guard ready else { return }
        writeIfAnything()
    }

    // The batch is complete: read the switch exactly now, gather the survivors in drop
    // order, and make the ONE write on the main thread. Nothing survived → no write, no
    // line; one line per batch write: "clipboard: <n> results of a <m>-file drop".
    private func writeIfAnything() {
        guard clipboardEnabled() else { return }   // §5.6: off → no write, no line
        lock.lock()
        let survivors = order.compactMap { results[$0] }   // drop order preserved
        let total = order.count
        lock.unlock()
        guard !survivors.isEmpty else { return }
        let name = pasteboardName
        DispatchQueue.main.async {
            var items: [NSPasteboardItem] = []
            for result in survivors {
                if let pngData = result.pngData {
                    items.append(PNGOptimizer.Pasteboard.pngItem(path: result.output, data: pngData))
                } else {
                    items.append(PNGOptimizer.Pasteboard.fileItem(path: result.output))
                }
            }
            if !PNGOptimizer.Pasteboard.writeItems(items, name: name) {
                Log.write("error pasteboard write failed (\(items.count) results of a \(total)-file drop)")
                return
            }
            Log.write("clipboard: \(items.count) results of a \(total)-file drop")
        }
    }
}

// The panel's content view: the NSDraggingDestination for file URLs (registered for
// .fileURL) with the SwiftUI content as a subview, forwarding every dragging callback to
// the zone — the very methods `drop-sim` / `drop-hover` call on it.
final class DropZoneView: NSView {
    weak var zone: DropZone?

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: DropZone.width, height: DropZone.height))
        // J19: besides file URLs the zone accepts drags that carry no file — file promises
        // (Apple's readable drag types for NSFilePromiseReceiver) and raw public.png /
        // com.adobe.pdf data. Registration only tells AppKit which drags to DELIVER to the
        // view; nothing is read, and the acceptance rules stay in the zone.
        var types: [NSPasteboard.PasteboardType] = [.fileURL, .png, .pdf]
        types += NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }
        registerForDraggedTypes(types)
    }

    required init?(coder: NSCoder) {
        fatalError("DropZoneView is not designed in a nib")
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        zone?.draggingEntered(sender) ?? []
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        zone?.draggingUpdated(sender) ?? []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        zone?.draggingExited()
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        true
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        zone?.performDragOperation(sender) ?? false
    }
}

// MARK: - the zone's face

final class DropZoneModel: ObservableObject {
    @Published var highlighted = false
}

private struct DropZoneContent: View {
    @ObservedObject var model: DropZoneModel

    var body: some View {
        let accent = Color(nsColor: .controlAccentColor)
        return ZStack {
            RoundedRectangle(cornerRadius: ResultCards.cornerRadius, style: .continuous)
                .fill(model.highlighted ? accent.opacity(0.38) : Color.black.opacity(0.62))
            RoundedRectangle(cornerRadius: ResultCards.cornerRadius, style: .continuous)
                .strokeBorder(
                    model.highlighted ? accent : Color.white.opacity(0.55),
                    style: StrokeStyle(lineWidth: model.highlighted ? 2 : 1.5, dash: [6, 4])
                )
            VStack(spacing: 9) {
                HStack(spacing: 10) {
                    Image(systemName: "photo")
                        .font(.system(size: 26, weight: .medium))
                        .foregroundStyle(model.highlighted ? accent : Color.white.opacity(0.92))
                    Image(systemName: "doc")
                        .font(.system(size: 26, weight: .medium))
                        .foregroundStyle(model.highlighted ? accent : Color.white.opacity(0.92))
                }
                Text("Drag to optimize")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.6), radius: 1.5)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 8)
            }
        }
        .frame(width: DropZone.width, height: DropZone.height)
    }
}

// MARK: - the test dragging info (drop-sim / drop-hover only)

// A drag whose pasteboard is the NAMED test pasteboard holding these file URLs. Calling the
// zone view's real draggingEntered(_:) / performDragOperation(_:) with it exercises the
// same reading and filtering a real drop takes; the real drag pasteboard is never touched.
// (@preconcurrency was tried for the MainActor-isolated requirements; the members are
// nonisolated instead — every use is on the main thread: drag destinations and the debug
// channel both run there.)
final class TestDraggingInfo: NSObject, NSDraggingInfo {
    let pasteboard: NSPasteboard
    let window: NSWindow?
    private let sequence: Int
    private static var nextSequence = 0
    var animatesToDestination = false
    var draggingFormation: NSDraggingFormation = .none
    var usesDraggingFormation = false
    var springLoadingHighlight: NSSpringLoadingHighlight = .none

    // J19: the bare drag — the NAMED pasteboard's CURRENT contents, untouched. The test
    // helper wrote promise / raw-data items there; rewriting them would bump the
    // changeCount (killing the snapshot reuse) and replace its provider-backed items.
    init(pasteboardName: NSPasteboard.Name, window: NSWindow?) {
        pasteboard = NSPasteboard(name: pasteboardName)
        self.window = window
        TestDraggingInfo.nextSequence += 1
        sequence = TestDraggingInfo.nextSequence
        super.init()
    }

    convenience init(paths: [String], pasteboardName: NSPasteboard.Name, window: NSWindow?) {
        self.init(pasteboardName: pasteboardName, window: window)
        // J13 (audit B08): when the named pasteboard already holds EXACTLY these file URLs
        // (the test wrote them with pbwrite and the monitor read them — a snapshot now
        // exists for that changeCount), do NOT rewrite it: the write would bump the
        // changeCount and hide the fact that the destination reused the snapshot.
        let existing = (pasteboard.readObjects(forClasses: [NSURL.self],
                                               options: [.urlReadingFileURLsOnly: true]) as? [NSURL])?
            .map(\.path) ?? []
        if existing != paths {
            pasteboard.clearContents()
            // NSURL's own pasteboard writing (not a hand-built item with a .fileURL string):
            // the system registers the file URL with its sandbox machinery properly — reading a
            // plain-string file URL back made the pasteboard server log
            // "sandbox_extension_consume failed" for every drop and stall for tens of seconds
            // under load.
            let urls = paths.map { NSURL(fileURLWithPath: $0) }
            if !urls.isEmpty { pasteboard.writeObjects(urls) }
        }
    }

    nonisolated var draggingDestinationWindow: NSWindow? { window }
    nonisolated var draggingPasteboard: NSPasteboard { pasteboard }
    nonisolated var draggingSource: Any? { nil }
    nonisolated var draggingSourceOperationMask: NSDragOperation { .copy }
    nonisolated var draggingLocation: NSPoint { NSPoint(x: DropZone.width / 2, y: DropZone.height / 2) }
    nonisolated var draggingSequenceNumber: Int { sequence }
    nonisolated var draggedImageLocation: NSPoint { NSPoint(x: 0, y: 0) }
    nonisolated var draggedImageSize: NSSize { NSSize(width: 0, height: 0) }
    nonisolated var draggedImage: NSImage? { nil }
    nonisolated var numberOfValidItemsForDrop = 1

    nonisolated func slideDraggedImage(to screenPoint: NSPoint) {}

    nonisolated func resetSpringLoading() {}

    func enumerateDraggingItems(
        options: NSDraggingItemEnumerationOptions,
        for rootItem: NSView?,
        classes: [AnyClass],
        searchOptions: [NSPasteboard.ReadingOptionKey: Any],
        using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
    ) {
        for (index, item) in (pasteboard.pasteboardItems ?? []).enumerated() {
            let draggingItem = NSDraggingItem(pasteboardWriter: item)
            draggingItem.setDraggingFrame(
                NSRect(x: 0, y: 0, width: 32, height: 32), contents: NSImage()
            )
            var stopped: ObjCBool = false
            block(draggingItem, index, &stopped)
        }
    }
}
